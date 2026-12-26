import 'dart:async';
import 'dart:convert';

import 'package:dragonbone/agents/acp_session.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Frame = Map<String, Object?>;

class _MemoryTransport implements AcpTransport {
  final _incoming = StreamController<String>();
  final sent = <_Frame>[];
  int closeCalls = 0;
  bool failSend = false;
  bool failClose = false;

  @override
  Stream<String> get incoming => _incoming.stream;

  @override
  void send(String frame) {
    sent.add(jsonDecode(frame) as _Frame);
    if (failSend) throw StateError('test-only transport detail');
  }

  @override
  Future<void> close() async {
    closeCalls++;
    await disconnect();
    if (failClose) throw StateError('test-only cleanup detail');
  }

  Future<void> disconnect() => _incoming.close();

  void failRead() => _incoming.addError(StateError('test-only read detail'));

  void receive(_Frame frame) => raw(jsonEncode({'jsonrpc': '2.0', ...frame}));

  void raw(String frame) => _incoming.add(frame);

  void reply(Object? result, {Object? id}) =>
      receive({'id': id ?? sent.last['id'], 'result': result});

  void update(String text, {String sessionId = 's1'}) => receive({
    'method': 'session/update',
    'params': {
      'sessionId': sessionId,
      'update': {
        'sessionUpdate': 'agent_message_chunk',
        'content': {'type': 'text', 'text': text},
      },
    },
  });

  void permission(Object id, List<_Frame> options, {String sessionId = 's1'}) =>
      receive({
        'id': id,
        'method': 'session/request_permission',
        'params': {
          'sessionId': sessionId,
          'options': options,
          'toolCall': {'toolCallId': 't1'},
        },
      });
}

Future<void> _drain() => Future<void>.delayed(Duration.zero);

const _allow = {'optionId': 'yes', 'name': 'Allow', 'kind': 'allow_always'};
const _reject = {'optionId': 'no', 'name': 'Reject', 'kind': 'reject_once'};

