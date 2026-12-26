import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'linux_environment.dart';
import '../pet/pet_task_feedback.dart';

enum LinuxTaskStatus { running, succeeded, failed, cancelled, unknown }

String linuxTaskStatusLabel(LinuxTaskStatus status) {
  switch (status) {
    case LinuxTaskStatus.running:
      return '运行中';
    case LinuxTaskStatus.succeeded:
      return '成功';
    case LinuxTaskStatus.failed:
      return '失败';
    case LinuxTaskStatus.cancelled:
      return '已取消';
    case LinuxTaskStatus.unknown:
      return '结果未知';
  }
}

LinuxTaskStatus _parseTaskStatus(String? value) {
  switch (value) {
    case 'running':
      return LinuxTaskStatus.running;
    case 'succeeded':
      return LinuxTaskStatus.succeeded;
    case 'failed':
      return LinuxTaskStatus.failed;
    case 'cancelled':
      return LinuxTaskStatus.cancelled;
    default:
      return LinuxTaskStatus.unknown;
  }
}

String _taskStatusName(LinuxTaskStatus status) {
  switch (status) {
    case LinuxTaskStatus.running:
      return 'running';
    case LinuxTaskStatus.succeeded:
      return 'succeeded';
    case LinuxTaskStatus.failed:
      return 'failed';
    case LinuxTaskStatus.cancelled:
      return 'cancelled';
    case LinuxTaskStatus.unknown:
      return 'unknown';
  }
}

class LinuxTask {
  const LinuxTask({
    required this.id,
    required this.command,
    required this.workingDirectory,
    required this.status,
    required this.startedAt,
    this.exitCode,
    this.output = '',
    this.errorOutput = '',
    this.finishedAt,
    this.rootUsed = true,
    this.runsAsAppUid = true,
    this.mounts = const [],
    this.message = '',
    this.interactive = false,
  });

  final String id;
  final String command;
  final String workingDirectory;
  final LinuxTaskStatus status;
  final int? exitCode;
  final String output;
  final String errorOutput;
  final int startedAt;
  final int? finishedAt;
  final bool rootUsed;
  final bool runsAsAppUid;
  final List<String> mounts;
  final String message;
  final bool interactive;
  static const _interactiveLabel = '交互终端';

  Map<String, dynamic> toJson({int maxOutput = 4000, int maxError = 2000}) => {
    'id': id,
    'command': interactive ? _interactiveLabel : redactCredentialUrls(command),
    'workingDirectory': redactCredentialUrls(workingDirectory),
    'status': _taskStatusName(status),
    'exitCode': exitCode,
    // The PTY can echo private input. Never serialize its transcript.
    'output': interactive ? '' : _historyText(output, maxOutput),
    'errorOutput': interactive ? '' : _historyText(errorOutput, maxError),
    'startedAt': startedAt,
    'finishedAt': finishedAt,
    'rootUsed': rootUsed,
    'runsAsAppUid': runsAsAppUid,
    'mounts': mounts.map(redactCredentialUrls).toList(),
    'message': interactive ? '' : redactCredentialUrls(message),
    'interactive': interactive,
  };

  static String _historyText(String text, int limit) {
    // Redact across stream chunk boundaries before truncating the URL.
    final safe = redactCredentialUrls(text);
    return _prefix(safe, limit);
  }

  factory LinuxTask.fromJson(Map<dynamic, dynamic> map) => LinuxTask(
    id: map['id'] as String? ?? '',
    command: map['interactive'] == true
        ? _interactiveLabel
        : redactCredentialUrls(map['command'] as String? ?? ''),
    workingDirectory: redactCredentialUrls(
      map['workingDirectory'] as String? ?? '.',
    ),
    status: _parseTaskStatus(map['status'] as String?),
    exitCode: (map['exitCode'] as num?)?.toInt(),
    output: map['interactive'] == true
        ? ''
        : redactCredentialUrls(map['output'] as String? ?? ''),
    errorOutput: map['interactive'] == true
        ? ''
        : redactCredentialUrls(map['errorOutput'] as String? ?? ''),
    startedAt: (map['startedAt'] as num?)?.toInt() ?? 0,
    finishedAt: (map['finishedAt'] as num?)?.toInt(),
    rootUsed: map['rootUsed'] != false,
    runsAsAppUid: map['runsAsAppUid'] != false,
    mounts:
        (map['mounts'] as List?)
            ?.whereType<String>()
            .map(redactCredentialUrls)
            .toList(growable: false) ??
        const [],
    message: map['interactive'] == true
        ? ''
        : redactCredentialUrls(map['message'] as String? ?? ''),
    interactive: map['interactive'] == true,
  );
}

