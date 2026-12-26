import 'package:dragonbone/tasks/project_check_bookmarks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bookmarks = ProjectCheckBookmarks.instance;
  const key = ProjectCheckBookmarks.storageKey;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'reads only distinct canonical relative directories from storage',
    () async {
      SharedPreferences.setMockInitialValues({
        key: [
          'demo',
          'demo',
          './other',
          '..',
          'demo/../sibling',
          '/tmp',
          '',
          'https://user:example@example.org/repo',
          'demo\u202erepo',
          'example/我的 项目',
          'foo\nbar',
        ],
      });
      expect(await bookmarks.load(), ['demo', 'example/我的 项目']);
    },
  );

  test('validates directory inputs again before storing', () async {
    for (final path in [
      '.',
      'dir//child',
      '/tmp',
      'https://example.org',
      'a\n',
    ]) {
      expect(() => bookmarks.remember(path), throwsFormatException);
    }
    expect(await bookmarks.load(), isEmpty);
  });

  test(
    'serializes changes, deduplicates, and clears the key on last removal',
    () async {
      await Future.wait([
        bookmarks.remember('alpha'),
        bookmarks.remember('beta'),
        bookmarks.remember('alpha'),
      ]);
      expect(await bookmarks.load(), ['beta', 'alpha']);
      await Future.wait([bookmarks.forget('beta'), bookmarks.forget('alpha')]);
      expect(await bookmarks.load(), isEmpty);
      expect((await SharedPreferences.getInstance()).containsKey(key), isFalse);
    },
  );

  test('does not silently evict a saved entry at the cap', () async {
    final paths = List.generate(ProjectCheckBookmarks.limit, (i) => 'repo-$i');
    for (final path in paths) {
      await bookmarks.remember(path);
    }
    await expectLater(bookmarks.remember('one-more'), throwsFormatException);
    expect(await bookmarks.load(), paths.reversed);
    await bookmarks.forget(paths.first);
    expect((await bookmarks.remember('one-more')).first, 'one-more');
  });
}
