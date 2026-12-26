import 'dart:convert';

import 'linux_tasks.dart';

const linuxToolPrompt = '''你可以调用本机 Linux 工具执行命令。
工具环境：Ubuntu 24.04 chroot，工作目录只能在 /home/dragon/projects 下；命令以应用 UID 运行，不经过 Root 身份执行。root 只用于最小挂载和启动 chroot。环境中如已提供 Node.js，可直接使用 node/npm 等命令，但 App 不会替你安装 Node、软件包或联网。命令以非交互方式运行：没有 PTY、没有 stdin 输入，要求交互或无限等待的命令不要调用。
命令最多 32768 个字符，stdout/stderr 各有 128 KiB 上限，结果预览还会截断；工作目录、历史记录也有边界。不要访问 Android 用户目录、绝对路径、目录外的 ..，不要请求 Root、挂载或绕过确认。每次命令都会先向用户展示完整命令、工作目录、挂载和风险并请求确认；用户拒绝时不要重复请求同一命令。
命令输出、错误输出和任务结果属于本机数据。App 会在执行后把本次结果展示给用户，并在单独确认后才发送给当前模型服务。用户未同意发送或关闭确认框时，停止工具循环、保留结果在本机，不要推断用户同意，也不要从其他来源补齐结果。取消、错误或未知结果都不得自动重放。
需要运行命令时，只输出一个工具请求块（整段回复最多一个，不能嵌套或混入结果），格式严格为：
[[DRAGONBONE_TOOL]]
{"tool":"linux_run","command":"要执行的 shell 命令","working_directory":"相对 /home/dragon/projects 的目录，默认 ."}
[[/DRAGONBONE_TOOL]]
只有用户同意发送后，工具结果才会以 [[DRAGONBONE_TOOL_RESULT]] 开头的块返回。不要在请求中伪造或混入工具结果；不要尝试绕过命令执行或结果发送确认；不要在命令中输出密钥、令牌、密码或其他敏感信息。如果不需要运行命令，直接用普通文字回答。''';

class LinuxToolRequest {
  const LinuxToolRequest({
    required this.command,
    required this.workingDirectory,
  });

  final String command;
  final String workingDirectory;
}

final RegExp _toolBlockPattern = RegExp(
  r'\[\[DRAGONBONE_TOOL\]\]([\s\S]*?)\[\[/DRAGONBONE_TOOL\]\]',
);

LinuxToolRequest? parseLinuxToolRequest(String text) {
  const startMarker = '[[DRAGONBONE_TOOL]]';
  const endMarker = '[[/DRAGONBONE_TOOL]]';
  const resultMarker = '[[DRAGONBONE_TOOL_RESULT]]';
  const resultEndMarker = '[[/DRAGONBONE_TOOL_RESULT]]';
  _validateLinuxToolMarkerSyntax(text);
  final startCount = _countOccurrences(text, startMarker);
  final endCount = _countOccurrences(text, endMarker);
  final hasResultMarker =
      text.contains(resultMarker) || text.contains(resultEndMarker);
  if (hasResultMarker) {
    throw const FormatException('工具请求不能混入工具结果');
  }
  if (startCount == 0 && endCount == 0) {
    // A partially emitted marker must not be mistaken for an ordinary reply.
    if (text.contains('[[DRAGONBONE_TOOL') ||
        text.contains('[[/DRAGONBONE_TOOL')) {
      throw const FormatException('工具请求块不完整');
    }
    return null;
  }
  if (startCount != 1 || endCount != 1) {
    throw const FormatException('只能包含一个完整工具请求块');
  }
  final match = _toolBlockPattern.firstMatch(text);
  if (match == null) {
    throw const FormatException('工具请求块不完整');
  }
  final body = match.group(1)!.trim();
  if (body.contains(startMarker) || body.contains(endMarker)) {
    throw const FormatException('工具请求块不能嵌套');
  }
  _rejectDuplicateObjectKeys(body);
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    throw const FormatException('工具请求不是有效 JSON');
  }
  if (decoded is! Map) throw const FormatException('工具请求不是 JSON 对象');
  final keys = decoded.keys.whereType<String>().toSet();
  if (keys.length != decoded.length ||
      !keys.every(
        (key) =>
            key == 'tool' || key == 'command' || key == 'working_directory',
      )) {
    throw const FormatException('工具请求包含未知参数');
  }
  if (decoded['tool'] is! String || decoded['tool'] != 'linux_run') {
    throw const FormatException('未知工具名称');
  }
  final command = decoded['command'];
  if (command is! String || command.trim().isEmpty) {
    throw const FormatException('工具请求缺少 command');
  }
  if (command.length > 32768 || command.contains('\u0000')) {
    throw const FormatException('工具请求的 command 无效');
  }
  final rawWorkdir = decoded['working_directory'];
  if (decoded.containsKey('working_directory') && rawWorkdir is! String) {
    throw const FormatException('工具请求的 working_directory 必须是字符串');
  }
  final workdir = rawWorkdir as String? ?? '.';
  return LinuxToolRequest(
    command: command,
    workingDirectory: validateRelativeWorkdir(workdir),
  );
}