void main() {
  late _MemoryTransport wire;
  late AcpSession session;

  setUp(() {
    wire = _MemoryTransport();
    session = AcpSession(wire);
  });
  tearDown(() async {
    try {
      await session.dispose();
    } on AcpFailure catch (failure) {
      expect(wire.failClose, isTrue);
      expect(failure, AcpFailure.cleanupFailed);
    }
  });

  Future<void> open() async {
    final opening = session.open(cwd: '/isolated/example');
    wire.reply({'protocolVersion': 1});
    await _drain();
    wire.reply({'sessionId': 's1'});
    await opening;
  }

  test('negotiates v1, opens one session, and streams matching text', () async {
    final updates = <String>[];
    final subscription = session.textUpdates.listen(updates.add);
    addTearDown(subscription.cancel);
    await expectLater(session.prompt('too early'), throwsStateError);
    await expectLater(session.open(cwd: 'relative'), throwsArgumentError);
    final opening = session.open(cwd: '/isolated/example');
    await expectLater(session.open(cwd: '/other'), throwsStateError);
    expect(wire.sent.single, {
      'jsonrpc': '2.0',
      'id': 0,
      'method': 'initialize',
      'params': {
        'protocolVersion': 1,
        'clientCapabilities': <String, Object>{},
      },
    });
    wire.reply({'protocolVersion': 1});
    await _drain();
    expect(wire.sent.last, {
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'session/new',
      'params': {'cwd': '/isolated/example', 'mcpServers': <Object>[]},
    });
    wire.reply({'sessionId': 's1'});
    await opening;
    wire.update('闲置时忽略');
    await _drain();
    final turn = session.prompt('两行\n文本');
    await expectLater(session.prompt('并发请求'), throwsStateError);
    expect(wire.sent.last, {
      'jsonrpc': '2.0',
      'id': 2,
      'method': 'session/prompt',
      'params': {
        'sessionId': 's1',
        'prompt': [
          {'type': 'text', 'text': '两行\n文本'},
        ],
      },
    });
    wire.reply({'stopReason': 'end_turn'}, id: 99);
    wire.update('其他会话', sessionId: 's2');
    wire.update('第一段');
    wire.update('最后一段');
    wire.reply({'stopReason': 'end_turn'});
    wire.update('结束后忽略');
    expect(await turn, AcpStopReason.endTurn);
    await _drain();
    expect(updates, ['第一段', '最后一段']);
    final next = session.prompt('下一轮');
    expect(wire.sent.last['id'], 3);
    wire.reply({'stopReason': 'future_terminal_reason'});
    expect(await next, AcpStopReason.unknown);
  });

  test(
    'rejects permission even when reverse request reuses the prompt id',
    () async {
      await open();
      final turn = session.prompt('offline');
      wire.permission(2, [_allow, _reject]);
      wire.permission('wrong', [_reject], sessionId: 's2');
      wire.receive({'id': 'fs', 'method': 'fs/read_text_file'});
      wire.receive({'id': 'term', 'method': 'terminal/create'});
      await _drain();
      expect(wire.sent[3], {
        'jsonrpc': '2.0',
        'id': 2,
        'result': {
          'outcome': {'outcome': 'selected', 'optionId': 'no'},
        },
      });
      expect(wire.sent[4]['error'], containsPair('code', -32002));
      expect(wire.sent[5]['error'], containsPair('code', -32601));
      expect(wire.sent[6]['error'], containsPair('code', -32601));
      wire.reply({'stopReason': 'refusal'}, id: 2);
      expect(await turn, AcpStopReason.refusal);
    },
  );

  for (final (label, options) in [
    ('allow-only options', [_allow]),
    (
      'duplicate option ids',
      [
        _reject,
        {..._allow, 'optionId': 'no'},
      ],
    ),
  ]) {
    test('cancels the turn rather than selecting $label', () async {
      await open();
      final turn = session.prompt('offline');
      wire.permission('approve', options);
      await _drain();
      expect(wire.sent[3]['method'], 'session/cancel');
      expect(wire.sent[4]['result'], {
        'outcome': {'outcome': 'cancelled'},
      });
      wire.reply({'stopReason': 'cancelled'}, id: 2);
      expect(await turn, AcpStopReason.cancelled);
    });
  }

  test(
    'sends one cancel notification and accepts final text before ack',
    () async {
      await open();
      final updates = <String>[];
      final subscription = session.textUpdates.listen(updates.add);
      addTearDown(subscription.cancel);
      final turn = session.prompt('offline');
      session.cancel();
      session.cancel();
      expect(wire.sent.sublist(3), [
        {
          'jsonrpc': '2.0',
          'method': 'session/cancel',
          'params': {'sessionId': 's1'},
        },
      ]);
      await expectLater(session.prompt('still active'), throwsStateError);
      wire.permission('late', [_reject]);
      wire.update('停止前的文字');
      wire.reply({'stopReason': 'cancelled'}, id: 2);
      expect(await turn, AcpStopReason.cancelled);
      session.cancel();
      await _drain();
      expect(updates, ['停止前的文字']);
      expect(wire.sent, hasLength(5));
      expect(wire.sent.last['result'], {
        'outcome': {'outcome': 'cancelled'},
      });
    },
  );

  test(
    'a completed turn is not mislabeled cancelled if it won the race',
    () async {
      await open();
      final turn = session.prompt('offline');
      session.cancel();
      wire.reply({'stopReason': 'end_turn'}, id: 2);
      expect(await turn, AcpStopReason.endTurn);
    },
  );

  for (final (label, disconnect) in <(String, void Function(_MemoryTransport))>[
    ('EOF', (wire) => unawaited(wire.disconnect())),
    ('stream error', (wire) => wire.failRead()),
  ]) {
    test('$label ends the turn without replay or reconnect', () async {
      await open();
      final updates = session.textUpdates.toList();
      final turn = session.prompt('offline');
      final failed = expectLater(turn, throwsA(AcpFailure.disconnected));
      wire.update('已收到的部分');
      disconnect(wire);
      await failed;
      expect(await updates, ['已收到的部分']);
      session.cancel();
      await expectLater(
        session.prompt('retry'),
        throwsA(AcpFailure.disconnected),
      );
      await expectLater(
        session.open(cwd: '/other'),
        throwsA(AcpFailure.disconnected),
      );
      await session.dispose();
      expect(wire.sent, hasLength(3));
      expect(wire.closeCalls, 1);
    });
  }

  test('a cancel send failure is not retried or acknowledged', () async {
    await open();
    final turn = session.prompt('offline');
    final failed = expectLater(turn, throwsA(AcpFailure.disconnected));
    wire.failSend = true;
    session.cancel();
    session.cancel();
    await failed;
    expect(wire.sent, hasLength(4));
  });

  test('timeout closes the channel and rejects later reuse', () async {
    final timedWire = _MemoryTransport();
    final timed = AcpSession(
      timedWire,
      timeout: const Duration(milliseconds: 10),
    );
    addTearDown(timed.dispose);
    await expectLater(
      timed.open(cwd: '/isolated/example'),
      throwsA(AcpFailure.timeout),
    );
    await expectLater(
      timed.open(cwd: '/isolated/example'),
      throwsA(AcpFailure.timeout),
    );
    await timed.dispose();
    expect(timedWire.sent, hasLength(1));
    expect(timedWire.closeCalls, 1);
  });

  test('disposal prevents session creation from queued replies', () async {
    final opening = session.open(cwd: '/isolated/example');
    final failed = expectLater(opening, throwsA(AcpFailure.disposed));
    wire.reply({'protocolVersion': 1});
    await session.dispose();
    await failed;
    expect(wire.sent, hasLength(1));
    expect(wire.closeCalls, 1);
  });

  test('disposal ends an active turn and ignores queued late frames', () async {
    await open();
    final updates = session.textUpdates.toList();
    final turn = session.prompt('offline');
    final failed = expectLater(turn, throwsA(AcpFailure.disposed));
    wire.update('queued');
    wire.permission('queued', [_reject]);
    final first = session.dispose();
    expect(identical(first, session.dispose()), isTrue);
    await first;
    await failed;
    expect(await updates, isEmpty);
    session.cancel();
    expect(wire.sent, hasLength(3));
    expect(wire.closeCalls, 1);
  });

  test(
    'disposal reports cleanup failure without exposing transport details',
    () async {
      wire.failClose = true;
      await expectLater(session.dispose(), throwsA(AcpFailure.cleanupFailed));
      expect(wire.closeCalls, 1);
    },
  );

  test('unsupported version ends negotiation before session setup', () async {
    final opening = session.open(cwd: '/isolated/example');
    wire.reply({'protocolVersion': 2});
    await expectLater(opening, throwsA(AcpFailure.unsupportedVersion));
    expect(wire.sent, hasLength(1));
  });

  test(
    'authentication required stops without credentials or raw errors',
    () async {
      final opening = session.open(cwd: '/isolated/example');
      wire.reply({'protocolVersion': 1});
      await _drain();
      final failed = expectLater(
        opening,
        throwsA(AcpFailure.authenticationRequired),
      );
      wire.receive({
        'id': 1,
        'error': {'code': -32000, 'message': 'test-only error detail'},
      });
      await failed;
      expect(wire.sent, hasLength(2));
    },
  );

  test(
    'malformed frame closes the connection instead of guessing state',
    () async {
      await open();
      final turn = session.prompt('offline');
      final failed = expectLater(turn, throwsA(AcpFailure.invalidResponse));
      wire.raw('{broken');
      await failed;
      expect(wire.sent, hasLength(3));
    },
  );

  test('a response cannot include both result and error', () async {
    final opening = session.open(cwd: '/isolated/example');
    final failed = expectLater(opening, throwsA(AcpFailure.invalidResponse));
    wire.receive({
      'id': 0,
      'result': {'protocolVersion': 1},
      'error': {'code': -32000, 'message': 'test-only error detail'},
    });
    await failed;
    expect(wire.sent, hasLength(1));
  });
}
