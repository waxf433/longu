import 'dart:async';
import 'dart:convert';

/// A dedicated connection delivering one complete JSON-RPC message per event.
/// Sending enqueues a frame or throws; later I/O failures must reach [incoming].
/// The connection belongs to one [AcpSession] and must not reconnect or replay.
abstract interface class AcpTransport {
  Stream<String> get incoming;
  void send(String frame);
  Future<void> close();
}

enum AcpFailure implements Exception {
  disconnected,
  disposed,
  timeout,
  invalidResponse,
  unsupportedVersion,
  authenticationRequired,
  peerError,
  cleanupFailed,
}

enum AcpStopReason {
  endTurn,
  maxTokens,
  maxTurnRequests,
  refusal,
  cancelled,
  unknown,
}

typedef _Message = Map<String, Object?>;

class _Pending {
  _Pending(this.id, this.method);

  final int id;
  final String method;
  final result = Completer<_Message>();
  late final Timer timer;
  bool cancelRequested = false;
}

/// Offline ACP v1 subset: one session and one text turn at a time.
/// This handles wire messages only. It does not launch or sandbox an agent,
/// authenticate, grant permissions, or expose client-side file/terminal APIs.
class AcpSession {
  AcpSession(this._transport, {Duration timeout = const Duration(minutes: 2)})
    : _timeout = timeout {
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout);
    _incoming = _transport.incoming.listen(
      _receive,
      onError: (Object _) => _terminate(AcpFailure.disconnected),
      onDone: () => _terminate(AcpFailure.disconnected),
    );
  }

  final AcpTransport _transport;
  final Duration _timeout;
  final _text = StreamController<String>.broadcast();
  late final StreamSubscription<String> _incoming;
  _Pending? _pending;
  int _nextId = 0;
  String? _sessionId;
  bool _opening = false;
  bool _prompting = false;
  AcpFailure? _closed;
  Future<void>? _cleanup;

  /// Subscribe before prompting. Only text from the active turn is emitted.
  Stream<String> get textUpdates => _text.stream;

  /// [cwd] is an absolute POSIX path in the peer's namespace. It is not a
  /// sandbox boundary and must be obtained from a trusted integration layer.
  Future<void> open({required String cwd}) async {
    _checkOpen();
    if (_opening || _sessionId != null) {
      throw StateError('Session already opened');
    }
    if (!cwd.startsWith('/') || cwd.contains('\u0000')) {
      throw ArgumentError('Expected an absolute working directory');
    }
    _opening = true;
    try {
      final initialized = await _request('initialize', {
        'protocolVersion': 1,
        'clientCapabilities': <String, Object?>{},
      });
      _checkOpen();
      final version = initialized['protocolVersion'];
      if (version is! int) throw AcpFailure.invalidResponse;
      if (version != 1) throw AcpFailure.unsupportedVersion;
      final session = await _request('session/new', {
        'cwd': cwd,
        'mcpServers': <Object>[],
      });
      _checkOpen();
      final id = session['sessionId'];
      if (id is! String || id.isEmpty) throw AcpFailure.invalidResponse;
      _sessionId = id;
    } on AcpFailure catch (failure) {
      _terminate(failure);
      rethrow;
    } finally {
      _opening = false;
    }
  }

  Future<AcpStopReason> prompt(String text) async {
    _checkOpen();
    final id = _sessionId;
    if (id == null || _prompting) throw StateError('Session not ready');
    _prompting = true;
    try {
      final result = await _request('session/prompt', {
        'sessionId': id,
        'prompt': [
          {'type': 'text', 'text': text},
        ],
      });
      final stopReason = result['stopReason'];
      if (stopReason is! String || stopReason.isEmpty) {
        throw AcpFailure.invalidResponse;
      }
      return switch (stopReason) {
        'end_turn' => AcpStopReason.endTurn,
        'max_tokens' => AcpStopReason.maxTokens,
        'max_turn_requests' => AcpStopReason.maxTurnRequests,
        'refusal' => AcpStopReason.refusal,
        'cancelled' => AcpStopReason.cancelled,
        _ => AcpStopReason.unknown,
      };
    } on AcpFailure catch (failure) {
      _terminate(failure);
      rethrow;
    } finally {
      _prompting = false;
    }
  }

  /// Ask the peer to stop once. Only the prompt response confirms its outcome.
  void cancel() {
    final turn = _pending;
    if (_closed != null ||
        turn == null ||
        turn.method != 'session/prompt' ||
        turn.cancelRequested) {
      return;
    }
    turn.cancelRequested = true;
    _send({
      'method': 'session/cancel',
      'params': {'sessionId': _sessionId},
    });
  }

  Future<void> dispose() {
    _terminate(AcpFailure.disposed);
    return _cleanup!;
  }

  void _checkOpen() {
    if (_closed case final failure?) throw failure;
  }

  Future<_Message> _request(String method, _Message params) {
    final request = _Pending(_nextId++, method);
    _pending = request;
    request.timer = Timer(_timeout, () => _terminate(AcpFailure.timeout));
    _send({'id': request.id, 'method': method, 'params': params});
    return request.result.future;
  }

  void _send(_Message message) {
    try {
      _transport.send(jsonEncode({'jsonrpc': '2.0', ...message}));
    } on Object {
      _terminate(AcpFailure.disconnected);
    }
  }

  void _receive(String frame) {
    if (_closed != null) return;
    if (frame.length > 1024 * 1024) {
      _terminate(AcpFailure.invalidResponse);
      return;
    }
    final Object? message;
    try {
      message = jsonDecode(frame);
    } on FormatException {
      _terminate(AcpFailure.invalidResponse);
      return;
    }
    if (message is! _Message || message['jsonrpc'] != '2.0') {
      _terminate(AcpFailure.invalidResponse);
      return;
    }
    if (message.containsKey('method')) {
      _receiveCall(message);
      return;
    }

    final request = _pending;
    final id = message['id'];
    if (request == null || id is! int || id != request.id) return;
    final result = message['result'];
    final error = message['error'];
    if (result is _Message && !message.containsKey('error')) {
      _pending = null;
      request.timer.cancel();
      request.result.complete(result);
    } else if (error is _Message &&
        error['code'] is int &&
        error['message'] is String &&
        !message.containsKey('result')) {
      _terminate(
        error['code'] == -32000
            ? AcpFailure.authenticationRequired
            : AcpFailure.peerError,
      );
    } else {
      _terminate(AcpFailure.invalidResponse);
    }
  }

  void _receiveCall(_Message message) {
    final method = message['method'];
    final params = message['params'];
    final id = message['id'];
    final activeTurn = _pending?.method == 'session/prompt';
    final sessionParams =
        _sessionId != null &&
            params is _Message &&
            params['sessionId'] == _sessionId
        ? params
        : null;
    if (message.containsKey('id')) {
      if (id is! String && id is! int) return;
      if (method == 'session/request_permission' &&
          activeTurn &&
          sessionParams != null) {
        // Never select a persistent or allow option. A cancelled turn (or a
        // request without a single-use reject option) cannot grant permission.
        final rejectId = _pending!.cancelRequested
            ? null
            : _rejectOption(sessionParams['options']);
        if (rejectId == null) cancel();
        if (_closed != null) return;
        _send({
          'id': id,
          'result': {
            'outcome': rejectId == null
                ? {'outcome': 'cancelled'}
                : {'outcome': 'selected', 'optionId': rejectId},
          },
        });
      } else {
        final permission = method == 'session/request_permission';
        _send({
          'id': id,
          'error': {
            'code': permission ? -32002 : -32601,
            'message': permission
                ? 'No matching active turn'
                : 'Method not found',
          },
        });
      }
      return;
    }
    if (method != 'session/update' || !activeTurn || sessionParams == null) {
      return;
    }
    final update = sessionParams['update'];
    if (update is! _Message ||
        update['sessionUpdate'] != 'agent_message_chunk') {
      return;
    }
    final content = update['content'];
    if (content is _Message && content['type'] == 'text') {
      if (content['text'] case final String text) _text.add(text);
    }
  }

  String? _rejectOption(Object? options) {
    if (options is! List) return null;
    String? rejectId;
    final ids = <String>{};
    for (final option in options) {
      if (option is! _Message) return null;
      final id = option['optionId'];
      if (id is! String || id.isEmpty || !ids.add(id)) return null;
      if (option['kind'] == 'reject_once') rejectId ??= id;
    }
    return rejectId;
  }

  void _terminate(AcpFailure reason) {
    if (_closed != null) return;
    _closed = reason;
    final request = _pending;
    _pending = null;
    request?.timer.cancel();
    request?.result.completeError(reason);
    unawaited(_text.close());
    _cleanup = Future<void>.microtask(() async {
      try {
        await Future.wait<void>([
          Future<void>.sync(_incoming.cancel),
          Future<void>.sync(_transport.close),
        ]);
      } on Object {
        throw AcpFailure.cleanupFailed;
      }
    });
    // Transport failures can trigger cleanup before the owner calls dispose.
    // Observe the error here while keeping the result available to dispose.
    unawaited(_cleanup!.then<void>((_) {}, onError: (Object _) {}));
  }
}
