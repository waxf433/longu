import 'package:shared_preferences/shared_preferences.dart';

import '../linux/linux_tasks.dart';

/// Canonical workspace-relative directories accepted for a project check.
String validateProjectCheckDirectory(String raw) {
  if (raw.trim().isEmpty || RegExp(r'[\x00-\x1f\x7f]').hasMatch(raw)) {
    throw const FormatException('请输入项目目录名（不含控制字符）');
  }
  final path = validateRelativeWorkdir(raw);
  if (path == '.') throw const FormatException('请选择工作区下的一个项目目录');
  return path;
}

/// Keep only literal relative directories. Never persist a URI-like path or
/// one with display-direction control characters as a shortcut.
String? projectBookmarkPath(String path) {
  if (path.contains(
    RegExp(r'[:\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]'),
  )) {
    return null;
  }
  try {
    return validateProjectCheckDirectory(path);
  } on FormatException {
    return null;
  }
}

class ProjectCheckBookmarks {
  ProjectCheckBookmarks._();

  static final instance = ProjectCheckBookmarks._();
  static const storageKey = 'projectChecks.bookmarks.v1';
  static const limit = 8;

  Future<void>? _writes;

  Future<List<String>> load() async {
    final writes = _writes;
    if (writes != null) await writes;
    return _read(await SharedPreferences.getInstance());
  }

  Future<List<String>> remember(String project) {
    if (projectBookmarkPath(project) != project) {
      throw const FormatException('无法保存此项目路径');
    }
    return _edit((paths) {
      if (paths.contains(project)) return paths;
      if (paths.length == limit) {
        throw const FormatException('项目已记满，请先移除一个');
      }
      return [project, ...paths];
    });
  }

  Future<List<String>> forget(String project) =>
      _edit((paths) => paths.where((path) => path != project).toList());

  static List<String> _read(SharedPreferences preferences) {
    final saved = preferences.get(storageKey);
    if (saved is! List) return const [];
    return List<String>.unmodifiable(
      saved
          .whereType<String>()
          .where((path) => projectBookmarkPath(path) == path)
          .toSet()
          .take(limit),
    );
  }

  Future<List<String>> _edit(List<String> Function(List<String>) update) {
    final preceding = _writes;
    final write = Future<List<String>>.microtask(() async {
      if (preceding != null) await preceding;
      final preferences = await SharedPreferences.getInstance();
      final paths = List<String>.unmodifiable(update(_read(preferences)));
      try {
        final saved = paths.isEmpty
            ? await preferences.remove(storageKey)
            : await preferences.setStringList(storageKey, paths);
        if (!saved) throw StateError('Project bookmarks could not be saved');
      } catch (_) {
        // The legacy API changes its cache before the platform acknowledges.
        await preferences.reload();
        rethrow;
      }
      return paths;
    });
    late final Future<void> barrier;
    void clearIfLast() {
      if (identical(_writes, barrier)) _writes = null;
    }

    barrier = write.then<void>(
      (_) => clearIfLast(),
      onError: (Object _, StackTrace _) => clearIfLast(),
    );
    _writes = barrier;
    return write;
  }
}
