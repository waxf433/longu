import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'linux_environment.dart';
import 'pet_task_feedback.dart';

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
    case 'succeeded':
      return LinuxTaskStatus.succeeded;
    case 'failed':
      return LinuxTaskStatus.failed;
    case 'cancelled':
      return LinuxTaskStatus.cancelled;
    case 'unknown':
      return LinuxTaskStatus.unknown;
    default:
      return LinuxTaskStatus.running;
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

  Map<String, dynamic> toJson({int maxOutput = 4000, int maxError = 2000}) => {
    'id': id,
    'command': redactCredentialUrls(command),
    'workingDirectory': redactCredentialUrls(workingDirectory),
    'status': _taskStatusName(status),
    'exitCode': exitCode,
    'output': _historyText(output, maxOutput),
    'errorOutput': _historyText(errorOutput, maxError),
    'startedAt': startedAt,
    'finishedAt': finishedAt,
    'rootUsed': rootUsed,
    'runsAsAppUid': runsAsAppUid,
    'mounts': mounts,
    'message': redactCredentialUrls(message),
  };

  static String _historyText(String text, int limit) {
    // Redact across stream chunk boundaries before truncating the URL.
    final safe = redactCredentialUrls(text);
    return safe.length > limit ? safe.substring(0, limit) : safe;
  }

  factory LinuxTask.fromJson(Map<dynamic, dynamic> map) => LinuxTask(
    id: map['id'] as String? ?? '',
    command: map['command'] as String? ?? '',
    workingDirectory: map['workingDirectory'] as String? ?? '.',
    status: _parseTaskStatus(map['status'] as String?),
    exitCode: (map['exitCode'] as num?)?.toInt(),
    output: map['output'] as String? ?? '',
    errorOutput: map['errorOutput'] as String? ?? '',
    startedAt: (map['startedAt'] as num?)?.toInt() ?? 0,
    finishedAt: (map['finishedAt'] as num?)?.toInt(),
    rootUsed: map['rootUsed'] != false,
    runsAsAppUid: map['runsAsAppUid'] != false,
    mounts:
        (map['mounts'] as List?)?.whereType<String>().toList(growable: false) ??
        const [],
    message: map['message'] as String? ?? '',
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

class NativeLinuxExecutor implements LinuxExecutor {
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
  Future<String> cancel(String taskId) => bridge.cancelTask(taskId);

  @override
  void dispose() {
    bridge.dispose();
  }
}

class LinuxTaskController extends ChangeNotifier {
  LinuxTaskController({required this.executor, this.maxHistory = 20}) {
    executor.listen(_handleEvent);
  }

  static const storageKey = 'linux.tasks.v1';
  static const maxOutputChars = 128 * 1024;
  static const _truncatedNotice = '\n[输出过长，已截断]\n';

  final LinuxExecutor executor;
  final int maxHistory;
  LinuxTask? current;
  List<LinuxTask> history = [];
  String? _activeId;
  String? _cancellingId;
  Future<void>? _initialHistory;
  bool _disposed = false;

  bool get busy =>
      current != null && current!.status == LinuxTaskStatus.running;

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
            loaded.add(LinuxTask.fromJson(item));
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
  }) async {
    if (busy) throw StateError('已有 Linux 任务在运行');
    if (command.trim().isEmpty) throw const FormatException('命令不能为空');
    if (command.length > 32768) throw const FormatException('命令过长');
    if (command.contains('\u0000')) throw const FormatException('命令包含非法字符');
    final workdir = validateRelativeWorkdir(workingDirectory);
    final startedAt = DateTime.now().millisecondsSinceEpoch;
    current = LinuxTask(
      id: '',
      command: command,
      workingDirectory: workdir,
      status: LinuxTaskStatus.running,
      startedAt: startedAt,
    );
    _activeId = null;
    _notify();
    // Chat can start the first task before either Linux screen has opened.
    // Reserve the busy slot before awaiting history, not after it.
    await loadHistory();
    if (_disposed) throw StateError('任务控制器已关闭');
    try {
      final id = await executor.start(
        command: command,
        workingDirectory: workdir,
      );
      _activeId = id;
      final task = current;
      if (task != null && task.id.isEmpty) {
        current = LinuxTask(
          id: id,
          command: task.command,
          workingDirectory: task.workingDirectory,
          status: task.status,
          exitCode: task.exitCode,
          output: task.output,
          errorOutput: task.errorOutput,
          startedAt: task.startedAt,
          finishedAt: task.finishedAt,
          rootUsed: task.rootUsed,
          runsAsAppUid: task.runsAsAppUid,
          mounts: task.mounts,
          message: task.message,
        );
        _notify();
      }
      return current!;
    } catch (error) {
      final message = error is PlatformException
          ? (error.message ?? '无法启动任务')
          : error is MissingPluginException
          ? 'Linux 环境桥接不可用'
          : '无法启动任务';
      final task = current;
      if (task != null) {
        current = LinuxTask(
          id: task.id,
          command: task.command,
          workingDirectory: task.workingDirectory,
          status: LinuxTaskStatus.failed,
          exitCode: task.exitCode,
          output: task.output,
          errorOutput: task.errorOutput,
          startedAt: task.startedAt,
          finishedAt: DateTime.now().millisecondsSinceEpoch,
          rootUsed: task.rootUsed,
          runsAsAppUid: task.runsAsAppUid,
          mounts: task.mounts,
          message: message,
        );
        _finish(current!);
      }
      rethrow;
    }
  }

  Future<void> cancel() async {
    final task = current;
    final id = _activeId;
    if (task == null || task.status != LinuxTaskStatus.running || id == null) {
      return;
    }
    if (_cancellingId == id) return;
    _cancellingId = id;
    _replaceCurrent(_copy(task, message: '正在取消…'));
    try {
      final status = await executor.cancel(id);
      if (_activeId != id || !busy) return;
      if (status == 'cancel_requested') {
        // The final task event decides the outcome. Never retry automatically.
        return;
      }
      if (status == 'cancelled') {
        final updated = current ?? task;
        final finished = _copy(
          updated,
          status: LinuxTaskStatus.cancelled,
          message: '任务已取消。',
          finishedAt: DateTime.now().millisecondsSinceEpoch,
        );
        current = finished;
        _finish(finished);
        return;
      }
      final updated = current ?? task;
      final unknown = _copy(
        updated,
        status: LinuxTaskStatus.unknown,
        message: '取消结果未能确认，任务状态未知；不会自动重试。',
        finishedAt: DateTime.now().millisecondsSinceEpoch,
      );
      current = unknown;
      _finish(unknown);
    } catch (_) {
      if (_activeId != id || !busy) return;
      final updated = current ?? task;
      final unknown = _copy(
        updated,
        status: LinuxTaskStatus.unknown,
        message: '取消请求失败，结果未知；不会自动重试。',
        finishedAt: DateTime.now().millisecondsSinceEpoch,
      );
      current = unknown;
      _finish(unknown);
    }
  }

  void _handleEvent(LinuxTaskEvent event) {
    final task = current;
    if (task == null || task.status != LinuxTaskStatus.running) return;
    _activeId ??= event.taskId;
    if (event.taskId != _activeId) return;
    if (event.isDone) {
      final status = switch (event.status) {
        'succeeded' => LinuxTaskStatus.succeeded,
        'failed' => LinuxTaskStatus.failed,
        'cancelled' => LinuxTaskStatus.cancelled,
        _ => LinuxTaskStatus.unknown,
      };
      final finished = LinuxTask(
        id: task.id,
        command: task.command,
        workingDirectory: task.workingDirectory,
        status: status,
        exitCode: event.exitCode,
        output: task.output,
        errorOutput: task.errorOutput,
        startedAt: task.startedAt,
        finishedAt: DateTime.now().millisecondsSinceEpoch,
        rootUsed: event.rootUsed,
        runsAsAppUid: event.runsAsAppUid,
        mounts: event.mounts.isEmpty ? task.mounts : event.mounts,
        message: event.message,
      );
      current = finished;
      _finish(finished);
    } else if (event.type == 'output') {
      final text = redactCredentialUrls(event.text);
      final updated = event.stream == 'stderr'
          ? _copy(task, errorOutput: _appendBounded(task.errorOutput, text))
          : _copy(task, output: _appendBounded(task.output, text));
      current = updated;
      _notify();
    }
  }

  String _appendBounded(String current, String chunk) {
    if (current.length >= maxOutputChars) return current;
    final remaining = maxOutputChars - current.length;
    if (chunk.length <= remaining) return current + chunk;
    return current + chunk.substring(0, remaining) + _truncatedNotice;
  }

  void _replaceCurrent(LinuxTask task) {
    current = task;
    _notify();
  }

  LinuxTask _copy(
    LinuxTask task, {
    LinuxTaskStatus? status,
    int? exitCode,
    String? output,
    String? errorOutput,
    int? finishedAt,
    String? message,
  }) => LinuxTask(
    id: task.id,
    command: task.command,
    workingDirectory: task.workingDirectory,
    status: status ?? task.status,
    exitCode: exitCode ?? task.exitCode,
    output: output ?? task.output,
    errorOutput: errorOutput ?? task.errorOutput,
    startedAt: task.startedAt,
    finishedAt: finishedAt ?? task.finishedAt,
    rootUsed: task.rootUsed,
    runsAsAppUid: task.runsAsAppUid,
    mounts: task.mounts,
    message: message ?? task.message,
  );

  void _finish(LinuxTask task) {
    _activeId = null;
    _cancellingId = null;
    history = [
      task,
      ...history.where((item) => item.id != task.id),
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
    text.replaceAllMapped(RegExp(r'://[^/\s@]+@'), (_) => '://***@');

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

/// Shared Linux task runtime for the whole app. The Linux settings page, the
/// home drawer terminal card and model tool calls all observe the same task
/// controller and the same native event stream.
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
