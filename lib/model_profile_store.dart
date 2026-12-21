import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A model connection that can be selected independently from other channels.
///
/// API keys are deliberately not part of this value. Store those in secure
/// storage using [id] as the key namespace.
class ModelProfile {
  const ModelProfile({
    required this.id,
    required this.label,
    required this.protocol,
    required this.endpoint,
    required this.model,
    this.models = const [],
    this.modelGroups = const {},
  });

  final String id;
  final String label;
  final String protocol;
  final String endpoint;
  final String model;
  final List<String> models;
  final Map<String, String> modelGroups;

  /// All configured model IDs, including the current model for older profiles.
  List<String> get availableModels => <String>{
    for (final value in [...models, model])
      if (value.trim().isNotEmpty) value.trim(),
  }.toList();

  factory ModelProfile.fromJson(Object? value) {
    if (value is! Map) {
      throw const FormatException('A model profile must be a JSON object');
    }

    final id = value['id'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('A model profile must have a non-empty id');
    }
    final models = value['models'];
    final groups = value['modelGroups'];

    return ModelProfile(
      id: id,
      label: _stringValue(value['label']),
      protocol: _stringValue(value['protocol'], fallback: 'openai'),
      endpoint: _stringValue(value['endpoint']),
      model: _stringValue(value['model']),
      models: models is Iterable<Object?>
          ? models.whereType<String>().toList()
          : const [],
      modelGroups: {
        if (groups is Map)
          for (final entry in groups.entries)
            if (entry.key is String &&
                entry.value is String &&
                (entry.value as String).trim().isNotEmpty)
              entry.key as String: (entry.value as String).trim(),
      },
    );
  }

  Map<String, Object> toJson() => {
    'id': id,
    'label': label,
    'protocol': protocol,
    'endpoint': endpoint,
    'model': model,
    'models': availableModels,
    if (modelGroups.isNotEmpty)
      'modelGroups': {
        for (final id in availableModels)
          if (modelGroups.containsKey(id)) id: modelGroups[id]!,
      },
  };

  ModelProfile copyWith({
    String? id,
    String? label,
    String? protocol,
    String? endpoint,
    String? model,
    List<String>? models,
    Map<String, String>? modelGroups,
  }) => ModelProfile(
    id: id ?? this.id,
    label: label ?? this.label,
    protocol: protocol ?? this.protocol,
    endpoint: endpoint ?? this.endpoint,
    model: model ?? this.model,
    models: models ?? availableModels,
    modelGroups: modelGroups ?? this.modelGroups,
  );

  @override
  bool operator ==(Object other) =>
      other is ModelProfile &&
      other.id == id &&
      other.label == label &&
      other.protocol == protocol &&
      other.endpoint == endpoint &&
      other.model == model &&
      other.modelGroups.length == modelGroups.length &&
      modelGroups.entries.every((e) => other.modelGroups[e.key] == e.value) &&
      _sameModels(other.availableModels, availableModels);

  @override
  int get hashCode => Object.hash(
    id,
    label,
    protocol,
    endpoint,
    model,
    Object.hashAll(availableModels),
    Object.hashAllUnordered(
      modelGroups.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );

  @override
  String toString() =>
      'ModelProfile(id: $id, label: $label, protocol: $protocol, '
      'endpoint: $endpoint, model: $model)';

  static String _stringValue(Object? value, {String fallback = ''}) =>
      value is String ? value : fallback;

  static bool _sameModels(List<String> first, List<String> second) {
    if (first.length != second.length) return false;
    for (var index = 0; index < first.length; index++) {
      if (first[index] != second[index]) return false;
    }
    return true;
  }
}

/// Persists model profiles in SharedPreferences.
///
/// The store uses the same keys as the existing flat model settings:
/// `model.profiles` and `model.activeProfile`. On the first read, a legacy
/// configuration in `model.endpoint`, `model.name`, `model.protocol`, and
/// `model.provider` is written as the `default` profile. API keys are never
/// read or written by this class.
class ModelProfileStore {
  ModelProfileStore([SharedPreferences? preferences])
    : _preferences = preferences;

  static const profilesKey = 'model.profiles';
  static const activeProfileKey = 'model.activeProfile';
  static const legacyEndpointKey = 'model.endpoint';
  static const legacyNameKey = 'model.name';
  static const legacyProtocolKey = 'model.protocol';
  static const legacyProviderKey = 'model.provider';

  SharedPreferences? _preferences;
  Future<SharedPreferences>? _preferencesLoading;

  Future<SharedPreferences> _getPreferences() {
    final preferences = _preferences;
    if (preferences != null) {
      return Future<SharedPreferences>.value(preferences);
    }
    return _preferencesLoading ??= SharedPreferences.getInstance().then((
      value,
    ) {
      _preferences = value;
      return value;
    });
  }

  /// Opens a store backed by the process-wide SharedPreferences instance.
  static Future<ModelProfileStore> open() async =>
      ModelProfileStore(await SharedPreferences.getInstance());

  /// Loads all profiles, migrating the old flat settings on the first read.
  Future<List<ModelProfile>> loadProfiles() async {
    final preferences = await _getPreferences();
    final raw = preferences.getString(profilesKey);
    if (raw != null) return _decodeProfiles(raw);

    final legacy = _legacyProfile(preferences);
    if (legacy == null) return const [];

    final profiles = <ModelProfile>[legacy];
    await _writeProfiles(preferences, profiles);
    if (preferences.getString(activeProfileKey) == null) {
      await preferences.setString(activeProfileKey, legacy.id);
    }
    return profiles;
  }

  /// Alias for [loadProfiles], useful at call sites that treat the store as a
  /// collection.
  Future<List<ModelProfile>> listProfiles() => loadProfiles();

