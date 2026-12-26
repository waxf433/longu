// Local smoke check. Only lists executables, never approves a prompt or logs a key.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dragonbone/models/model_catalog.dart';

Future<void> main() async {
  final rng = Random.secure();
  final token = base64Url.encode(List.generate(32, (_) => rng.nextInt(256)));
  final server = await Process.start(
    'node',
    [
      '--input-type=module',
      '-e',
      '''
    import { createBridge } from './tools/agent_bridge.mjs';
    const s = createBridge({ approve: () => false });
    s.listen(0, '127.0.0.1', () => console.log(s.address().port));
    process.stdin.on('end', () => s.close()).resume();
  ''',
    ],
    environment: {'DRAGONBONE_BRIDGE_TOKEN': token},
  );
  final catalog = ModelCatalogService();
  try {
    final port = await server.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 10));
    final models = await catalog.listModels(
      protocol: 'openai',
      baseUri: Uri.parse('http://127.0.0.1:${int.parse(port)}/v1'),
      apiKey: token,
    );
    stdout.writeln('发现本机 CLI（未检查登录）：${models.map((m) => m.id).join('、')}');
  } finally {
    catalog.close();
    await server.stdin.close();
    await server.exitCode.timeout(
      const Duration(seconds: 3),
      onTimeout: () {
        server.kill();
        return -1;
      },
    );
  }
}
