import 'package:dragonbone/model_profile_store.dart';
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
  });
}
