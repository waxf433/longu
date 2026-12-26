import 'package:dragonbone/pet/pet_task_feedback.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/pet');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'task feedback sends only changes, not each update within a state',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      final feedback = PetTaskFeedback(channel: channel);
      feedback.update(null);
      for (final status in [
        'running',
        'running',
        'unknown',
        'unknown',
        'running',
        'succeeded',
      ]) {
        feedback.update(status);
      }
      await Future<void>.delayed(Duration.zero);
      expect(
        calls.map((call) => call.method),
        List.filled(4, 'showPetTaskStatus'),
      );
      expect(calls.map((call) => call.arguments), [
        'running',
        'unknown',
        'running',
        'succeeded',
      ]);
    },
  );

  test('no Android bridge or failed feedback never replays status', () async {
    final feedback = PetTaskFeedback(channel: channel);
    feedback.update('running');
    await Future<void>.delayed(Duration.zero);
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      calls++;
      throw PlatformException(code: 'dismissed');
    });
    feedback.update('failed');
    feedback.update('failed');
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
  });
}
