import 'package:flutter/foundation.dart';

/// Process-local evidence, never persisted as a permission preference. A fresh
/// process starts unknown; reads never execute su or request authorization.
class AccessState extends ChangeNotifier {
  static final Map<Object, AccessState> _states = {};

  static AccessState forKey(Object key) =>
      _states.putIfAbsent(key, AccessState.new);

  final Map<String, Object> _values = {};
  final Map<String, Future<Object?>> _reads = {};
  final Map<String, int> _versions = {};

  T? value<T>(String name) => _values[name] as T?;

  void record(String name, Object? value) {
    _versions[name] = (_versions[name] ?? 0) + 1;
    if (value == null) {
      _values.remove(name);
    } else {
      _values[name] = value;
    }
    notifyListeners();
  }

  Future<T> read<T extends Object>(
    String name,
    Future<T> Function() load, {
    bool refresh = false,
  }) async {
    final pending = _reads[name];
    if (pending != null) return (await pending) as T;
    final previous = value<T>(name);
    if (!refresh && previous != null) return previous;
    final version = _versions[name];
    final future = () async {
      final result = await load();
      // A live permission event takes precedence over an older status read.
      if (_versions[name] == version) record(name, result);
      final current = value<T>(name);
      if (current == null) {
        throw StateError('Access state invalidated during read');
      }
      return current;
    }();
    _reads[name] = future;
    try {
      return await future;
    } finally {
      _reads.remove(name);
    }
  }

  @visibleForTesting
  static void resetForTesting() => _states.clear();
}