abstract class LinuxExecutor {
  void listen(void Function(LinuxTaskEvent event) onEvent);
  Future<String> start({
    required String command,
    required String workingDirectory,
  });
  Future<String> cancel(String taskId);
  void dispose();
}

abstract interface class InteractiveLinuxExecutor implements LinuxExecutor {
  Future<String> startInteractive({
    required String command,
    required String workingDirectory,
  });

  Future<void> writeInput(String taskId, String text);
}

class NativeLinuxExecutor implements InteractiveLinuxExecutor {
  NativeLinuxExecutor(this.bridge);

  final LinuxBridge bridge;

  @override
  void listen(void Function(LinuxTaskEvent event) onEvent) {
    bridge.listenTaskEvents(onEvent);
  }

  @override
  Future<String> start({
    required String command,
    required String workingDirectory,
  }) => bridge.runChrootCommand(
    command: command,
    workingDirectory: workingDirectory,
  );

  @override
  Future<String> startInteractive({
    required String command,
    required String workingDirectory,
  }) => bridge.startInteractive(
    command: command,
    workingDirectory: workingDirectory,
  );

  @override
  Future<void> writeInput(String taskId, String text) =>
      bridge.writeInput(taskId, text);

  @override
  Future<String> cancel(String taskId) => bridge.cancelTask(taskId);

  @override
  void dispose() {
    bridge.dispose();
  }
}

// Keep the snapshot with its own invocation. A listener may synchronously
// start another task as soon as it observes completion.
class _TaskRun {
  _TaskRun(this.task);

  LinuxTask task;
  bool submitted = false;
  bool cancelRequested = false;
  bool cancelSent = false;
  Completer<LinuxTask?>? waiter;

  void settle(LinuxTask? result) {
    waiter?.complete(result);
    waiter = null;
  }

  _PendingTaskEvents? pending = _PendingTaskEvents();
  _TaskEvents? events;
}

// Never forget an earlier loss just to remember a newer ID. If the bounded
// index itself fills, treat any unmatched ID as possibly affected.
class _DroppedTaskIds {
  Set<String>? _ids = {};

  void add(String id) {
    final ids = _ids;
    if (ids == null) return;
    ids.add(id);
    if (ids.length > _PendingTaskEvents.limit) _ids = null;
  }

  bool mayContain(String id) => _ids?.contains(id) ?? true;
}

class _PendingTaskEvents {
  static const limit = 4;
  final _buffers = <String, _TaskEvents>{};
  final _lostOutput = _DroppedTaskIds();
  final _lostDone = _DroppedTaskIds();

  void add(LinuxTaskEvent event) {
    final id = event.taskId;
    final existing = _buffers.remove(id);
    if (_buffers.length >= limit) {
      // A stale chunk must not replace a known completion.
      final evict = _buffers.keys
          .where((key) => _buffers[key]!.done == null)
          .firstOrNull;
      if (evict == null) {
        (event.isDone ? _lostDone : _lostOutput).add(id);
        return;
      }
      _buffers.remove(evict);
      _lostOutput.add(evict);
    }
    final events =
        existing ?? _TaskEvents(outputLost: _lostOutput.mayContain(id));
    _buffers[id] = events;
    events.add(event);
  }

  // Null means a completion may have been dropped. A retained completion
  // always takes precedence, even when other IDs overflowed the loss index.
  _TaskEvents? resolve(String id) {
    final events = _buffers[id];
    if (events?.done == null && _lostDone.mayContain(id)) return null;
    return events ?? _TaskEvents(outputLost: _lostOutput.mayContain(id));
  }
}

// Fold output into bounded streams rather than queuing individual chunks.
// A burst of output cannot evict the first terminal event for the same ID.
class _TaskEvents {
  _TaskEvents({required this.outputLost});

