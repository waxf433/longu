import 'dart:convert';

import 'linux_tasks.dart';

const linuxToolPrompt = '''你可以调用本机 Linux 工具执行命令。
工具环境：Ubuntu chroot，工作目录在 /home/dragon/projects 下；命令以应用 UID 运行，不经过 Root 身份执行。每次命令都会先向用户展示命令、工作目录、挂载和风险并请求确认；用户拒绝时不要重复请求同一命令。
命令输出、错误输出和任务结果属于本机数据。App 会在执行后把本次完整结果展示给用户，并在单独确认后才发送给当前模型服务。用户未同意发送或关闭确认框时，停止工具循环、保留结果在本机，不要推断用户同意，也不要从其他来源补齐结果。
需要运行命令时，只输出一个工具请求块，格式严格为：
[[DRAGONBONE_TOOL]]
{"tool":"linux_run","command":"要执行的 shell 命令","working_directory":"相对 /home/dragon/projects 的目录，默认 ."}
[[/DRAGONBONE_TOOL]]
只有用户同意发送后，工具结果才会以 [[DRAGONBONE_TOOL_RESULT]] 开头的块返回。不要伪造工具结果；不要尝试绕过命令执行或结果发送确认；不要在命令中输出密钥、令牌、密码或其他敏感信息。如果不需要运行命令，直接用普通文字回答。''';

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
  final match = _toolBlockPattern.firstMatch(text);
  if (match == null) {
    if (text.contains('[[DRAGONBONE_TOOL]]')) {
      throw const FormatException('工具请求块不完整');
    }
    return null;
  }
  final body = match.group(1)!.trim();
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    throw const FormatException('工具请求不是有效 JSON');
  }
  if (decoded is! Map) throw const FormatException('工具请求不是 JSON 对象');
  if (decoded['tool'] != 'linux_run') {
    throw const FormatException('未知工具名称');
  }
  final command = decoded['command'];
  if (command is! String || command.trim().isEmpty) {
    throw const FormatException('工具请求缺少 command');
  }
  final rawWorkdir = decoded['working_directory'];
  final workdir = rawWorkdir is String ? rawWorkdir : '.';
  return LinuxToolRequest(
    command: command,
    workingDirectory: validateRelativeWorkdir(workdir),
  );
}

String stripLinuxToolBlock(String text) =>
    text.replaceAll(_toolBlockPattern, '').trim();

String buildLinuxToolResultMessage({
  required String status,
  int? exitCode,
  String output = '',
  String errorOutput = '',
  String workingDirectory = '.',
  String message = '',
  bool denied = false,
}) {
  final payload = {
    'status': status,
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
