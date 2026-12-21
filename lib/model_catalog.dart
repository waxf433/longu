import 'dart:convert';

import 'package:http/http.dart' as http;

/// A model id that can be sent to a configured provider.
class AvailableModel {
  const AvailableModel({required this.id, this.displayName});

  final String id;
  final String? displayName;

  @override
  bool operator ==(Object other) =>
      other is AvailableModel &&
      other.id == id &&
      other.displayName == displayName;

  @override
  int get hashCode => Object.hash(id, displayName);
}

class ModelCatalogException implements Exception {
  const ModelCatalogException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Reads the model catalogue exposed by common model protocols.
class ModelCatalogService {
  ModelCatalogService({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  Future<List<AvailableModel>> listModels({
    required String protocol,
    required Uri baseUri,
    required String apiKey,
  }) async {
    final root = baseUri.path.replaceFirst(RegExp(r'/$'), '');
    final uri = switch (protocol) {
      'anthropic' => baseUri.replace(path: '$root/v1/models'),
      'gemini' => baseUri.replace(path: '$root/models'),
      'ollama' => baseUri.replace(path: '$root/api/tags'),
      _ => baseUri.replace(path: '$root/models'),
    };
    final headers = <String, String>{'Accept': 'application/json'};
    if (protocol == 'anthropic') {
      headers['x-api-key'] = apiKey;
      headers['anthropic-version'] = '2023-06-01';
    } else if (protocol == 'gemini') {
      headers['x-goog-api-key'] = apiKey;
    } else if (protocol != 'ollama' || apiKey.isNotEmpty) {
      headers['Authorization'] = 'Bearer $apiKey';
    }

    late final http.Response response;
    try {
      response = await _client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw const ModelCatalogException('无法连接模型服务，请检查地址、网络和证书');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ModelCatalogException(
        '模型服务返回 HTTP ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      throw const ModelCatalogException('模型服务返回的模型列表格式无效');
    }
    if (decoded is! Map) {
      throw const ModelCatalogException('模型服务返回的模型列表格式无效');
    }
    final rawModels = switch (protocol) {
      'gemini' => decoded['models'],
      'ollama' => decoded['models'],
      _ => decoded['data'],
    };
    if (rawModels is! List) {
      throw const ModelCatalogException('该服务没有提供可读取的模型列表');
    }

    final result = <AvailableModel>[];
    for (final raw in rawModels.whereType<Map>()) {
      final rawId = protocol == 'gemini'
          ? raw['name']
          : protocol == 'ollama'
          ? raw['name']
          : raw['id'];
      if (rawId is! String || rawId.isEmpty) continue;
      final id = protocol == 'gemini' && rawId.startsWith('models/')
          ? rawId.substring('models/'.length)
          : rawId;
      if (protocol == 'gemini') {
        final methods = raw['supportedGenerationMethods'];
        if (methods is List && !methods.contains('generateContent')) continue;
      }
      final displayName = raw['display_name'] ?? raw['displayName'];
      result.add(
        AvailableModel(
          id: id,
          displayName: displayName is String && displayName.isNotEmpty
              ? displayName
              : null,
        ),
      );
    }
    if (result.isEmpty) {
      throw const ModelCatalogException('服务已响应，但未找到可用模型');
    }
    result.sort((a, b) => a.id.compareTo(b.id));
    return result;
  }

  void close() => _client.close();
}