  static const lostNotice = '启动期间的输出不完整，已隐藏本次输出。';
  final bool outputLost;
  final stdout = _TaskOutput();
  final stderr = _TaskOutput();
  LinuxTaskEvent? done;

  bool add(LinuxTaskEvent event) {
    if (done != null) return false;
    if (!event.isDone) {
      // A missing prefix can include the start of URL userinfo. Do not
      // publish, persist or forward an unredactable continuation.
      if (outputLost) return false;
      return (event.stream == 'stderr' ? stderr : stdout).add(event.text);
    }
    // Keep only bounded completion metadata, never unrelated event payloads.
    done = LinuxTaskEvent(
      taskId: event.taskId,
      type: 'done',
      status: _prefix(event.status ?? '', 32),
      exitCode: event.exitCode,
      rootUsed: event.rootUsed,
      runsAsAppUid: event.runsAsAppUid,
      mounts: event.mounts
          .take(16)
          .map((path) => _prefix(redactCredentialUrls(path), 512))
          .toList(),
      message: _prefix(redactCredentialUrls(event.message), 4096),
    );
    return true;
  }
}

// Do not bisect a UTF-16 pair when storing a bounded prefix.
String _prefix(String text, int limit) {
  if (limit <= 0) return '';
  if (text.length <= limit) return text;
  final last = text.codeUnitAt(limit - 1);
  return text.substring(
    0,
    last >= 0xd800 && last <= 0xdbff ? limit - 1 : limit,
  );
}

class _TaskOutput {
  static const _limit = LinuxTaskController.maxOutputChars;
  static const _notice = '\n[输出过长，已截断]\n';
  static final _openAuthority = RegExp(r'://[^/\s@]*$');
  String _text = '';
  String _authority = '';
  bool _truncated = false;

  // Until the next delimiter, a host-like prefix could still be userinfo.
  // Never publish it in a live snapshot or at a truncation boundary.
  String get text => _authority.isEmpty ? _text : '$_text://***';
  String get finished => _text + _authority;

  bool add(String chunk) {
    if (_truncated || chunk.isEmpty) return false;
    if (chunk == _notice) {
      _truncate();
      return true;
    }
    final room = _limit - _text.length - _authority.length;
    // Only rescan the unresolved authority or a split :// marker, not the
    // entire terminal transcript on every native output callback.
    final overlap = _text.endsWith(':/')
        ? 2
        : _text.endsWith(':')
        ? 1
        : 0;
    final end = _text.length - overlap;
    final joined = _text.substring(end) + _authority + _prefix(chunk, room);
    final safe = redactCredentialUrls(joined);
    final split = _openAuthority.firstMatch(safe)?.start ?? safe.length;
    _text = _text.substring(0, end) + safe.substring(0, split);
    _authority = safe.substring(split);
    if (chunk.length > room || _text.length + _authority.length > _limit) {
      _truncate();
    }
    return true;
  }

  void _truncate() {
    _text = _prefix(text, _limit) + _notice;
    _authority = '';
    _truncated = true;
  }
}

class LinuxTaskController extends ChangeNotifier {
  LinuxTaskController({required this.executor, this.maxHistory = 20}) {
    executor.listen(_handleEvent);
  }

  static const storageKey = 'linux.tasks.v1';
  static const maxOutputChars = 128 * 1024;
  static const maxInteractiveInputChars = 4096;

  final LinuxExecutor executor;
  final int maxHistory;
  _TaskRun? _run;
  LinuxTask? get current => _run?.task;
  List<LinuxTask> history = [];
  Future<void>? _initialHistory;
  bool _disposed = false;

  bool get busy => current?.status == LinuxTaskStatus.running;

  /// True from the first user stop request until the task has a final state.
  /// This also covers the small window where native start has been submitted
  /// but has not returned its task ID yet.
  bool get cancelling => busy && _run!.cancelRequested;

  bool get canWriteInput {
    final task = current;
    return !_disposed &&
        !cancelling &&
        task != null &&
        task.status == LinuxTaskStatus.running &&
        task.interactive &&
        task.id.isNotEmpty &&
        executor is InteractiveLinuxExecutor;
  }

  Future<void> loadHistory() => _initialHistory ??= _loadHistory();

