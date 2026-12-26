import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class ApiKeyStore {
  Future<String?> read({String profileId = 'default'});
  Future<void> write(String value, {String profileId = 'default'});
  Future<void> delete({String profileId = 'default'});
}

class SecureApiKeyStore implements ApiKeyStore {
  const SecureApiKeyStore();

  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read({String profileId = 'default'}) async {
    final key = await _storage.read(key: 'model.apiKey.$profileId');
    if (key != null || profileId != 'default') return key;
    return _storage.read(key: 'model.apiKey');
  }

  @override
  Future<void> write(String value, {String profileId = 'default'}) =>
      _storage.write(key: 'model.apiKey.$profileId', value: value);

  @override
  Future<void> delete({String profileId = 'default'}) async {
    await _storage.delete(key: 'model.apiKey.$profileId');
    if (profileId == 'default') {
      await _storage.delete(key: 'model.apiKey');
    }
  }
}