  /// Returns the active profile id, or the first stored profile when no valid
  /// active id has been selected yet.
  Future<String?> loadActiveId() async {
    final preferences = await _getPreferences();
    final profiles = await loadProfiles();
    final saved = preferences.getString(activeProfileKey);
    if (saved != null && profiles.any((profile) => profile.id == saved)) {
      return saved;
    }
    if (profiles.isEmpty) {
      if (saved != null) await preferences.remove(activeProfileKey);
      return null;
    }
    final fallback = profiles.first.id;
    await preferences.setString(activeProfileKey, fallback);
    return fallback;
  }

  Future<String?> get activeId => loadActiveId();

  /// Returns the selected profile, if one is available.
  Future<ModelProfile?> loadActiveProfile() async {
    final activeId = await loadActiveId();
    if (activeId == null) return null;
    final profiles = await loadProfiles();
    for (final profile in profiles) {
      if (profile.id == activeId) return profile;
    }
    return null;
  }

  Future<ModelProfile?> get activeProfile => loadActiveProfile();

  /// Adds a profile or replaces the profile with the same id.
  ///
  /// When the store has no active profile, the first saved profile becomes
  /// active. Updating an existing profile does not change the active profile.
  Future<void> saveProfile(ModelProfile profile) async {
    final preferences = await _getPreferences();
    final profiles = List<ModelProfile>.of(await loadProfiles());
    final models = profile.availableModels;
    profile = profile.copyWith(
      models: models,
      model: profile.model.trim().isEmpty && models.isNotEmpty
          ? models.first
          : profile.model,
    );
    final index = profiles.indexWhere((item) => item.id == profile.id);
    if (index == -1) {
      profiles.add(profile);
    } else {
      profiles[index] = profile;
    }
    await _writeProfiles(preferences, profiles);

    final active = preferences.getString(activeProfileKey);
    if (active == null || !profiles.any((item) => item.id == active)) {
      await preferences.setString(activeProfileKey, profile.id);
    }
  }

  Future<void> save(ModelProfile profile) => saveProfile(profile);

  /// Explicit update spelling for callers that distinguish create and edit.
  Future<void> updateProfile(ModelProfile profile) => saveProfile(profile);

  Future<void> update(ModelProfile profile) => saveProfile(profile);

  /// Selects a stored profile. Returns false when [id] is not present.
  Future<bool> selectProfile(String id) async {
    final preferences = await _getPreferences();
    final profiles = await loadProfiles();
    if (!profiles.any((profile) => profile.id == id)) return false;
    await preferences.setString(activeProfileKey, id);
    return true;
  }

  Future<bool> select(String id) => selectProfile(id);

  /// Switch both the model and its credential namespace without copying a key.
  Future<ModelProfile> activateModel(String profileId, String model) async {
    final profiles = await loadProfiles();
    final profile = profiles.where((p) => p.id == profileId).firstOrNull;
    if (profile == null || !profile.availableModels.contains(model)) {
      throw StateError('Model no longer available');
    }
    final selected = profile.copyWith(model: model);
    if (profile.model != model) await saveProfile(selected);
    if (!await selectProfile(profileId)) throw StateError('Profile missing');
    final prefs = await _getPreferences();
    await prefs.setString(legacyProviderKey, selected.label);
    await prefs.setString(legacyProtocolKey, selected.protocol);
    await prefs.setString(legacyEndpointKey, selected.endpoint);
    await prefs.setString(legacyNameKey, selected.model);
    return selected;
  }

  /// Removes a profile and moves active selection to the first remaining one.
  /// Returns false when [id] is not present. API key storage is untouched.
  Future<bool> deleteProfile(String id) async {
    final preferences = await _getPreferences();
    final profiles = List<ModelProfile>.of(await loadProfiles());
    final removed = profiles.where((profile) => profile.id == id).isNotEmpty;
    if (!removed) return false;

    profiles.removeWhere((profile) => profile.id == id);
    await _writeProfiles(preferences, profiles);
    if (profiles.isEmpty) {
      await preferences.remove(activeProfileKey);
    } else if (preferences.getString(activeProfileKey) == id ||
        !profiles.any(
          (profile) => profile.id == preferences.getString(activeProfileKey),
        )) {
      await preferences.setString(activeProfileKey, profiles.first.id);
    }
    return true;
  }

  Future<bool> delete(String id) => deleteProfile(id);

  Future<void> _writeProfiles(
    SharedPreferences preferences,
    List<ModelProfile> profiles,
  ) async {
    await preferences.setString(
      profilesKey,
      jsonEncode(profiles.map((profile) => profile.toJson()).toList()),
    );
  }

  List<ModelProfile> _decodeProfiles(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];

      final profiles = <ModelProfile>[];
      for (final value in decoded) {
        try {
          final profile = ModelProfile.fromJson(value);
          final existing = profiles.indexWhere((item) => item.id == profile.id);
          if (existing == -1) {
            profiles.add(profile);
          } else {
            profiles[existing] = profile;
          }
        } on FormatException {
          // Ignore malformed entries while preserving all valid channels.
        }
      }
      return profiles;
    } on FormatException {
      return const [];
    }
  }

  ModelProfile? _legacyProfile(SharedPreferences preferences) {
    final endpoint = preferences.getString(legacyEndpointKey) ?? '';
    final model = preferences.getString(legacyNameKey) ?? '';
    final protocol = preferences.getString(legacyProtocolKey) ?? 'openai';
    final provider = preferences.getString(legacyProviderKey) ?? '';
    if (endpoint.isEmpty && model.isEmpty && provider.isEmpty) return null;

    return ModelProfile(
      id: 'default',
      label: '默认渠道',
      protocol: protocol.isEmpty ? 'openai' : protocol,
      endpoint: endpoint,
      model: model,
    );
  }
}
