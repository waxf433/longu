import 'dart:convert';

import 'package:dragonbone/linux/linux_agent_tools.dart';
import 'package:dragonbone/linux/linux_tasks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses and strips a linux_run tool block', () {
    const raw =
        '先检查一下。\n[[DRAGONBONE_TOOL]]\n'
        '{"tool":"linux_run","command":"ls -la","working_directory":"demo/src"}\n'
        '[[/DRAGONBONE_TOOL]]';
    final request = parseLinuxToolRequest(raw);
    expect(request, isNotNull);
    expect(request!.command, 'ls -la');
    expect(request.workingDirectory, 'demo/src');
    expect(stripLinuxToolBlock(raw), '先检查一下。');
    expect(parseLinuxToolRequest('普通回答'), isNull);
    expect(stripLinuxToolBlock('普通回答'), '普通回答');
  });

  test('defaults working directory and rejects invalid tool requests', () {
    final request = parseLinuxToolRequest(
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd"}[[/DRAGONBONE_TOOL]]',
    );
    expect(request!.workingDirectory, '.');
    for (final bad in [
      '[[DRAGONBONE_TOOL]]not json[[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]]{"tool":"other","command":"pwd"}[[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":""}[[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd","working_directory":".."}[[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd"}',
      '说明 [[DRAGONBONE_TOOL_EXTRA]]\n[[DRAGONBONE_TOOL]]'
          '{"tool":"linux_run","command":"pwd"}[[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd","working_directory":7}[[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd","working_directory":null}[[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd","extra":true}[[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]][{"tool":"linux_run","command":"pwd"}][[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd"}[[/DRAGONBONE_TOOL]]\n'
          '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"id"}[[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd"} '
          '[[DRAGONBONE_TOOL_RESULT]]{"status":"succeeded"}[[/DRAGONBONE_TOOL_RESULT]]',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd","tool":7}[[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd","command":"id"}[[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd","\\u0063ommand":"id"}[[/DRAGONBONE_TOOL]]',
    ]) {
      expect(
        () => parseLinuxToolRequest(bad),
        throwsA(isA<FormatException>()),
        reason: bad,
      );
    }
  });

  test('allows ordinary preface but rejects nested and partial blocks', () {
    const valid =
        '我会先检查目录。\n[[DRAGONBONE_TOOL]]'
        '{"tool":"linux_run","command":"pwd"}'
        '[[/DRAGONBONE_TOOL]]';
    expect(parseLinuxToolRequest(valid), isNotNull);
    for (final bad in [
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd"}',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd"}[[/DRAGONBONE_TOOL',
      '[[DRAGONBONE_TOOL]][[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"pwd"}'
          '[[/DRAGONBONE_TOOL]][[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL]]{"tool":"linux_run","command":"[[DRAGONBONE_TOOL]]"}'
          '[[/DRAGONBONE_TOOL]]',
      '[[DRAGONBONE_TOOL_RESULT]]{"status":"succeeded"}[[/DRAGONBONE_TOOL_RESULT]]',
    ]) {
      expect(
        () => parseLinuxToolRequest(bad),
        throwsA(isA<FormatException>()),
        reason: bad,
      );
    }
  });

  test('rejects command values beyond the controller bound', () {
    final command = 'x' * 32769;
    final raw =
        '[[DRAGONBONE_TOOL]]${jsonEncode({'tool': 'linux_run', 'command': command})}'
        '[[/DRAGONBONE_TOOL]]';
    expect(() => parseLinuxToolRequest(raw), throwsA(isA<FormatException>()));
  });

  test('builds bounded tool result messages and truncates output', () {
    final result = buildLinuxToolResultMessage(
      status: 'succeeded',
      exitCode: 0,
      output: 'x' * 7000,
      workingDirectory: 'demo',
    );
    expect(result, contains('[[DRAGONBONE_TOOL_RESULT]]'));
    expect(result, contains('[[/DRAGONBONE_TOOL_RESULT]]'));
    expect(result, contains('"status":"succeeded"'));
    expect(result, contains('已截断'));
    expect(result.length, lessThan(7000));

    final denied = buildLinuxToolResultMessage(
      status: 'denied',
      denied: true,
      message: '用户拒绝',
    );
    expect(denied, contains('"denied":true'));
    expect(denied, contains('用户拒绝'));
  });

  test('builds a result from a Linux task', () {
    const task = LinuxTask(
      id: 't1',
      command: 'ls',
      workingDirectory: 'demo',
      status: LinuxTaskStatus.failed,
      exitCode: 2,
      output: 'out',
      errorOutput: 'err',
      startedAt: 1,
      message: 'failed',
    );
    final result = buildLinuxToolResultFromTask(task);
    expect(result, contains('"status":"failed"'));
    expect(result, contains('"task_id":"t1"'));
    expect(result, contains('"exit_code":2'));
    expect(result, contains('err'));
  });
}