  Future<void> _loadHistory() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final raw = preferences.getString(storageKey);
      if (raw == null) return;
      final data = jsonDecode(raw);
      if (data is! List) return;
      final loaded = <LinuxTask>[];
      for (final item in data.take(maxHistory)) {
        if (item is Map) {
          try {
            final task = LinuxTask.fromJson(item);
            // A past process cannot establish that it is still running.
            loaded.add(
              task.status == LinuxTaskStatus.running
                  ? _copy(task, status: LinuxTaskStatus.unknown)
                  : task,
            );
          } catch (_) {}
        }
      }
      if (!_disposed) {
        history = loaded;
        _notify();
      }
    } catch (_) {}
  }

  Future<void> clearHistory() async {
    await loadHistory();
    history = [];
    _notify();
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.remove(storageKey);
    } catch (_) {}
  }

  Future<LinuxTask> run({
    required String command,
    required String workingDirectory,
    bool interactive = false,
  }) async => _start(_reserve(command, workingDirectory, interactive));

  /// A non-interactive caller waits for its own invocation, even when a
  /// listener starts another task before the completion notification returns.
  /// Null means the caller stopped waiting or the controller was disposed.
  Future<LinuxTask?> runToCompletion({
    required String command,
    required String workingDirectory,
    required Future<void> cancelWhen,
  }) async {
    final launch = _reserve(command, workingDirectory, false);
    final result = Completer<LinuxTask?>();
    launch.waiter = result;
    unawaited(
      cancelWhen.then<void>((_) {
        if (!_active(launch)) return;
        launch.settle(null);
        unawaited(cancel());
      }),
    );
    // Stopping must also release the caller during a pending native start.
    // Future.any retains an error handler for a late start failure.
    final first = await Future.any<LinuxTask?>([_start(launch), result.future]);
    if (first?.status != LinuxTaskStatus.running) return first;
    return result.future;
  }

  /// A reused native ID must not validate an older result confirmation.
  bool isCurrentResult(LinuxTask task) =>
      !_disposed &&
      identical(current, task) &&
      task.id.isNotEmpty &&
      task.status != LinuxTaskStatus.running;

  _TaskRun _reserve(String command, String workingDirectory, bool interactive) {
    if (_disposed) throw StateError('任务控制器已关闭');
    if (busy) throw StateError('已有 Linux 任务在运行');
    if (command.trim().isEmpty) throw const FormatException('命令不能为空');
    if (command.length > 32768) throw const FormatException('命令过长');
    if (command.contains('\u0000')) throw const FormatException('命令包含非法字符');
    final workdir = validateRelativeWorkdir(workingDirectory);
    if (interactive && executor is! InteractiveLinuxExecutor) {
      throw StateError('当前 Linux 执行器不支持交互终端');
    }
    final launch = _TaskRun(
      LinuxTask(
        id: '',
        command: command,
        workingDirectory: workdir,
        status: LinuxTaskStatus.running,
        startedAt: DateTime.now().millisecondsSinceEpoch,
        interactive: interactive,
      ),
    );
    _run = launch;
    return launch;
  }

  Future<LinuxTask> _start(_TaskRun launch) async {
    final target = executor;
    final command = launch.task.command;
    final workdir = launch.task.workingDirectory;
    _notify();
    // Chat can start the first task before either Linux screen has opened.
    // Reserve the busy slot before awaiting history, not after it.
    await loadHistory();
    if (_disposed) throw StateError('任务控制器已关闭');
    if (launch.cancelRequested) {
      _finish(launch, LinuxTaskStatus.cancelled, '已取消，未启动任务。');
      return launch.task;
    }
    final String id;
    try {
      launch.submitted = true;
      id = launch.task.interactive
          ? await (target as InteractiveLinuxExecutor).startInteractive(
              command: command,
              workingDirectory: workdir,
            )
          : await target.start(command: command, workingDirectory: workdir);
      if (!_validId(id)) throw const FormatException('missing task id');
    } catch (error) {
      // Missing/invalid start replies cannot establish whether a process ran.
      final rejected =
          error is MissingPluginException ||
          error is StateError ||
          (error is PlatformException &&
              const {
                'task_busy',
                'invalid_args',
                'invalid_command',
                'rootfs_missing',
                'pty_unavailable',
                'task_unavailable',
                'su_unavailable',
                'su_denied',
              }.contains(error.code));
      final message = !rejected
          ? '未能确认任务是否启动，结果未知；不会自动重试。'
          : error is PlatformException
          ? redactCredentialUrls(error.message ?? '无法启动任务')
          : 'Linux 环境桥接不可用';
      _finish(
        launch,
        rejected ? LinuxTaskStatus.failed : LinuxTaskStatus.unknown,
        message,
      );
      rethrow;
    }
    if (_disposed) throw StateError('任务控制器已关闭');
    // Trust only the start reply. Publish the matching events atomically so a
    // listener cannot write to or cancel an already completed early task.
    launch.task = _copy(launch.task, id: id);
    launch.events = launch.pending!.resolve(id);
    launch.pending = null;
    if (launch.events == null) {
      _finish(launch, LinuxTaskStatus.unknown, '启动期间的任务结束事件超出缓存，结果未知；不会自动重试。');
      return launch.task;
    }
    _publish(launch);
    if (launch.cancelRequested) unawaited(_sendCancel(launch));
    return launch.task;
  }

  Future<void> cancel() async {
    if (_disposed || !busy || cancelling) return;
    final launch = _run!;
    launch.cancelRequested = true;
    launch.task = _copy(launch.task, message: '正在取消…');
    _notify();
    // Before the ID arrives run() will handle cancellation on either side of
    // the native submission boundary. Do not wait here for a pending start.
    if (launch.task.id.isNotEmpty) await _sendCancel(launch);
  }

  /// Writes only to the currently identified interactive task. There is no
  /// queued/retry path: a changed or finished task simply rejects the write.
  Future<void> writeInput(String text) async {
    if (!canWriteInput) throw StateError('当前没有可写入的交互任务');
    if (text.isEmpty ||
        text.length > maxInteractiveInputChars ||
        text.contains('\u0000')) {
      throw const FormatException('交互输入无效');
    }
    final id = current!.id;
    await (executor as InteractiveLinuxExecutor).writeInput(id, text);
  }

  Future<void> _sendCancel(_TaskRun launch) async {
    if (!_active(launch) || launch.cancelSent) return;
    launch.cancelSent = true;
    final String status;
    try {
      status = await executor.cancel(launch.task.id);
    } catch (_) {
      _finish(launch, LinuxTaskStatus.unknown, '取消请求失败，结果未知；不会自动重试。');
      return;
    }
    // An accepted request isn't proof of termination. Wait for the done event.
    if (status == 'cancel_requested') return;
    if (status == 'cancelled') {
      _finish(launch, LinuxTaskStatus.cancelled, '任务已取消。');
    } else {
      _finish(launch, LinuxTaskStatus.unknown, '取消结果未能确认，任务状态未知；不会自动重试。');
    }
  }

  bool _active(_TaskRun launch) =>
      !_disposed && identical(_run, launch) && busy;

  bool _validId(String id) =>
      id.length <= 256 && id.trim().isNotEmpty && !id.contains('\u0000');

  void _handleEvent(LinuxTaskEvent event) {
    final launch = _run;
    if (launch == null ||
        !_active(launch) ||
        !launch.submitted ||
        !_validId(event.taskId) ||
        (!event.isDone && event.type != 'output')) {
      return;
    }
    if (launch.task.id.isEmpty) {
      launch.pending!.add(event);
      return;
    }
    if (launch.task.id == event.taskId && launch.events!.add(event)) {
      _publish(launch);
    }
  }

  void _publish(_TaskRun launch) {
    final events = launch.events!;
    final done = events.done;
    if (done == null) {
      launch.task = _copy(
        launch.task,
        output: events.stdout.text,
        errorOutput: events.stderr.text,
        message: events.outputLost && !launch.cancelRequested
            ? _TaskEvents.lostNotice
            : null,
      );
      _notify();
      return;
    }
    final status = switch (done.status) {
      'succeeded' => LinuxTaskStatus.succeeded,
      'failed' => LinuxTaskStatus.failed,
      'cancelled' => LinuxTaskStatus.cancelled,
      _ => LinuxTaskStatus.unknown,
    };
    _finish(launch, status, done.message);
  }

  LinuxTask _copy(
    LinuxTask task, {
    String? id,
    String? command,
    LinuxTaskStatus? status,
    int? exitCode,
    String? output,
    String? errorOutput,
    int? finishedAt,
    bool? rootUsed,
    bool? runsAsAppUid,
    List<String>? mounts,
    String? message,
  }) => LinuxTask(
    id: id ?? task.id,
    command: command ?? task.command,
    workingDirectory: task.workingDirectory,
    status: status ?? task.status,
    exitCode: exitCode ?? task.exitCode,
    output: output ?? task.output,
    errorOutput: errorOutput ?? task.errorOutput,
    startedAt: task.startedAt,
    finishedAt: finishedAt ?? task.finishedAt,
    rootUsed: rootUsed ?? task.rootUsed,
    runsAsAppUid: runsAsAppUid ?? task.runsAsAppUid,
    mounts: mounts ?? task.mounts,
    message: message ?? task.message,
    interactive: task.interactive,
  );

  void _finish(_TaskRun launch, LinuxTaskStatus status, String message) {
    if (!_active(launch)) return;
    final events = launch.events;
    final done = events?.done;
    final complete = status != LinuxTaskStatus.unknown && done != null;
    final notStarted =
        !launch.submitted || (status == LinuxTaskStatus.failed && done == null);
    final task = _copy(
      launch.task,
      status: status,
      finishedAt: DateTime.now().millisecondsSinceEpoch,
      output: complete ? events?.stdout.finished : events?.stdout.text,
      errorOutput: complete ? events?.stderr.finished : events?.stderr.text,
      exitCode: done?.exitCode,
      rootUsed: notStarted ? false : done?.rootUsed,
      runsAsAppUid: notStarted ? false : done?.runsAsAppUid,
      mounts: done?.mounts,
      message: events?.outputLost == true
          ? [_TaskEvents.lostNotice, if (message.isNotEmpty) message].join('\n')
          : message,
    );
    launch.task = task;
    // Before a valid ID the start future itself reports rejection or a
    // pre-submission stop. Never replace a start error with a tool result.
    if (task.id.isEmpty) {
      launch.waiter = null;
    } else {
      launch.settle(task);
    }
    launch.pending = null;
    launch.events = null;
    final safeCommand = redactCredentialUrls(task.command);
    history = [
      if (task.interactive)
        _copy(
          task,
          command: LinuxTask._interactiveLabel,
          output: '',
          errorOutput: '',
          message: '',
        )
      else if (safeCommand != task.command)
        _copy(task, command: safeCommand)
      else
        task,
      ...history.where((item) => task.id.isEmpty || item.id != task.id),
    ].take(maxHistory).toList();
    _notify();
    unawaited(_persist());
  }

  Future<void> _persist() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(
        storageKey,
        jsonEncode(history.map((task) => task.toJson()).toList()),
      );
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _run?.settle(null);
    _run?.pending = null;
    _run?.events = null;
    executor.dispose();
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}

