import 'dart:async';
import 'dart:io';

import 'package:dragonbone/settings/access_state.dart';
import 'package:dragonbone/linux/linux_environment.dart';
import 'package:dragonbone/settings/root_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const _release = LinuxRootfsRelease(
  name: 'Test rootfs',
  version: '1.0.0',
  arch: 'aarch64',
  fileName: 'test-rootfs.tar.gz',
  baseUrl: 'https://example.invalid/releases',
  sizeBytes: 10,
  sha256: '0000000000000000000000000000000000000000000000000000000000000000',
  source: 'test',
);

const _bundledRelease = LinuxRootfsRelease(
  name: 'Bundled rootfs',
  version: '1.0.0',
  arch: 'aarch64',
  fileName: 'bundled-rootfs.tar.gz',
  baseUrl: 'https://example.invalid/releases',
  sizeBytes: 10,
  sha256: '0000000000000000000000000000000000000000000000000000000000000000',
  source: 'bundled test',
  bundledAsset: 'assets/test-rootfs.tar.gz',
);

LinuxEnvironment _environment({
  String downloadsDir = '/data/files/linux/downloads',
  bool installed = false,
  String? version,
  bool supported = true,
  int freeBytes = 1024 * 1024 * 1024,
  bool projects = true,
}) => LinuxEnvironment(
  filesDir: '/data/files',
  rootfsDir: '/data/files/linux/rootfs',
  downloadsDir: downloadsDir,
  projectsDir: '/data/files/linux/projects',
  freeBytes: freeBytes,
  totalBytes: 8 * 1024 * 1024 * 1024,
  rootfsBytes: installed ? 12 * 1024 * 1024 : 0,
  downloadsBytes: 0,
  projectsBytes: projects ? 2048 : 0,
  projectCount: projects ? 2 : 0,
  appUid: 10123,
  abis: const ['arm64-v8a', 'armeabi-v7a'],
  supported: supported,
  rootfs: LinuxRootfsState(
    installed: installed,
    version: version,
    sha256: installed ? _release.sha256 : null,
    source: installed ? _release.baseUrl : null,
    installedAt: installed ? 1000 : null,
  ),
);

class _FakeBridge extends LinuxBridge {
  _FakeBridge(this.environment);

  LinuxEnvironment environment;
  int installCalls = 0;
  int uninstallCalls = 0;
  bool? lastDeleteProjects;
  bool failInstall = false;
  bool failUninstall = false;

  @override
  Future<LinuxEnvironment> getEnvironment() async => environment;

  @override
  Future<LinuxEnvironment> installRootfs(LinuxRootfsRelease release) async {
    installCalls++;
    if (failInstall) {
      throw PlatformException(
        code: 'checksum_mismatch',
        message: 'SHA-256 校验失败，已保留原有环境',
      );
    }
    environment = _environment(installed: true, version: release.version);
    return environment;
  }

  @override
  Future<LinuxUninstallResult> uninstallRootfs({
    required bool deleteProjects,
  }) async {
    uninstallCalls++;
    lastDeleteProjects = deleteProjects;
    if (failUninstall) {
      throw PlatformException(code: 'rootfs_busy', message: 'Linux 环境正在使用');
    }
    final removed = [
      environment.rootfsDir,
      environment.downloadsDir,
      if (deleteProjects) environment.projectsDir,
    ];
    environment = _environment(installed: false, projects: !deleteProjects);
    return LinuxUninstallResult(removed: removed, environment: environment);
  }
}

