import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';

import '../chat/chat_client.dart';

part 'agent_team_page.dart';

/// The caller resolves the opaque agent ID to an approved model and channel.
/// Each event must contain only the new text, not the accumulated answer.
typedef AgentRunner = Stream<String> Function(
  String agentId,
  List<Map<String, Object>> messages,
  ChatCancellation cancellation,
);

enum _Stage {
  queued('排队中'),
  running('运行中'),
  done('已完成'),
  stopped('已停止'),
  interrupted('已中断'),
  failed('请求失败，请检查渠道与配额'),
  timeout('响应超时'),
  truncated('回复超出长度限制，已截断');

  const _Stage(this.label);
  final String label;
}

/// Only the output widgets listen to this notifier. The team itself notifies
/// on transitions, never per token, and terminal transitions flush immediately.
class _Turn extends ValueNotifier<String> {
  _Turn(this.prompt) : super('');

  final String prompt;
  final cancellation = ChatCancellation();
  final _buffer = StringBuffer();
  _Stage stage = _Stage.queued;
  StreamSubscription<String>? subscription;
  Timer? deadline;
  Timer? _refresh;

  bool get active => stage == _Stage.queued || stage == _Stage.running;

  bool append(String delta) {
    const limit = AgentTeamController.maxReplyLength;
    final remaining = limit - _buffer.length;
    if (delta.length > remaining) {
      _buffer.write(delta.substring(0, remaining));
      return false;
    }
    _buffer.write(delta);
    _refresh ??= Timer(const Duration(milliseconds: 80), _flush);
    return true;
  }

  void _flush() {
    // A terminal turn clears the pending buffer after this method. A later
    // snapshot must keep its already-published value instead of replacing it
    // with an empty buffer.
    if (_buffer.isEmpty) {
      _refresh?.cancel();
      _refresh = null;
      return;
    }
    _refresh?.cancel();
    _refresh = null;
    final text = _buffer.toString();
    // A stream or the local output cap can split a UTF-16 surrogate pair.
    value = text.isNotEmpty && (text.codeUnitAt(text.length - 1) >> 10) == 0x36
        ? text.substring(0, text.length - 1)
        : text;
  }

  void finish(_Stage result) {
    if (!active) return;
    stage = result;
    deadline?.cancel();
    deadline = null;
    _flush();
    _buffer.clear();
    if (result == _Stage.done && value.trim().isEmpty) stage = _Stage.failed;
    if (result != _Stage.done) {
      cancellation.cancel();
      // Do not wait for an uncooperative transport or expose cleanup errors.
      subscription?.cancel().ignore();
    }
    subscription = null;
  }
}

class _Branch {
  _Branch(this.number, this.agentId);

  final int number;
  final String agentId;
  final turns = <_Turn>[];
  _Turn get latest => turns.last;

  // The pending turn is the last entry. Never replay cancelled, partial or
  // failed exchanges. Build fresh maps so the runner cannot modify history.
  List<Map<String, Object>> get messages => [
    for (final turn in turns)
      if (turn.stage == _Stage.done) ...[
        {'role': 'user', 'content': turn.prompt},
        {'role': 'assistant', 'content': turn.value},
      ],
    {'role': 'user', 'content': latest.prompt},
  ];

  void dispose() {
    for (final turn in turns) {
      turn.dispose();
    }
  }
}

/// Owned by one main conversation. The owner saves and restores snapshots.
class AgentTeamController extends ChangeNotifier {
  // Keep the public parameter named `run`; the backing field is intentionally
  // private so callers cannot replace a runner after construction.
  // ignore: prefer_initializing_formals
  AgentTeamController({required AgentRunner run}) : _run = run;

  static const maxParallel = 3;
  static const maxBranches = 24;
  static const maxTurns = 6;
  static const maxTaskLength = 4096;
  static const maxReplyLength = 16384;

  final AgentRunner _run;
  final _branches = <_Branch>[];
  final _queue = Queue<_Branch>();
  int _serial = 0;
  bool _closed = false;

  int get count => _branches.length;
  int get runningCount =>
      _branches.where((b) => b.latest.stage == _Stage.running).length;
  int get queuedCount => _queue.length;

  /// A bounded, JSON-compatible copy for the owner of the main conversation
  /// to persist. It contains the opaque agent reference, never a credential or
  /// endpoint. Active output is flushed, but active work is never resumed by
  /// this method.
  Map<String, Object> snapshot() {
    if (_closed) return <String, Object>{'version': 1, 'branches': <Object>[]};
    for (final branch in _branches) {
      for (final turn in branch.turns) {
        turn._flush();
      }
    }
    return <String, Object>{
      'version': 1,
      'branches': <Object>[
        for (final branch in _branches)
          <String, Object>{
            'number': branch.number,
            'agentId': branch.agentId,
            'turns': <Object>[
              for (final turn in branch.turns)
                <String, Object>{
                  'prompt': turn.prompt,
                  'output': turn.value,
                  'status': turn.stage.name,
                },
            ],
          },
      ],
    };
  }

