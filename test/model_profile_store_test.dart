import 'dart:convert';

import 'package:dragonbone/models/model_profile_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences preferences;
  late ModelProfileStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    store = ModelProfileStore(preferences);
  });

  test('creates and updates multiple model channels', () async {
    const first = ModelProfile(
      id: 'work',
      label: '工作渠道',
      protocol: 'openai',
      endpoint: 'https://work.example/v1',
      model: 'work-model',
    );
    const second = ModelProfile(
      id: 'local',
      label: '本地渠道',
      protocol: 'ollama',
      endpoint: 'http://127.0.0.1:11434',
      model: 'qwen3',
    );

    await store.saveProfile(first);
    await store.saveProfile(second);
    expect(await store.listProfiles(), [first, second]);
    expect(await store.loadActiveId(), 'work');

    final updated = first.copyWith(label: '工作 OpenAI', model: 'updated-model');
    await store.updateProfile(updated);
    expect(await store.loadProfiles(), [updated, second]);
  });

  test('switches active channel and deletes it safely', () async {
    const first = ModelProfile(
      id: 'one',
      label: '一号',
      protocol: 'openai',
      endpoint: 'https://one.example/v1',
      model: 'one-model',
    );
    const second = ModelProfile(
      id: 'two',
      label: '二号',
      protocol: 'anthropic',
      endpoint: 'https://two.example',
      model: 'two-model',
    );
    await store.save(first);
    await store.save(second);

    expect(await store.selectProfile('two'), isTrue);
    expect(await store.loadActiveId(), 'two');
    expect(await store.deleteProfile('two'), isTrue);
    expect(await store.loadActiveId(), 'one');
    expect(await store.loadProfiles(), [first]);
    expect(await store.deleteProfile('missing'), isFalse);
  });

  test('migrates legacy flat settings on the first read', () async {
    SharedPreferences.setMockInitialValues({
      'model.provider': '旧服务商',
      'model.protocol': 'anthropic',
      'model.endpoint': 'https://api.example',
      'model.name': 'claude-3',
    });
    preferences = await SharedPreferences.getInstance();
    store = ModelProfileStore(preferences);

    final migrated = await store.loadProfiles();
    expect(migrated, const [
      ModelProfile(
        id: 'default',
        label: '默认渠道',
        protocol: 'anthropic',
        endpoint: 'https://api.example',
        model: 'claude-3',
      ),
    ]);
    expect(await store.loadActiveId(), 'default');
    expect(preferences.getString(ModelProfileStore.profilesKey), isNotNull);
    expect(
      preferences.getString(ModelProfileStore.activeProfileKey),
      'default',
    );
    expect(preferences.getString('model.endpoint'), 'https://api.example');
    expect(preferences.getString('model.name'), 'claude-3');
    expect(migrated.single.availableModels, ['claude-3']);
    final persisted = jsonDecode(
      preferences.getString(ModelProfileStore.profilesKey)!,
    ) as List;
    expect(persisted.single['models'], ['claude-3']);
  });

  test('round-trips multiple model IDs within one channel', () async {
    const profile = ModelProfile(
      id: 'shared',
      label: '共享渠道',
      protocol: 'openai',
      endpoint: 'https://models.example/v1',
      model: 'chat-model',
      models: ['chat-model', 'reasoning-model', 'vision-model'],
    );

    await store.saveProfile(profile);

    final loaded = (await ModelProfileStore(preferences).loadProfiles()).single;
    expect(loaded, profile);
    expect(loaded.model, 'chat-model');
    expect(loaded.availableModels, profile.availableModels);
    expect(ModelProfile.fromJson(profile.toJson()), profile);
  });

  test('reads older single-model profile JSON without a models field', () {
    final profile = ModelProfile.fromJson({
      'id': 'old',
      'model': 'legacy-model',
    });

    expect(profile.models, isEmpty);
    expect(profile.availableModels, ['legacy-model']);
    expect(profile.toJson()['models'], ['legacy-model']);
    expect(profile.toJson()['model'], 'legacy-model');
  });

  test('normalizes model IDs and ignores malformed JSON list entries', () {
    final profile = ModelProfile.fromJson({
      'id': 'mixed',
      'model': ' current ',
      'models': [' first ', '', 42, null, 'first', '  ', 'second'],
    });

    expect(profile.availableModels, ['first', 'second', 'current']);
    expect(profile.toJson()['models'], ['first', 'second', 'current']);
    expect(
      ModelProfile.fromJson({'id': 'bad', 'models': 'not-a-list'})
          .availableModels,
      isEmpty,
    );
  });

  test('copyWith retains model IDs when switching the current model', () {
    const profile = ModelProfile(
      id: 'switch',
      label: '渠道',
      protocol: 'openai',
      endpoint: 'https://models.example/v1',
      model: 'first',
      models: ['second', 'third'],
    );

    final switched = profile.copyWith(model: 'second');
    expect(switched.model, 'second');
    expect(switched.availableModels, ['second', 'third', 'first']);
    expect(profile.copyWith(models: ['replacement']).availableModels, [
      'replacement',
      'first',
    ]);
    expect(
      profile.copyWith(models: []).copyWith(model: 'new').availableModels,
      ['first', 'new'],
    );
  });

  test('model value equality compares normalized model lists deeply', () {
    const profile = ModelProfile(
      id: 'equal',
      label: '渠道',
      protocol: 'openai',
      endpoint: 'https://models.example/v1',
      model: 'current',
      models: [' first ', 'first', ''],
    );
    final equivalent = profile.copyWith(models: ['first', 'current']);

    expect(profile, equivalent);
    expect(profile.hashCode, equivalent.hashCode);
    expect(profile, isNot(profile.copyWith(models: ['different'])));
    expect(profile, isNot(profile.copyWith(model: 'first')));
    expect(
      profile.copyWith(models: ['first', 'second']),
      isNot(profile.copyWith(models: ['second', 'first'])),
    );
  });

  test(
    'saves a default current model and preserves flat compatibility',
    () async {
      await preferences.setString(ModelProfileStore.legacyNameKey, 'current');
      const profile = ModelProfile(
        id: 'multiple',
        label: '多模型',
        protocol: 'openai',
        endpoint: 'https://models.example/v1',
        model: 'current',
        models: [' first ', 'first', '', 'current'],
      );

      await store.saveProfile(profile);
      var loaded = (await store.loadProfiles()).firstWhere(
        (item) => item.id == profile.id,
      );
      expect(loaded.models, ['first', 'current']);
      expect(loaded.model, 'current');
      expect(preferences.getString(ModelProfileStore.legacyNameKey), 'current');

      await store.saveProfile(profile.copyWith(model: '  '));
      loaded = (await store.loadProfiles()).firstWhere(
        (item) => item.id == profile.id,
      );
      expect(loaded.model, 'first');
      expect(loaded.availableModels, ['first', 'current']);
    },
  );

  test('retains every model ID in a large saved catalog', () async {
    final models = List.generate(250, (index) => 'model-$index');
    final profile = ModelProfile(
      id: 'large',
      label: '完整列表',
      protocol: 'openai',
      endpoint: 'https://models.example/v1',
      model: models.last,
      models: models,
    );

    await store.saveProfile(profile);

    expect((await store.loadProfiles()).single.availableModels, models);
  });
}