class _FakeDownloadClient extends http.BaseClient {
  _FakeDownloadClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  handler;
  int closeCalls = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);

  @override
  void close() {
    closeCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(AccessState.resetForTesting);

  test(
    'native bridges share real grants, refresh and invalidate evidence',
    () async {
      const root = RootBridge();
      const linux = LinuxBridge();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var rootCalls = 0;
      var supportCalls = 0;
      var environmentCalls = 0;
      var denied = false;
      messenger.setMockMethodCallHandler(root.channel, (call) async {
        rootCalls++;
        expect(call.method, 'probeRootIdentity');
        return {'status': 'granted', 'uid': 0, 'message': 'Root granted'};
      });
      messenger.setMockMethodCallHandler(linux.channel, (call) async {
        if (call.method == 'getEnvironment') {
          environmentCalls++;
          return {'rootfsInstalled': false};
        }
        if (call.method == 'runChrootCommand') {
          throw PlatformException(code: 'su_denied', message: 'Root 已撤销');
        }
        supportCalls++;
        expect(call.method, 'checkChrootSupport');
        return {
          'status': denied ? 'denied' : 'granted',
          'uid': denied ? null : 0,
          'message': 'support result',
        };
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(root.channel, null);
        messenger.setMockMethodCallHandler(linux.channel, null);
      });

      // A cold read never runs su or relies on an old persisted flag.
      expect(root.lastProbe, isNull);
      await Future.wait([
        linux.getEnvironment(),
        const LinuxBridge().getEnvironment(),
      ]);
      expect(environmentCalls, 1);
      expect(rootCalls, 0);
      expect(supportCalls, 0);
      await root.checkIdentity();
      expect(linux.lastRoot?.status, RootProbeStatus.granted);
      expect(linux.lastSupport, isNull);
      expect(rootCalls, 1);
      await linux.checkSupport();
      expect(const RootBridge().lastProbe?.status, RootProbeStatus.granted);
      expect(const LinuxBridge().lastSupport?.granted, isTrue);
      await linux.loadEnvironment(refresh: true);
      expect(environmentCalls, 2);
      denied = true;
      await linux.checkSupport();
      expect(root.lastProbe?.status, RootProbeStatus.denied);
      expect(linux.lastSupport?.granted, isFalse);
      linux.invalidateRoot();
      expect(root.lastProbe, isNull);
      expect(linux.lastSupport, isNull);
      expect(rootCalls, 1);
      expect(supportCalls, 2);

      await root.checkIdentity();
      await expectLater(
        linux.runChrootCommand(command: 'ls', workingDirectory: '.'),
        throwsA(isA<PlatformException>()),
      );
      expect(root.lastProbe, isNull);
      expect(linux.lastSupport, isNull);
      expect(rootCalls, 2);
      expect(supportCalls, 2);
    },
  );

  test('environment and support results parse native maps safely', () {
    final env = LinuxEnvironment.fromMap({
      'filesDir': '/data/files',
      'rootfsDir': '/data/files/linux/rootfs',
      'downloadsDir': '/data/files/linux/downloads',
      'projectsDir': '/data/files/linux/projects',
      'freeBytes': 123,
      'totalBytes': 456,
      'rootfsBytes': 7,
      'downloadsBytes': 8,
      'projectsBytes': 9,
      'projectCount': 2,
      'appUid': 10123,
      'abis': ['arm64-v8a'],
      'supported': true,
      'rootfsInstalled': true,
      'rootfsVersion': '3.25.1',
      'rootfsSha256': 'abc',
      'rootfsSource': 'src',
      'rootfsInstalledAt': 99,
    });
    expect(env.supported, isTrue);
    expect(env.rootfs.installed, isTrue);
    expect(env.rootfs.version, '3.25.1');
    expect(env.freeBytes, 123);
    expect(env.projectCount, 2);

    final probe = {
      'status': 'granted',
      'command': 'su -c ...',
      'message': 'ok',
      'uid': 0,
      'machine': 'aarch64',
      'chrootPath': '/system/bin/chroot',
      'mountPath': '/system/bin/mount',
      'umountPath': '/system/bin/umount',
    };
    expect(ChrootSupportResult.fromMap(probe).ready, isFalse);
    final support = ChrootSupportResult.fromMap({
      ...probe,
      'mknodPath': '/system/bin/mknod',
    });
    expect(support.mknodPath, '/system/bin/mknod');
    expect(support.status, ChrootSupportStatus.granted);
    expect(support.ready, isTrue);

    final unknown = ChrootSupportResult.fromMap({'status': 'weird'});
    expect(unknown.status, ChrootSupportStatus.error);
    expect(unknown.ready, isFalse);
    expect(unknown.message, isNotEmpty);
  });

  test('pinned Ubuntu Base metadata matches the official release', () async {
    expect(ubuntuRootfsRelease.name, 'Ubuntu Base');
    expect(ubuntuRootfsRelease.version, '24.04.5');
    expect(ubuntuRootfsRelease.arch, 'arm64');
    expect(ubuntuRootfsRelease.sizeBytes, 29936675);
    expect(ubuntuRootfsRelease.sha256.length, 64);
    expect(
      ubuntuRootfsRelease.downloadUrl,
      'https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-arm64.tar.gz',
    );
    expect(
      ubuntuRootfsRelease.bundledAsset,
      'assets/ubuntu/ubuntu-base-24.04.5-base-arm64.tar.gz',
    );
    final bundled = await rootBundle.load(ubuntuRootfsRelease.bundledAsset!);
    expect(bundled.lengthInBytes, ubuntuRootfsRelease.sizeBytes);
    expect(formatBytes(29936675), '28.5 MiB');
  });

  test(
    'downloader pauses, keeps partial data and resumes with Range',
    () async {
      final directory = await Directory.systemTemp.createTemp('db-download-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/rootfs.tar.gz');
      final controller = StreamController<List<int>>();
      String? range;
      final client = _FakeDownloadClient((request) async {
        range = request.headers['Range'];
        if (range == null) {
          return http.StreamedResponse(
            controller.stream,
            200,
            contentLength: 10,
          );
        }
        return http.StreamedResponse(
          Stream.value([5, 6, 7, 8, 9]),
          206,
          contentLength: 5,
          headers: {'content-range': 'bytes 5-9/10'},
        );
      });
      final downloader = RootfsDownloader(
        release: _release,
        clientFactory: () => client,
      );
      final start = downloader.start(file.path);
      controller.add([0, 1, 2, 3, 4]);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(downloader.bytes, 5);
      downloader.pause();
      await start;
      expect(downloader.phase, DownloadPhase.paused);
      expect(await file.length(), 5);

      await downloader.resume(file.path);
      expect(range, 'bytes=5-');
      expect(downloader.phase, DownloadPhase.completed);
      expect(downloader.bytes, 10);
      expect(await file.readAsBytes(), [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
      await controller.close();
    },
  );

  test('server ignoring Range restarts from zero', () async {
    final directory = await Directory.systemTemp.createTemp('db-download-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/rootfs.tar.gz');
    await file.writeAsBytes([0, 1, 2, 3, 4]);
    final client = _FakeDownloadClient(
      (request) async => http.StreamedResponse(
        Stream.value([9, 8, 7, 6, 5, 4, 3, 2, 1, 0]),
        200,
        contentLength: 10,
      ),
    );
    final downloader = RootfsDownloader(
      release: _release,
      clientFactory: () => client,
    );
    await downloader.start(file.path);
    expect(downloader.phase, DownloadPhase.completed);
    expect(await file.readAsBytes(), [9, 8, 7, 6, 5, 4, 3, 2, 1, 0]);
  });

  test(
    'wrong size, HTTP error and incomplete stream fail without installing',
    () async {
      final directory = await Directory.systemTemp.createTemp('db-download-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/rootfs.tar.gz');

      var downloader = RootfsDownloader(
        release: _release,
        clientFactory: () => _FakeDownloadClient(
          (request) async => http.StreamedResponse(
            Stream.value([1, 2]),
            200,
            contentLength: 2,
          ),
        ),
      );
      await downloader.start(file.path);
      expect(downloader.phase, DownloadPhase.failed);
      expect(downloader.error, contains('不一致'));

      if (await file.exists()) await file.delete();
      downloader = RootfsDownloader(
        release: _release,
        clientFactory: () => _FakeDownloadClient(
          (request) async => http.StreamedResponse(const Stream.empty(), 404),
        ),
      );
      await downloader.start(file.path);
      expect(downloader.phase, DownloadPhase.failed);
      expect(downloader.error, contains('404'));

      if (await file.exists()) await file.delete();
      downloader = RootfsDownloader(
        release: _release,
        clientFactory: () => _FakeDownloadClient(
          (request) async => http.StreamedResponse(
            Stream.value([1, 2, 3]),
            200,
            contentLength: 10,
          ),
        ),
      );
      await downloader.start(file.path);
      expect(downloader.phase, DownloadPhase.failed);
      expect(downloader.error, contains('不完整'));
    },
  );

  test(
    'manager downloads, verifies, installs and preserves projects',
    () async {
      final directory = await Directory.systemTemp.createTemp('db-manager-');
      addTearDown(() => directory.delete(recursive: true));
      final env = _environment(downloadsDir: directory.path);
      final bridge = _FakeBridge(env);
      final client = _FakeDownloadClient(
        (request) async => http.StreamedResponse(
          Stream.value([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]),
          200,
          contentLength: 10,
        ),
      );
      final manager = LinuxRootfsManager(
        bridge: bridge,
        release: _release,
        clientFactory: () => client,
      );
      addTearDown(manager.dispose);
      await manager.refresh();
      expect(manager.environment!.rootfs.installed, isFalse);
      await manager.startDownload();
      expect(bridge.installCalls, 1);
      expect(manager.phase, RootfsManagerPhase.idle);
      expect(manager.environment!.rootfs.installed, isTrue);
      expect(manager.message, contains('已安装'));
      expect(manager.environment!.projectsBytes, 2048);
    },
  );

  test(
    'bundled rootfs is prepared and installed without a network download',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp('db-bundled-');
      addTearDown(() => directory.delete(recursive: true));
      final bridge = _FakeBridge(_environment(downloadsDir: directory.path));
      var requests = 0;
      final manager = LinuxRootfsManager(
        bridge: bridge,
        release: _bundledRelease,
        assetLoader: (name) async {
          expect(name, _bundledRelease.bundledAsset);
          return ByteData.sublistView(
            Uint8List.fromList([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]),
          );
        },
        clientFactory: () => _FakeDownloadClient((request) async {
          requests++;
          return http.StreamedResponse(const Stream.empty(), 500);
        }),
      );
      addTearDown(manager.dispose);
      await manager.ensureLoaded();
      expect(bridge.installCalls, 1);
      expect(manager.environment!.rootfs.installed, isTrue);
      expect(manager.phase, RootfsManagerPhase.idle);
      expect(manager.message, contains('已安装内置'));
      expect(requests, 0);
    },
  );

  test('concurrent startup and Linux page prepare the bundle only once', () async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('db-concurrent-');
    addTearDown(() => directory.delete(recursive: true));
    final bridge = _FakeBridge(_environment(downloadsDir: directory.path));
    final ready = Completer<ByteData>();
    final loading = Completer<void>();
    var loads = 0;
    LinuxRootfsManager manager() => LinuxRootfsManager(
      bridge: bridge,
      release: _bundledRelease,
      assetLoader: (_) {
        loads++;
        if (!loading.isCompleted) loading.complete();
        return ready.future;
      },
    );
    final startup = manager();
    final page = manager();
    addTearDown(startup.dispose);
    addTearDown(page.dispose);
    final first = startup.ensureLoaded();
    await loading.future;
    final second = page.ensureLoaded();
    // Allow the page to observe the in-flight install before releasing assets.
    await Future<void>.delayed(Duration.zero);
    expect(page.phase, RootfsManagerPhase.preparing);
    ready.complete(ByteData.sublistView(Uint8List(10)));
    await Future.wait([first, second]);
    expect(loads, 1);
    expect(bridge.installCalls, 1);
    expect(page.environment!.rootfs.installed, isTrue);
    expect(page.phase, RootfsManagerPhase.idle);
  });

  test('failed warmup requires explicit retry even after a restart', () async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('db-retry-');
    addTearDown(() => directory.delete(recursive: true));
    final bridge = _FakeBridge(_environment(downloadsDir: directory.path))
      ..failInstall = true;
    var loads = 0;
    LinuxRootfsManager manager() {
      final instance = LinuxRootfsManager(
        bridge: bridge,
        release: _bundledRelease,
        assetLoader: (_) async {
          loads++;
          return ByteData(10);
        },
      );
      addTearDown(instance.dispose);
      return instance;
    }

    await manager().ensureLoaded();
    final page = manager();
    await page.ensureLoaded();
    expect(loads, 1);
    expect(page.phase, RootfsManagerPhase.failed);
    expect(page.error, contains('SHA-256'));
    expect(page.message, isNull);

    AccessState.resetForTesting();
    final restarted = manager();
    await restarted.ensureLoaded();
    expect(restarted.phase, RootfsManagerPhase.failed);
    expect(restarted.error, contains('重试'));
    expect(bridge.installCalls, 1);
    bridge.failInstall = false;
    await restarted.startDownload();
    expect(bridge.installCalls, 2);
    expect(restarted.environment!.rootfs.installed, isTrue);
    expect(restarted.error, isNull);
    expect(restarted.phase, RootfsManagerPhase.idle);
  });

  test('unreadable pending state never authorizes a fresh install', () async {
    SharedPreferences.setMockInitialValues({
      'linux.rootfs.installPending': 'invalid',
    });
    final bridge = _FakeBridge(_environment());
    var loads = 0;
    final manager = LinuxRootfsManager(
      bridge: bridge,
      release: _bundledRelease,
      assetLoader: (_) async {
        loads++;
        return ByteData(1);
      },
    );
    addTearDown(manager.dispose);
    await manager.ensureLoaded();
    expect(loads, 0);
    expect(bridge.installCalls, 0);
  });

  test('concurrent page keeps the actual bundled preparation error', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = _FakeBridge(_environment());
    final ready = Completer<ByteData>();
    final loading = Completer<void>();
    LinuxRootfsManager manager() => LinuxRootfsManager(
      bridge: bridge,
      release: _bundledRelease,
      assetLoader: (_) {
        loading.complete();
        return ready.future;
      },
    );
    final startup = manager();
    final page = manager();
    addTearDown(startup.dispose);
    addTearDown(page.dispose);
    final first = startup.ensureLoaded();
    await loading.future;
    final second = page.ensureLoaded();
    await Future<void>.delayed(Duration.zero);
    ready.complete(ByteData(2));
    await Future.wait([first, second]);
    expect(page.phase, RootfsManagerPhase.failed);
    expect(page.error, contains('不一致'));
    expect(page.message, isNull);
    expect(bridge.installCalls, 0);
  });

  test('bundled rootfs rejects an asset with the wrong size', () async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('db-bundled-bad-');
    addTearDown(() => directory.delete(recursive: true));
    final bridge = _FakeBridge(_environment(downloadsDir: directory.path));
    final manager = LinuxRootfsManager(
      bridge: bridge,
      release: _bundledRelease,
      assetLoader: (name) async =>
          ByteData.sublistView(Uint8List.fromList([0, 1, 2])),
    );
    addTearDown(manager.dispose);
    await manager.ensureLoaded();
    expect(bridge.installCalls, 0);
    expect(manager.phase, RootfsManagerPhase.failed);
    expect(manager.error, contains('不一致'));
  });

  test(
    'bundled rootfs does not auto-install after an explicit uninstall',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = _FakeBridge(
        _environment(installed: true, version: '3.25.1'),
      );
      final manager = LinuxRootfsManager(
        bridge: bridge,
        release: _bundledRelease,
        assetLoader: (name) async =>
            ByteData.sublistView(Uint8List.fromList(List.filled(10, 1))),
      );
      addTearDown(manager.dispose);
      await manager.ensureLoaded();
      await manager.uninstall(deleteProjects: false);
      expect(manager.environment!.rootfs.installed, isFalse);
      expect(bridge.uninstallCalls, 1);
      final second = LinuxRootfsManager(
        bridge: bridge,
        release: _bundledRelease,
        assetLoader: (name) async =>
            ByteData.sublistView(Uint8List.fromList(List.filled(10, 1))),
      );
      addTearDown(second.dispose);
      await second.ensureLoaded();
      expect(bridge.installCalls, 0);
    },
  );

  test(
    'manager blocks unsupported ABI and low storage without network',
    () async {
      var requests = 0;
      final bridge = _FakeBridge(
        _environment(supported: false, freeBytes: 1024 * 1024 * 1024),
      );
      final manager = LinuxRootfsManager(
        bridge: bridge,
        release: _release,
        clientFactory: () => _FakeDownloadClient((request) async {
          requests++;
          return http.StreamedResponse(const Stream.empty(), 500);
        }),
      );
      addTearDown(manager.dispose);
      await manager.refresh();
      await manager.startDownload();
      expect(manager.phase, RootfsManagerPhase.failed);
      expect(manager.error, contains('ARM64'));
      expect(requests, 0);

      final low = LinuxRootfsManager(
        bridge: _FakeBridge(_environment(freeBytes: 1024)),
        release: _release,
        clientFactory: () => _FakeDownloadClient((request) async {
          requests++;
          return http.StreamedResponse(const Stream.empty(), 500);
        }),
      );
      addTearDown(low.dispose);
      await low.refresh();
      await low.startDownload();
      expect(low.phase, RootfsManagerPhase.failed);
      expect(low.error, contains('存储空间不足'));
      expect(requests, 0);
    },
  );

  test(
    'install failure is reported and leaves existing environment intact',
    () async {
      final directory = await Directory.systemTemp.createTemp('db-manager-');
      addTearDown(() => directory.delete(recursive: true));
      final env = _environment(
        downloadsDir: directory.path,
        installed: true,
        version: '3.24.0',
      );
      final bridge = _FakeBridge(env)..failInstall = true;
      final manager = LinuxRootfsManager(
        bridge: bridge,
        release: _release,
        clientFactory: () => _FakeDownloadClient(
          (request) async => http.StreamedResponse(
            Stream.value([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]),
            200,
            contentLength: 10,
          ),
        ),
      );
      addTearDown(manager.dispose);
      await manager.refresh();
      await manager.startDownload();
      expect(manager.phase, RootfsManagerPhase.failed);
      expect(manager.error, contains('SHA-256'));
      expect(manager.environment!.rootfs.version, '3.24.0');
    },
  );

  test('uninstall passes project choice and reports removed paths', () async {
    final bridge = _FakeBridge(
      _environment(installed: true, version: '3.25.1'),
    );
    final manager = LinuxRootfsManager(
      bridge: bridge,
      release: _release,
      clientFactory: () => _FakeDownloadClient(
        (request) async => http.StreamedResponse(const Stream.empty(), 500),
      ),
    );
    addTearDown(manager.dispose);
    await manager.refresh();
    await manager.uninstall(deleteProjects: false);
    expect(bridge.uninstallCalls, 1);
    expect(bridge.lastDeleteProjects, isFalse);
    expect(manager.message, contains('/data/files/linux/rootfs'));
    expect(manager.environment!.projectsBytes, 2048);
    expect(manager.environment!.rootfs.installed, isFalse);
  });
}