String validateRelativeWorkdir(String raw) {
  if (raw.length > 1024 || raw.contains('\u0000')) {
    throw const FormatException('工作目录无效');
  }
  if (raw.startsWith('/')) {
    throw const FormatException('工作目录必须相对于项目目录');
  }
  final parts = <String>[];
  for (final part in raw.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') throw const FormatException('工作目录不能包含 ..');
    parts.add(part);
  }
  return parts.isEmpty ? '.' : parts.join('/');
}

/// Remove URL userinfo from command output before it is shown or stored, so a
/// credential accidentally embedded in a remote URL is not kept in task logs.
String redactCredentialUrls(String text) =>
    text.replaceAll(_urlUserInfo, '://***@');

final _urlUserInfo = RegExp(r'://[^/\s@]+@');

class CommandRisk {
  const CommandRisk({required this.reasons});

  final List<String> reasons;

  bool get readOnly => reasons.isEmpty;
}

CommandRisk assessCommand(String command) {
  final reasons = <String>{};
  void addIf(bool condition, String reason) {
    if (condition) reasons.add(reason);
  }

  addIf(RegExp(r'(^|[;&|]\s*)rm\b').hasMatch(command), '删除文件或目录（rm）');
  addIf(RegExp(r'(^|[^>])>{1,2}').hasMatch(command), '重定向覆盖或追加文件（> / >>）');
  addIf(
    RegExp(r'\b(dd|truncate|shred|mkfs\S*)\b').hasMatch(command),
    '覆盖、截断或格式化数据',
  );
  addIf(RegExp(r'\b(mv|cp)\b').hasMatch(command), '移动或复制文件，可能覆盖目标');
  addIf(RegExp(r'\bsed\s+[^\n]*-i').hasMatch(command), '原地修改文件（sed -i）');
  addIf(RegExp(r'\b(chmod|chown)\s+[^\n]*-R').hasMatch(command), '递归修改权限或所有者');
  addIf(
    RegExp(
      r'\b(apk\s+(add|del|upgrade|fix)|pip\s+install|npm\s+install\s+-g|apt(-get)?\s+(install|remove|upgrade)|yum\s+install|dnf\s+install)\b',
    ).hasMatch(command),
    '在 Linux rootfs 内安装或卸载软件（可能联网并修改 rootfs）',
  );
  addIf(
    RegExp(r'\b(systemctl|service|sysctl)\b').hasMatch(command) ||
        command.contains('/etc/'),
    '可能修改 Linux 系统配置',
  );
  addIf(
    RegExp(
      r'\bgit\s+(reset|clean|commit|push|rebase|merge|branch\s+-[dD]|checkout|switch)\b',
    ).hasMatch(command),
    'Git 写操作或切换分支',
  );
  addIf(
    RegExp(r'\b(curl|wget)\b').hasMatch(command) ||
        RegExp(r'\bgit\s+(clone|fetch|pull|push)\b').hasMatch(command),
    '网络访问或远程操作',
  );
  addIf(
    RegExp(r'\b(sudo|su)\b').hasMatch(command) ||
        RegExp(r'\b(mount|umount|chroot)\b').hasMatch(command),
    '尝试提权或挂载（命令以应用 UID 运行，不含 Root 权限）',
  );
  return CommandRisk(reasons: reasons.toList(growable: false));
}