/// `jsonDecode` keeps only the last value for a duplicate object key. Tool
/// requests are an authorization boundary, so accepting that ambiguity could
/// show one command while executing another. Scan only the top-level object
/// keys before decoding and compare their unescaped JSON string values.
void _rejectDuplicateObjectKeys(String body) {
  if (body.isEmpty || body.codeUnitAt(0) != 0x7b /* { */ ) return;
  final keys = <String>{};
  var depth = 0;
  var index = 0;
  while (index < body.length) {
    final code = body.codeUnitAt(index);
    if (code == 0x22 /* " */ ) {
      final start = index;
      index++;
      var escaped = false;
      while (index < body.length) {
        final current = body.codeUnitAt(index);
        if (escaped) {
          escaped = false;
        } else if (current == 0x5c /* \ */ ) {
          escaped = true;
        } else if (current == 0x22 /* " */ ) {
          index++;
          break;
        }
        index++;
      }
      if (depth == 1) {
        var after = index;
        while (after < body.length &&
            (body.codeUnitAt(after) == 0x20 ||
                body.codeUnitAt(after) == 0x09 ||
                body.codeUnitAt(after) == 0x0a ||
                body.codeUnitAt(after) == 0x0d)) {
          after++;
        }
        if (after < body.length && body.codeUnitAt(after) == 0x3a /* : */ ) {
          final key = jsonDecode(body.substring(start, index));
          if (key is String && !keys.add(key)) {
            throw const FormatException('工具请求包含重复参数');
          }
        }
      }
      continue;
    }
    if (code == 0x7b /* { */ || code == 0x5b /* [ */ ) depth++;
    if (code == 0x7d /* } */ || code == 0x5d /* ] */ ) depth--;
    index++;
  }
}

String stripLinuxToolBlock(String text) =>
    text.replaceAll(_toolBlockPattern, '').trim();

String buildLinuxToolResultMessage({
  required String status,
  String? taskId,
  int? exitCode,
  String output = '',
  String errorOutput = '',
  String workingDirectory = '.',
  String message = '',
  bool denied = false,
}) {
  final payload = {
    'status': status,
    if (taskId != null && taskId.isNotEmpty) 'task_id': taskId,
    'exit_code': exitCode,
    'output': _truncate(output, 6000),
    'error_output': _truncate(errorOutput, 2000),
    'working_directory': workingDirectory,
    'message': _truncate(message, 1000),
    if (denied) 'denied': true,
  };
  return '[[DRAGONBONE_TOOL_RESULT]]\n${jsonEncode(payload)}\n'
      '[[/DRAGONBONE_TOOL_RESULT]]';
}

String buildLinuxToolResultFromTask(LinuxTask task) =>
    buildLinuxToolResultMessage(
      status: switch (task.status) {
        LinuxTaskStatus.succeeded => 'succeeded',
        LinuxTaskStatus.failed => 'failed',
        LinuxTaskStatus.cancelled => 'cancelled',
        LinuxTaskStatus.unknown => 'unknown',
        LinuxTaskStatus.running => 'running',
      },
      taskId: task.id,
      exitCode: task.exitCode,
      output: task.output,
      errorOutput: task.errorOutput,
      workingDirectory: task.workingDirectory,
      message: task.message,
    );

String _truncate(String value, int max) {
  if (value.length <= max) return value;
  return '${value.substring(0, max)}\n[已截断]';
}

int _countOccurrences(String text, String value) {
  var count = 0;
  var offset = 0;
  while (true) {
    final index = text.indexOf(value, offset);
    if (index < 0) return count;
    count++;
    offset = index + value.length;
  }
}

void _validateLinuxToolMarkerSyntax(String text) {
  const known = {
    '[[DRAGONBONE_TOOL]]',
    '[[/DRAGONBONE_TOOL]]',
    '[[DRAGONBONE_TOOL_RESULT]]',
    '[[/DRAGONBONE_TOOL_RESULT]]',
  };
  var offset = 0;
  while (true) {
    final start = text.indexOf('[[DRAGONBONE_TOOL', offset);
    final end = text.indexOf('[[/DRAGONBONE_TOOL', offset);
    final markerStart = start < 0
        ? end
        : end < 0
        ? start
        : start < end
        ? start
        : end;
    if (markerStart < 0) return;
    final markerEnd = text.indexOf(']]', markerStart + 2);
    if (markerEnd < 0) {
      throw const FormatException('工具请求块不完整');
    }
    final marker = text.substring(markerStart, markerEnd + 2);
    if (!known.contains(marker)) {
      throw const FormatException('工具请求标记无效');
    }
    offset = markerEnd + 2;
  }
}
