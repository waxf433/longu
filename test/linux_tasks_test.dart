import 'dart:async';
import 'dart:convert';

import 'package:dragonbone/linux/linux_environment.dart';
import 'package:dragonbone/linux/linux_tasks.dart';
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
  final submitted = Completer<void>();
  Completer<String>? startReply;
  Completer<String>? cancelReply;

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
    return answerStart();
  }

  Future<String> answerStart() async {
    if (!submitted.isCompleted) submitted.complete();
    if (failStart) {
      throw PlatformException(code: 'task_busy', message: '已有 Linux 任务在运行');
    }
    if (startReply != null) return startReply!.future;
    return nextId;
  }

  @override
  Future<String> cancel(String taskId) async {
    cancels.add(taskId);
    if (cancelReply != null) return cancelReply!.future;
    return cancelStatus;
  }

  @override
  void dispose() {}

  void emit(LinuxTaskEvent event) => _onEvent?.call(event);
}

class _InteractiveExecutor extends _FakeExecutor
    implements InteractiveLinuxExecutor {
  final interactiveStarts = <(String, String)>[];
  final writes = <(String, String)>[];
  Completer<void>? inputReply;

  @override
  Future<String> startInteractive({
    required String command,
    required String workingDirectory,
  }) {
    interactiveStarts.add((command, workingDirectory));
    return answerStart();
  }

  @override
  Future<void> writeInput(String taskId, String text) async {
    writes.add((taskId, text));
    if (inputReply != null) await inputReply!.future;
  }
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

  test(
    'stale events cannot claim a pending start, even before submission',
    () async {
      final executor = _FakeExecutor()..startReply = Completer<String>();
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      final start = controller.run(command: 'pwd', workingDirectory: '.');
      executor.emit(_done('new'));
      await executor.submitted.future;
      executor.emit(_output('old', 'OLD'));
      executor.emit(_done('old'));
      executor.emit(_output('new', 'here'));
      executor.emit(_done(''));
      expect(controller.current!.id, isEmpty);
      expect(controller.current!.output, isEmpty);
      expect(controller.busy, isTrue);
      expect(controller.history, isEmpty);
      await expectLater(
        controller.run(command: 'ls', workingDirectory: '.'),
        throwsStateError,
      );
      executor.startReply!.complete('new');
      final task = await start;
      expect(task.id, 'new');
      expect(task.output, 'here');
      expect(task.status, LinuxTaskStatus.running);
      executor.emit(_done('old'));
      expect(controller.busy, isTrue);
      executor.emit(_done('new'));
      expect(controller.history.single.id, 'new');
      expect(executor.starts, hasLength(1));
    },
  );

  test(
    'cancel before submission skips launch and preserves cold history',
    () async {
      SharedPreferences.setMockInitialValues({
        LinuxTaskController.storageKey: jsonEncode([
          {'id': 'past', 'status': 'succeeded'},
        ]),
      });
      final executor = _FakeExecutor();
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      final pending = controller.run(command: 'pwd', workingDirectory: '.');
      await controller.cancel();
      final cancelled = await pending;
      expect(cancelled.status, LinuxTaskStatus.cancelled);
      expect(cancelled.id, isEmpty);
      expect(cancelled.rootUsed, isFalse);
      expect(controller.cancelling, isFalse);
      expect(controller.history.last.id, 'past');
      expect(executor.starts, isEmpty);
      expect(executor.cancels, isEmpty);
    },
  );

  test(
    'cancel during start waits for the right ID and sends once only',
    () async {
      final executor = _FakeExecutor()
        ..startReply = Completer<String>()
        ..cancelReply = Completer<String>();
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      final pending = controller.run(command: 'pwd', workingDirectory: '.');
      await executor.submitted.future;
      executor.emit(_output('old', 'stale'));
      await controller.cancel();
      await controller.cancel();
      expect(controller.cancelling, isTrue);
      expect(executor.cancels, isEmpty);
      executor.startReply!.complete('new');
      final started = await pending;
      expect(started.id, 'new');
      expect(started.status, LinuxTaskStatus.running);
      expect(controller.cancelling, isTrue);
      await controller.cancel();
      expect(executor.cancels, ['new']);
      executor.emit(_done('new'));
      expect(controller.cancelling, isFalse);
      // Late cancel acknowledgements belong only to the original invocation.
      executor.startReply = null;
      executor.nextId = 'next';
      await controller.run(command: 'ls', workingDirectory: '.');
      executor.cancelReply!.complete('unknown');
      await Future<void>.delayed(Duration.zero);
      expect(controller.current!.id, 'next');
      expect(controller.busy, isTrue);
      expect(controller.history.single.status, LinuxTaskStatus.succeeded);
      expect(executor.cancels, ['new']);
    },
  );

  test('early terminal cache overflow never evicts completed IDs', () async {
    final executor = _FakeExecutor()..startReply = Completer<String>();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    final pending = controller.run(command: 'pwd', workingDirectory: '.');
    await executor.submitted.future;
    for (final id in ['new', 'old-1', 'old-2', 'old-3']) {
      executor.emit(_done(id));
    }
    executor.emit(_output('old-4', 'stale'));
    for (var i = 0; i < 20; i++) {
      executor.emit(_done('late-$i'));
    }
    executor.startReply!.complete('new');
    final started = await pending;
    expect(started.status, LinuxTaskStatus.succeeded);
    expect(started.output, isEmpty);
    expect(controller.history.single.id, 'new');
    expect(executor.cancels, isEmpty);
  });

  test(
    'dropped early terminal ID settles as unknown instead of running',
    () async {
      final executor = _FakeExecutor()..startReply = Completer<String>();
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      final pending = controller.run(command: 'pwd', workingDirectory: '.');
      await executor.submitted.future;
      for (final id in ['old-1', 'old-2', 'old-3', 'old-4']) {
        executor.emit(_done(id));
      }
      executor.emit(_done('new'));
      executor.startReply!.complete('new');
      final started = await pending;
      expect(started.status, LinuxTaskStatus.unknown);
      expect(started.message, contains('结果未知'));
      expect(controller.busy, isFalse);
      expect(executor.cancels, isEmpty);
    },
  );

  test('a single eviction does not hide an unrelated intact stream', () async {
    final executor = _FakeExecutor()..startReply = Completer<String>();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    final pending = controller.run(command: 'pwd', workingDirectory: '.');
    await executor.submitted.future;
    for (var i = 0; i < 4; i++) {
      executor.emit(_output('old-$i', 'stale'));
    }
    executor.emit(_output('current', 'intact'));
    executor.emit(_done('current'));
    executor.startReply!.complete('current');
    final task = await pending;
    expect(task.output, 'intact');
    expect(task.message, isEmpty);
    expect(task.status, LinuxTaskStatus.succeeded);
  });

  test('early event flood never revives an evicted completion', () async {
    final executor = _InteractiveExecutor()..startReply = Completer<String>();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    final pending = controller.run(
      command: 'bash',
      workingDirectory: '.',
      interactive: true,
    );
    await executor.submitted.future;
    for (var i = 0; i < 20; i++) {
      executor.emit(_done('task-$i'));
    }
    executor.startReply!.complete('task-4');
    final task = await pending;
    expect(task.status, LinuxTaskStatus.unknown);
    expect(controller.busy, isFalse);
    expect(controller.canWriteInput, isFalse);
    expect(controller.history.single.id, 'task-4');
    expect(executor.cancels, isEmpty);
  });

  for (final beforeReply in [true, false]) {
    test(
      'early event flood cannot expose a URL suffix (before reply=$beforeReply)',
      () async {
        final executor = _FakeExecutor()..startReply = Completer<String>();
        final controller = LinuxTaskController(executor: executor);
        addTearDown(controller.dispose);
        final pending = controller.run(command: 'pwd', workingDirectory: '.');
        await executor.submitted.future;
        // Exercise both an exact loss record and a saturated loss index.
        final count = beforeReply ? 20 : 5;
        final target = beforeReply ? 'task-6' : 'task-0';
        for (var i = 0; i < count; i++) {
          executor.emit(_output('task-$i', 'https://example:'));
          executor.emit(
            _output('task-$i', 'https://example:', stream: 'stderr'),
          );
        }
        void finish() {
          const suffix = 'private-suffix@host.invalid/path';
          executor.emit(_output(target, suffix));
          executor.emit(_output(target, suffix, stream: 'stderr'));
          executor.emit(_done(target));
        }

        if (beforeReply) finish();
        executor.startReply!.complete(target);
        await pending;
        if (!beforeReply) {
          expect(controller.busy, isTrue);
          finish();
        }
        final task = controller.current!;
        expect(task.status, LinuxTaskStatus.succeeded);
        expect(task.output, isNot(contains('private-suffix')));
        expect(task.errorOutput, isNot(contains('private-suffix')));
        expect(task.message, contains('输出'));
        expect(
          controller.history.single.toJson().toString(),
          isNot(contains('private-suffix')),
        );
        expect(executor.starts, hasLength(1));
      },
    );
  }

  test('early done beats cancel and run returns its own task across a reentrant start', () async {
    final executor = _FakeExecutor()..startReply = Completer<String>();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    Future<LinuxTask>? second;
    controller.addListener(() {
      if (controller.current?.status == LinuxTaskStatus.succeeded) {
        executor.startReply = null;
        executor.nextId = 'next';
        second = controller.run(command: 'second', workingDirectory: '.');
      }
    });
    final pending = controller.run(command: 'first', workingDirectory: '.');
    await executor.submitted.future;
    await controller.cancel();
    executor.emit(_output('first', 'part1'));
    executor.emit(_output('old', 'irrelevant'));
    executor.emit(_output('first', 'stderr', stream: 'stderr'));
    executor.emit(_output('first', 'part2'));
    executor.emit(_done('first'));
    executor.emit(_output('first', 'late'));
    executor.emit(_done('first', status: 'failed'));
    for (var i = 0; i < 20; i++) {
      executor.emit(_output('stale-$i', 'ignored'));
    }
    executor.startReply!.complete('first');
    final first = await pending;
    expect(first.id, 'first');
    expect(first.status, LinuxTaskStatus.succeeded);
    expect(first.output, 'part1part2');
    expect(first.errorOutput, 'stderr');
    expect(first.mounts, ['/proc']);
    expect((await second!).id, 'next');
    expect(controller.current!.output, isEmpty);
    expect(controller.cancelling, isFalse);
    expect(executor.cancels, isEmpty);
    expect(executor.starts, hasLength(2));
  });

  test(
    'invalid ID or lost reply is unknown, not a guessed task or retry',
    () async {
      for (final malformed in [false, true]) {
        final executor = _FakeExecutor()..startReply = Completer<String>();
        final controller = LinuxTaskController(executor: executor);
        addTearDown(controller.dispose);
        final pending = controller.run(command: 'pwd', workingDirectory: '.');
        await executor.submitted.future;
        executor.emit(_done('guessed'));
        await controller.cancel();
        final failed = expectLater(pending, throwsA(isA<Exception>()));
        if (malformed) {
          executor.startReply!.complete(' ');
        } else {
          executor.startReply!.completeError(TimeoutException('lost reply'));
        }
        await failed;
        expect(
          controller.history.firstWhere((task) => task.command == 'pwd').status,
          LinuxTaskStatus.unknown,
        );
        expect(controller.current!.id, isEmpty);
        expect(controller.cancelling, isFalse);
        expect(executor.starts, hasLength(1));
        expect(executor.cancels, isEmpty);
      }
    },
  );

  group('runToCompletion', () {
    test(
      'a rejected start remains an error and cannot authorize a result',
      () async {
        final executor = _FakeExecutor()..failStart = true;
        final controller = LinuxTaskController(executor: executor);
        addTearDown(controller.dispose);
        final stop = Completer<void>();
        await expectLater(
          controller.runToCompletion(
            command: 'pwd',
            workingDirectory: '.',
            cancelWhen: stop.future,
          ),
          throwsA(isA<PlatformException>()),
        );
        expect(controller.current!.status, LinuxTaskStatus.failed);
        expect(controller.isCurrentResult(controller.current!), isFalse);
        executor.failStart = false;
        await controller.run(command: 'pwd', workingDirectory: '.');
        stop.complete();
        await Future<void>.delayed(Duration.zero);
        expect(controller.busy, isTrue);
        expect(executor.cancels, isEmpty);
      },
    );

    test(
      'cancellation releases the caller before a late start error',
      () async {
        final executor = _FakeExecutor()..startReply = Completer<String>();
        final controller = LinuxTaskController(executor: executor);
        addTearDown(controller.dispose);
        final stop = Completer<void>();
        final result = controller.runToCompletion(
          command: 'pwd',
          workingDirectory: '.',
          cancelWhen: stop.future,
        );
        await executor.submitted.future;
        stop.complete();
        expect(await result, isNull);
        expect(controller.busy, isTrue);
        expect(controller.cancelling, isTrue);
        executor.startReply!.completeError(TimeoutException('lost reply'));
        await Future<void>.delayed(Duration.zero);
        expect(controller.current!.status, LinuxTaskStatus.unknown);
        expect(controller.isCurrentResult(controller.current!), isFalse);
        expect(executor.starts, hasLength(1));
        expect(executor.cancels, isEmpty);
      },
    );

    for (final acknowledged in [false, true]) {
      test(
        'dispose releases the caller (acknowledged=$acknowledged)',
        () async {
          final executor = _FakeExecutor()..startReply = Completer<String>();
          final controller = LinuxTaskController(executor: executor);
          final stop = Completer<void>();
          final result = controller.runToCompletion(
            command: 'pwd',
            workingDirectory: '.',
            cancelWhen: stop.future,
          );
          await executor.submitted.future;
          if (acknowledged) {
            executor.startReply!.complete('first');
            await Future<void>.delayed(Duration.zero);
            expect(controller.current!.id, 'first');
          }
          controller.dispose();
          expect(await result, isNull);
          if (!acknowledged) executor.startReply!.complete('first');
          executor.emit(_done('first'));
          stop.complete();
          await Future<void>.delayed(Duration.zero);
          expect(controller.history, isEmpty);
          expect(executor.cancels, isEmpty);
        },
      );
    }
  });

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

  test('bad completion and interrupted persisted status cannot become running tasks', () async {
    SharedPreferences.setMockInitialValues({
      LinuxTaskController.storageKey: jsonEncode([
        {'id': 'old', 'status': 'running'},
        {'id': 'invalid', 'status': 'unexpected'},
      ]),
    });
    final executor = _FakeExecutor();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await controller.loadHistory();
    expect(controller.busy, isFalse);
    expect(
      controller.history.map((task) => task.status),
      everyElement(LinuxTaskStatus.unknown),
    );
    expect(executor.starts, isEmpty);
    await controller.run(command: 'pwd', workingDirectory: '.');
    executor.emit(_done('task-1', status: 'running'));
    expect(controller.current!.status, LinuxTaskStatus.unknown);
    expect(executor.starts, hasLength(1));
  });

  test(
    'interactive opt-in never falls back to a noninteractive launch',
    () async {
      final executor = _FakeExecutor();
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      await expectLater(
        controller.run(
          command: 'bash',
          workingDirectory: '.',
          interactive: true,
        ),
        throwsStateError,
      );
      expect(executor.starts, isEmpty);
      expect(controller.canWriteInput, isFalse);
      await expectLater(controller.writeInput('test'), throwsStateError);
    },
  );

  test('only an acknowledged running manual PTY accepts input; no transcript persists', () async {
    final executor = _InteractiveExecutor()..startReply = Completer<String>();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    final pending = controller.run(
      command: 'bash',
      workingDirectory: './proj',
      interactive: true,
    );
    await executor.submitted.future;
    expect(controller.current!.interactive, isTrue);
    expect(controller.canWriteInput, isFalse);
    await expectLater(controller.writeInput('too early'), throwsStateError);
    executor.startReply!.complete('pty');
    final started = await pending;
    expect(started.interactive, isTrue);
    expect(executor.interactiveStarts, [('bash', 'proj')]);
    expect(executor.starts, isEmpty);
    expect(controller.canWriteInput, isTrue);
    for (final input in ['', 'a\u0000b', 'x' * 4097]) {
      await expectLater(controller.writeInput(input), throwsFormatException);
    }
    await controller.writeInput('manual text\n');
    expect(controller.current!.output, isEmpty);
    executor.emit(_output('pty', 'manual text\nprivate echo'));
    executor.emit(_output('pty', 'private error', stream: 'stderr'));
    await controller.cancel();
    expect(controller.canWriteInput, isFalse);
    await expectLater(
      controller.writeInput('while stopping'),
      throwsStateError,
    );
    executor.emit(_done('pty', status: 'cancelled', message: 'private notice'));
    expect(controller.current!.interactive, isTrue);
    expect(controller.current!.output, contains('private echo'));
    expect(controller.current!.errorOutput, 'private error');
    expect(controller.current!.command, 'bash');
    expect(controller.history.single.command, isNot('bash'));
    expect(controller.history.single.output, isEmpty);
    expect(controller.history.single.errorOutput, isEmpty);
    expect(controller.current!.toJson()['output'], isEmpty);
    expect(controller.canWriteInput, isFalse);
    await expectLater(controller.writeInput('late'), throwsStateError);
    expect(executor.writes, [('pty', 'manual text\n')]);
    await Future<void>.delayed(Duration.zero);
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(LinuxTaskController.storageKey)!;
    expect(raw, isNot(contains('bash')));
    expect(raw, isNot(contains('manual text')));
    expect(raw, isNot(contains('private')));
    final loaded = LinuxTask.fromJson((jsonDecode(raw) as List).single as Map);
    expect(loaded.interactive, isTrue);
    expect(loaded.output, isEmpty);
  });

  test('a failed write stays bound to its original PTY and cannot affect model commands', () async {
    final executor = _InteractiveExecutor()..inputReply = Completer<void>();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await controller.run(
      command: 'bash',
      workingDirectory: '.',
      interactive: true,
    );
    final writing = expectLater(
      controller.writeInput('\u0003'),
      throwsStateError,
    );
    executor.emit(_done('task-1'));
    executor.nextId = 'model';
    final task = await controller.run(command: 'pwd', workingDirectory: '.');
    expect(task.interactive, isFalse);
    expect(controller.canWriteInput, isFalse);
    await expectLater(controller.writeInput('input'), throwsStateError);
    executor.inputReply!.completeError(StateError('write lost'));
    await writing;
    expect(executor.writes, [('task-1', '\u0003')]);
    expect(controller.current, same(task));
    expect(controller.busy, isTrue);
  });

  test('both live streams mask URL credentials at every split and only expose complete hosts', () async {
    final executor = _FakeExecutor();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    await controller.run(command: 'pwd', workingDirectory: '.');
    for (final part in [
      'https:',
      '/',
      '/sample',
      ':pass',
      '@example.invalid',
      '/path',
    ]) {
      executor.emit(_output('task-1', part));
      executor.emit(_output('task-1', part, stream: 'stderr'));
      for (final value in [
        controller.current!.output,
        controller.current!.errorOutput,
      ]) {
        expect(value, isNot(contains('sample')));
        expect(value, isNot(contains('pass')));
      }
    }
    executor.emit(_output('task-1', ' https://example.invalid'));
    executor.emit(_done('task-1'));
    expect(
      controller.current!.output,
      'https://***@example.invalid/path https://example.invalid',
    );
    expect(controller.current!.errorOutput, 'https://***@example.invalid/path');
  });

  test('early stream limits are independent and do not lose done or leak split userinfo', () async {
    final executor = _FakeExecutor()..startReply = Completer<String>();
    final controller = LinuxTaskController(executor: executor);
    addTearDown(controller.dispose);
    final pending = controller.run(command: 'big', workingDirectory: '.');
    await executor.submitted.future;
    const limit = LinuxTaskController.maxOutputChars;
    executor.emit(_output('old', 'x' * (limit + 1)));
    executor.emit(_output('new', 'prefix'));
    executor.emit(_output('new', 'y' * (limit - 6)));
    executor.emit(_output('new', 'overflow'));
    executor.emit(_output('new', 'z' * (limit - 16), stream: 'stderr'));
    executor.emit(_output('new', 'https://sample', stream: 'stderr'));
    executor.emit(_output('new', ':pass@example.invalid', stream: 'stderr'));
    for (var i = 0; i < 100; i++) {
      executor.emit(_output('new', 'ignored'));
    }
    executor.emit(_done('new'));
    executor.startReply!.complete('new');
    final task = await pending;
    expect(task.status, LinuxTaskStatus.succeeded);
    expect(task.output, 'prefix${'y' * (limit - 6)}\n[输出过长，已截断]\n');
    expect(task.errorOutput, endsWith('https://***\n[输出过长，已截断]\n'));
    expect(task.errorOutput, isNot(contains('sample')));
  });

  test(
    'native truncation notice masks pending credentials and only appears once',
    () async {
      final executor = _FakeExecutor();
      final controller = LinuxTaskController(executor: executor);
      addTearDown(controller.dispose);
      await controller.run(command: 'big', workingDirectory: '.');
      executor.emit(_output('task-1', 'https://sample'));
      const marker = '\n[输出过长，已截断]\n';
      executor.emit(_output('task-1', marker));
      executor.emit(_output('task-1', marker));
      executor.emit(_done('task-1'));
      expect(controller.current!.output, 'https://***$marker');
    },
  );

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
      expect(
        controller.history.single.command,
        'echo https://***@example.invalid',
      );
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
