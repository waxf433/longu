import 'package:dragonbone/linux_environment.dart';
import 'package:dragonbone/linux_tasks.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeExecutor implements LinuxExecutor {
  void Function(LinuxTaskEvent event)? _onEvent;
  final List<Map<String, String>> starts = [];
  final List<String> cancels = [];
  String cancelStatus = 'cancel_requested';
  bool failStart = false;
  String nextId = 'task-1';

  @override
  void listen(void Function(LinuxTaskEvent event) onEvent) {
    _onEvent = onEvent;
  }

  @override
  Future<String> start({
    required String command,
    required String workingDirectory,
  }) async {
    starts.add({'command': command, 'workingDirectory': workingDirectory});
    if (failStart) {
      throw PlatformException(code: 'task_busy', message: '已有 Linux 任务在运行');
    }
    return nextId;
  }

  @override
  Future<String> cancel(String taskId) async {
    cancels.add(taskId);
    return cancelStatus;
  }

  @override
  void dispose() {}

  void emit(LinuxTaskEvent event) => _onEvent?.call(event);
}

LinuxTaskEvent _output(
  String taskId,
  String text, {
  String stream = 'stdout',
}) =>
    LinuxTaskEvent(taskId: taskId, type: 'output', stream: stream, text: text);

LinuxTaskEvent _done(
  String taskId, {
  String status = 'succeeded',
  int? exitCode = 0,
  String message = '',
}) => LinuxTaskEvent(
  taskId: taskId,
  type: 'done',
  status: status,
  exitCode: exitCode,
  message: message,
  rootUsed: true,
  runsAsAppUid: true,
  mounts: const ['/proc'],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('run streams output and records a succeeded task', () async {
    final executor = _FakeExecutor();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    final started = await controller.run(
      command: 'ls -la',
      workingDirectory: './proj//sub',
    );
    expect(started.id, 'task-1');
    expect(executor.starts.single['workingDirectory'], 'proj/sub');
    expect(controller.busy, isTrue);
    executor.emit(_output('task-1', 'hello\n'));
    executor.emit(_output('task-1', 'oops\n', stream: 'stderr'));
    expect(controller.current!.output, 'hello\n');
    expect(controller.current!.errorOutput, 'oops\n');
    executor.emit(_done('task-1'));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(controller.current!.status, LinuxTaskStatus.succeeded);
    expect(controller.current!.exitCode, 0);
    expect(controller.current!.rootUsed, isTrue);
    expect(controller.current!.runsAsAppUid, isTrue);
    expect(controller.current!.mounts, ['/proc']);
    expect(controller.history.single.id, 'task-1');
    expect(controller.busy, isFalse);
  });

  test(
    'first chat task preserves history without opening Linux settings',
    () async {
      final first = _FakeExecutor();
      final old = LinuxTaskController(executor: first);
      addTearDown(old.dispose);
      await old.run(command: 'pwd', workingDirectory: '.');
      first.emit(_done('task-1'));
      await Future<void>.delayed(Duration.zero);
      final next = _FakeExecutor()..nextId = 'task-2';
      final cold = LinuxTaskController(executor: next);
      addTearDown(cold.dispose);
      await cold.run(command: 'ls', workingDirectory: '.');
      next.emit(_done('task-2'));
      expect(cold.history.map((task) => task.id), ['task-2', 'task-1']);
    },
  );

  test(
    'two surfaces cannot duplicate cancellation or override completion',
    () async {
      final executor = _FakeExecutor()..cancelStatus = 'unknown';
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      await controller.run(command: 'pwd', workingDirectory: '.');
      final request = controller.cancel();
      final duplicate = controller.cancel();
      executor.emit(_done('task-1'));
      await Future.wait([request, duplicate]);
      expect(executor.cancels, ['task-1']);
      expect(controller.history.single.status, LinuxTaskStatus.succeeded);
    },
  );

  test('invalid command or workdir never starts an executor', () async {
    final executor = _FakeExecutor();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    for (final workdir in ['..', 'a/../b', '/etc', 'a\u0000b']) {
      await expectLater(
        controller.run(command: 'ls', workingDirectory: workdir),
        throwsA(isA<FormatException>()),
      );
    }
    await expectLater(
      controller.run(command: '   ', workingDirectory: '.'),
      throwsA(isA<FormatException>()),
    );
    expect(executor.starts, isEmpty);
  });

  test('start failure is visible and not retried', () async {
    final executor = _FakeExecutor()..failStart = true;
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await expectLater(
      controller.run(command: 'ls', workingDirectory: '.'),
      throwsA(isA<PlatformException>()),
    );
    expect(controller.current!.status, LinuxTaskStatus.failed);
    expect(controller.current!.message, contains('已有 Linux 任务'));
    expect(executor.starts.length, 1);
  });

  test('cancel waits for final event and never auto retries', () async {
    final executor = _FakeExecutor();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await controller.run(command: 'sleep 99', workingDirectory: '.');
    await controller.cancel();
    expect(executor.cancels, ['task-1']);
    expect(controller.current!.status, LinuxTaskStatus.running);
    expect(controller.current!.message, contains('正在取消'));
    executor.emit(
      _done('task-1', status: 'cancelled', exitCode: null, message: '任务已取消。'),
    );
    expect(controller.current!.status, LinuxTaskStatus.cancelled);
    expect(executor.starts.length, 1);
  });

  test('uncertain cancel and unknown result are reported as unknown', () async {
    final executor = _FakeExecutor()..cancelStatus = 'unknown';
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await controller.run(command: 'sleep 99', workingDirectory: '.');
    await controller.cancel();
    expect(controller.current!.status, LinuxTaskStatus.unknown);
    expect(controller.current!.message, contains('不会自动重试'));
    expect(executor.starts.length, 1);

    final second = _FakeExecutor()..nextId = 'task-2';
    final controller2 = LinuxTaskController(executor: second);
    addTearDown(controller2.dispose);
    await controller2.run(command: 'sleep 99', workingDirectory: '.');
    second.emit(
      _done('task-2', status: 'unknown', exitCode: null, message: '结果未知'),
    );
    expect(controller2.current!.status, LinuxTaskStatus.unknown);
    expect(controller2.current!.message, contains('结果未知'));
    expect(second.starts.length, 1);
  });

  test(
    'persisted history masks URL userinfo across chunks before truncation',
    () async {
      final executor = _FakeExecutor();
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      const url = 'https://sample@example.invalid';
      await controller.run(command: 'echo $url', workingDirectory: '.');
      executor.emit(_output('task-1', 'https://sam'));
      executor.emit(_output('task-1', 'ple@example.invalid'));
      executor.emit(_done('task-1', message: url));
      final data = controller.history.single.toJson(maxOutput: 12);
      expect(data['output'], 'https://***@');
      expect(data['command'], 'echo https://***@example.invalid');
      expect(data['message'], 'https://***@example.invalid');
    },
  );

  test('output is bounded and history persists bounded output', () async {
    final executor = _FakeExecutor();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await controller.run(command: 'cat big', workingDirectory: '.');
    executor.emit(_output('task-1', 'x' * 200000));
    expect(
      controller.current!.output.length,
      lessThanOrEqualTo(LinuxTaskController.maxOutputChars + 32),
    );
    expect(controller.current!.output, contains('已截断'));
    executor.emit(_done('task-1'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final stored = await SharedPreferences.getInstance();
    expect(stored.getString(LinuxTaskController.storageKey), isNotNull);
    expect(
      stored.getString(LinuxTaskController.storageKey)!.length,
      lessThan(6000),
    );

    final reloaded = LinuxTaskController(executor: _FakeExecutor());
    addTearDown(reloaded.dispose);
    await reloaded.loadHistory();
    expect(reloaded.history.single.command, 'cat big');
    expect(reloaded.history.single.status, LinuxTaskStatus.succeeded);
    await reloaded.clearHistory();
    expect(reloaded.history, isEmpty);
    expect(stored.getString(LinuxTaskController.storageKey), isNull);
  });

  test(
    'risk assessment flags side effects and treats read-only git as safe',
    () {
      expect(assessCommand('git status --short --branch').readOnly, isTrue);
      expect(assessCommand('git diff').readOnly, isTrue);
      expect(assessCommand('ls -la').readOnly, isTrue);
      for (final command in [
        'rm -rf build',
        'echo x > file.txt',
        'chmod -R 777 .',
        'apk add git',
        'git commit -m x',
        'git push',
        'git reset --hard',
        'curl https://example.com',
        'su -c id',
      ]) {
        expect(assessCommand(command).reasons, isNotEmpty, reason: command);
      }
    },
  );

  test('credential URLs are redacted from output', () {
    expect(
      redactCredentialUrls(
        'origin https://user:token@example.com/repo.git and ssh://host/repo',
      ),
      'origin https://***@example.com/repo.git and ssh://host/repo',
    );
    expect(redactCredentialUrls('x' * 200000), 'x' * 200000);
  });

  test('git command builders validate and quote their arguments', () {
    expect(LinuxGitCommands.status, 'git status --short --branch');
    expect(LinuxGitCommands.diff, 'git diff');
    expect(LinuxGitCommands.log, 'git log --oneline -n 20');
    expect(LinuxGitCommands.branches, 'git branch -vv');
    expect(LinuxGitCommands.remote, 'git remote -v');
    expect(LinuxGitCommands.push, 'git push');
    expect(
      LinuxGitCommands.createBranch('feature/a'),
      "git switch -c 'feature/a'",
    );
    expect(LinuxGitCommands.switchBranch('main'), "git switch 'main'");
    expect(
      LinuxGitCommands.commit("fix: don't break"),
      "git add -A && git commit -m 'fix: don'\\''t break'",
    );
    expect(
      LinuxGitCommands.newProject('demo'),
      "mkdir 'demo' && git -C 'demo' init",
    );
    for (final bad in ['', '-x', 'a..b', 'a b', 'a/b/', 'a.lock']) {
      expect(
        () => validateBranchName(bad),
        throwsA(isA<FormatException>()),
        reason: bad,
      );
    }
    expect(() => validateCommitMessage('  '), throwsA(isA<FormatException>()));
    expect(() => validateProjectName('../x'), throwsA(isA<FormatException>()));
    expect(validateRelativeWorkdir('./a//b'), 'a/b');
    expect(validateRelativeWorkdir(''), '.');
  });
}