class LinuxGitCommands {
  static const status = 'git status --short --branch';
  static const diff = 'git diff';
  static const diffStaged = 'git diff --staged';
  static const log = 'git log --oneline -n 20';
  static const branches = 'git branch -vv';
  static const remote = 'git remote -v';
  static const push = 'git push';

  static String createBranch(String name) =>
      'git switch -c ${_quote(validateBranchName(name))}';

  static String switchBranch(String name) =>
      'git switch ${_quote(validateBranchName(name))}';

  static String commit(String message) =>
      'git add -A && git commit -m ${_quote(validateCommitMessage(message))}';

  static String newProject(String name) =>
      'mkdir ${_quote(validateProjectName(name))} && git -C ${_quote(name)} init';

  static String _quote(String value) => "'${value.replaceAll("'", "'\\''")}'";
}

String validateBranchName(String raw) {
  final value = raw.trim();
  if (value.isEmpty || value.length > 200) {
    throw const FormatException('分支名无效');
  }
  if (value.startsWith('-') ||
      value.startsWith('/') ||
      value.endsWith('/') ||
      value.endsWith('.lock') ||
      value.endsWith('.') ||
      value.contains('..') ||
      value.contains('//') ||
      value.contains('@{') ||
      RegExp(r'[\s~^:?*\[\\\u0000]').hasMatch(value)) {
    throw const FormatException('分支名无效');
  }
  return value;
}

String validateCommitMessage(String raw) {
  final value = raw.trim();
  if (value.isEmpty) throw const FormatException('提交说明不能为空');
  if (value.length > 4096 || value.contains('\u0000')) {
    throw const FormatException('提交说明无效');
  }
  return value;
}

String validateProjectName(String raw) {
  final value = raw.trim();
  if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$').hasMatch(value)) {
    throw const FormatException('项目名只能包含字母、数字、点、下划线和短横线');
  }
  return value;
}

/// Linux 环境页、状态页终端卡和模型工具共用同一个任务控制器及原生事件流。
class LinuxTaskHub {
  LinuxTaskHub._() {
    controller.addListener(
      () => _feedback.update(controller.current?.status.name),
    );
  }

  static final LinuxTaskHub instance = LinuxTaskHub._();

  final LinuxBridge bridge = const LinuxBridge();
  final _feedback = PetTaskFeedback();
  late final LinuxTaskController controller = LinuxTaskController(
    executor: NativeLinuxExecutor(bridge),
  );
}