  /// Restores only an empty controller. No transport is called: queued and
  /// running turns become [interrupted], retaining output received so far.
  /// Malformed branches are skipped and never partially mutate a live team.
  void restore(Object? data) {
    if (_closed) return;
    if (_branches.isNotEmpty || _queue.isNotEmpty) {
      throw StateError('只能恢复到新的空子代理会话');
    }
    if (data is! Map || data['version'] != 1 || data['branches'] is! List) {
      return;
    }
    final restored = <_Branch>[];
    final usedNumbers = <int>{};
    for (final raw in (data['branches'] as List).take(maxBranches)) {
      if (raw is! Map) continue;
      final number = raw['number'];
      final agentId = raw['agentId'];
      final rawTurns = raw['turns'];
      if (number is! int ||
          number < 1 ||
          number > 1 << 30 ||
          !usedNumbers.add(number) ||
          agentId is! String ||
          agentId.isEmpty ||
          agentId.length > 512 ||
          rawTurns is! List) {
        continue;
      }
      final turns = <_Turn>[];
      for (final item in rawTurns.take(maxTurns)) {
        if (item is! Map) continue;
        final prompt = item['prompt'];
        final output = item['output'];
        if (prompt is! String ||
            output is! String ||
            prompt.isEmpty ||
            prompt.length > maxTaskLength ||
            output.length > maxReplyLength) {
          continue;
        }
        final status = _restoredStage(item['status']);
        final turn = _Turn(prompt)
          ..value = output
          ..stage = status;
        turns.add(turn);
      }
      if (turns.isEmpty) continue;
      final branch = _Branch(number, agentId)..turns.addAll(turns);
      restored.add(branch);
      _serial = _serial < number ? number : _serial;
    }
    _branches.addAll(restored);
    if (restored.isNotEmpty) notifyListeners();
  }

  _Stage _restoredStage(Object? raw) {
    _Stage? stage;
    if (raw is String) {
      for (final item in _Stage.values) {
        if (item.name == raw) {
          stage = item;
          break;
        }
      }
    }
    if (stage == null || stage == _Stage.queued || stage == _Stage.running) {
      return _Stage.interrupted;
    }
    return stage;
  }

  /// Call only after confirmation. Resolves on acceptance, not on completion.
  /// Invalid input or insufficient capacity rejects before dispatching work.
  Future<void> delegate(String agentId, String task) async {
    _enqueue([agentId], task);
  }

  void _enqueue(List<String> ids, String task, {_Branch? followUp}) {
    if (_closed) throw StateError('会话已关闭');
    if (ids.isEmpty ||
        ids.any((id) => id.isEmpty) ||
        task.trim().isEmpty ||
        task.length > maxTaskLength) {
      throw ArgumentError('请选择成员并填写有效任务');
    }
    if (followUp != null) {
      if (!_branches.contains(followUp) ||
          followUp.latest.active ||
          ids.single != followUp.agentId) {
        throw StateError('当前子会话不可追问');
      }
    } else if (count + ids.length > maxBranches) {
      throw StateError('请先移除已结束的子会话');
    }
    for (final id in ids) {
      final branch = followUp ?? _Branch(++_serial, id);
      if (followUp == null) _branches.add(branch);
      if (branch.turns.length == maxTurns) branch.turns.removeAt(0).dispose();
      branch.turns.add(_Turn(task));
      _queue.addLast(branch);
    }
    _drain();
  }

  void _drain() {
    if (_closed) return;
    while (_queue.isNotEmpty && runningCount < maxParallel) {
      final branch = _queue.removeFirst();
      final turn = branch.latest;
      turn.stage = _Stage.running;
      void end(_Stage result) {
        if (!turn.active) return;
        turn.finish(result);
        _drain();
      }

      turn.deadline = Timer(
        const Duration(minutes: 5),
        () => end(_Stage.timeout),
      );
      try {
        final stream = _run(branch.agentId, branch.messages, turn.cancellation);
        turn.subscription = stream.listen(
          (delta) {
            if (turn.active && !turn.append(delta)) end(_Stage.truncated);
          },
          onError: (Object error) => end(_failure(error)),
          onDone: () => end(_Stage.done),
        );
      } catch (error) {
        turn.finish(_failure(error));
      }
    }
    notifyListeners();
  }

  // Even a ChatRequestException supplied by a runner can contain secrets.
  _Stage _failure(Object error) => switch (error) {
    ChatRequestCancelled() => _Stage.stopped,
    TimeoutException() => _Stage.timeout,
    _ => _Stage.failed,
  };

  void _stop(_Branch branch) {
    if (_closed || !branch.latest.active) return;
    _queue.remove(branch);
    branch.latest.finish(_Stage.stopped);
    _drain();
  }

  void stopAll() {
    if (_closed) return;
    // Clear pending work first; cancelling active slots must not dispatch it.
    _queue.clear();
    for (final branch in _branches) {
      branch.latest.finish(_Stage.stopped);
    }
    notifyListeners();
  }

  void _remove(_Branch branch) {
    if (_closed || branch.latest.active || !_branches.remove(branch)) return;
    branch.dispose();
    notifyListeners();
  }

  @override
  void dispose() {
    if (_closed) return;
    _closed = true;
    _queue.clear();
    for (final branch in _branches) {
      branch.latest.finish(_Stage.stopped);
      branch.dispose();
    }
    _branches.clear();
    super.dispose();
  }
}
