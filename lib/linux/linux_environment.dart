import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../settings/access_state.dart';
import '../settings/root_settings.dart';

class LinuxRootfsRelease {
  const LinuxRootfsRelease({
    required this.name,
    required this.version,
    required this.arch,
    required this.fileName,
    required this.baseUrl,
    required this.sizeBytes,
    required this.sha256,
    required this.source,
    this.bundledAsset,
  });

  final String name;
  final String version;
  final String arch;
  final String fileName;
  final String baseUrl;
  final int sizeBytes;
  final String sha256;
  final String source;

  /// App asset containing the pinned archive; null keeps the network downloader for custom releases.
  final String? bundledAsset;

  String get downloadUrl => '$baseUrl/$fileName';
}

/// Pinned Ubuntu Base ARM64 rootfs. The SHA-256 and size come from the
/// official Ubuntu Base 24.04 release directory / SHA256SUMS.
const ubuntuRootfsRelease = LinuxRootfsRelease(
  name: 'Ubuntu Base',
  version: '24.04.5',
  arch: 'arm64',
  fileName: 'ubuntu-base-24.04.5-base-arm64.tar.gz',
  baseUrl: 'https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release',
  sizeBytes: 29936675,
  sha256: 'a91d5a93010193712d346d761372b7c9db6dfcf093893161c64ca107f05914f2',
  source: 'Ubuntu 官方镜像（cdimage.ubuntu.com）',
  bundledAsset: 'assets/ubuntu/ubuntu-base-24.04.5-base-arm64.tar.gz',
);

/// Extra free space required for download + extraction of the Ubuntu rootfs.
const linuxRootfsInstallMarginBytes = 256 * 1024 * 1024;

/// Fixed command shown before the chroot support probe. It matches the native
/// ChrootRules.SUPPORT_DISPLAY string.
const linuxChrootSupportCommand =
    "su -c 'id -u; uname -m; echo \"CHROOT=\$(command -v chroot || true)\"; "
    "echo \"MOUNT=\$(command -v mount || true)\"; echo \"UMOUNT=\$(command -v umount || true)\"; "
    "echo \"MKNOD=\$(command -v mknod || true)\"'";

const _commonMounts = ['/proc（procfs，进程信息）', '/tmp（tmpfs，临时文件）'];
const _projectsMount = '/home/dragon/projects（绑定应用内部项目目录）';

// Match ChrootRules.MOUNTS and INTERACTIVE_MOUNTS. PTY replaces /dev,
// it does not add a second /dev to the non-interactive mount list.
const linuxChrootMounts = [
  ..._commonMounts,
  '/dev（临时 tmpfs，仅创建 null、zero、random、urandom 四个字符设备）',
  _projectsMount,
];

const linuxPtyMounts = [
  ..._commonMounts,
  '/dev（临时 tmpfs，创建 null、zero、random、urandom、tty 和 ptmx 链接）',
  '/dev/pts（独立 devpts newinstance，不复用宿主终端）',
  _projectsMount,
];

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB';
}

class LinuxRootfsState {
  const LinuxRootfsState({
    required this.installed,
    this.version,
    this.sha256,
    this.source,
    this.installedAt,
  });

  final bool installed;
  final String? version;
  final String? sha256;
  final String? source;
  final int? installedAt;

  factory LinuxRootfsState.fromMap(Map<dynamic, dynamic> map) =>
      LinuxRootfsState(
        installed: map['rootfsInstalled'] == true,
        version: map['rootfsVersion'] as String?,
        sha256: map['rootfsSha256'] as String?,
        source: map['rootfsSource'] as String?,
        installedAt: (map['rootfsInstalledAt'] as num?)?.toInt(),
      );
}

class LinuxEnvironment {
  const LinuxEnvironment({
    required this.filesDir,
    required this.rootfsDir,
    required this.downloadsDir,
    required this.projectsDir,
    required this.freeBytes,
    required this.totalBytes,
    required this.rootfsBytes,
    required this.downloadsBytes,
    required this.projectsBytes,
    required this.projectCount,
    required this.appUid,
    required this.abis,
    required this.supported,
    required this.rootfs,
    this.taskRunning = false,
    this.taskCommand,
    this.taskWorkingDirectory,
    this.nodeInstalled = false,
    this.nodeVersion,
    this.nodeRelease,
    this.nodeUrl,
    this.nodeSizeBytes,
    this.nodeSha256,
    this.nodeRequiredBytes,
    this.nodeBlockedReason,
  });

  final String filesDir;
  final String rootfsDir;
  final String downloadsDir;
  final String projectsDir;
  final int freeBytes;
  final int totalBytes;
  final int rootfsBytes;
  final int downloadsBytes;
  final int projectsBytes;
  final int projectCount;
  final int appUid;
  final List<String> abis;
  final bool supported;
  final LinuxRootfsState rootfs;
  final bool taskRunning;
  final String? taskCommand;
  final String? taskWorkingDirectory;
  final bool nodeInstalled;
  final String? nodeVersion;
  final String? nodeRelease;
  final String? nodeUrl;
  final int? nodeSizeBytes;
  final String? nodeSha256;
  final int? nodeRequiredBytes;
  final String? nodeBlockedReason;

  factory LinuxEnvironment.fromMap(Map<dynamic, dynamic> map) {
    final abis =
        (map['abis'] as List?)?.whereType<String>().toList(growable: false) ??
        const <String>[];
    final supported = map['supported'] == true;
    return LinuxEnvironment(
      filesDir: map['filesDir'] as String? ?? '',
      rootfsDir: map['rootfsDir'] as String? ?? '',
      downloadsDir: map['downloadsDir'] as String? ?? '',
      projectsDir: map['projectsDir'] as String? ?? '',
      freeBytes: (map['freeBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (map['totalBytes'] as num?)?.toInt() ?? 0,
      rootfsBytes: (map['rootfsBytes'] as num?)?.toInt() ?? 0,
      downloadsBytes: (map['downloadsBytes'] as num?)?.toInt() ?? 0,
      projectsBytes: (map['projectsBytes'] as num?)?.toInt() ?? 0,
      projectCount: (map['projectCount'] as num?)?.toInt() ?? 0,
      appUid: (map['appUid'] as num?)?.toInt() ?? -1,
      abis: abis,
      supported: supported || abis.any((abi) => abi == 'arm64-v8a'),
      rootfs: LinuxRootfsState.fromMap(map),
      taskRunning: map['taskRunning'] == true,
      taskCommand: map['taskCommand'] as String?,
      taskWorkingDirectory: map['taskWorkingDirectory'] as String?,
      nodeInstalled: map['nodeInstalled'] == true,
      nodeVersion: map['nodeVersion'] as String?,
      nodeRelease: map['nodeRelease'] as String?,
      nodeUrl: map['nodeUrl'] as String?,
      nodeSizeBytes: (map['nodeSizeBytes'] as num?)?.toInt(),
      nodeSha256: map['nodeSha256'] as String?,
      nodeRequiredBytes: (map['nodeRequiredBytes'] as num?)?.toInt(),
      nodeBlockedReason: map['nodeBlockedReason'] as String?,
    );
  }
}

enum ChrootSupportStatus {
  granted,
  notRoot,
  denied,
  unavailable,
  timeout,
  error,
}

ChrootSupportStatus _parseSupportStatus(String? value) {
  switch (value) {
    case 'granted':
      return ChrootSupportStatus.granted;
    case 'notRoot':
      return ChrootSupportStatus.notRoot;
    case 'denied':
      return ChrootSupportStatus.denied;
    case 'unavailable':
      return ChrootSupportStatus.unavailable;
    case 'timeout':
      return ChrootSupportStatus.timeout;
    default:
      return ChrootSupportStatus.error;
  }
}

class ChrootSupportResult {
  const ChrootSupportResult({
    required this.status,
    required this.command,
    required this.message,
    this.uid,
    this.machine,
    this.chrootPath,
    this.mountPath,
    this.umountPath,
    this.mknodPath,
    this.exitCode,
    this.output = '',
  });

  final ChrootSupportStatus status;
  final String command;
  final String message;
  final int? uid;
  final String? machine;
  final String? chrootPath;
  final String? mountPath;
  final String? umountPath;
  final String? mknodPath;
  final int? exitCode;
  final String output;

  bool get granted => status == ChrootSupportStatus.granted;
  bool get arm64 => machine == 'aarch64' || machine == 'arm64';
  bool get commandsAvailable => [
    chrootPath,
    mountPath,
    umountPath,
    mknodPath,
  ].every((path) => path != null && path.trim().isNotEmpty);
  bool get ready => granted && arm64 && commandsAvailable;

  factory ChrootSupportResult.fromMap(Map<dynamic, dynamic> map) =>
      ChrootSupportResult(
        status: _parseSupportStatus(map['status'] as String?),
        command: map['command'] as String? ?? '',
        message: map['message'] as String? ?? 'chroot 支持检查未返回结果。',
        uid: (map['uid'] as num?)?.toInt(),
        machine: map['machine'] as String?,
        chrootPath: map['chrootPath'] as String?,
        mountPath: map['mountPath'] as String?,
        umountPath: map['umountPath'] as String?,
        mknodPath: map['mknodPath'] as String?,
        exitCode: (map['exitCode'] as num?)?.toInt(),
        output: map['output'] as String? ?? '',
      );
}

class ChrootCleanupResult {
  const ChrootCleanupResult({
    required this.status,
    required this.message,
    this.exitCode,
    this.output = '',
  });

  final String status;
  final String message;
  final int? exitCode;
  final String output;

  bool get done => status == 'done';

  factory ChrootCleanupResult.fromMap(Map<dynamic, dynamic> map) =>
      ChrootCleanupResult(
        status: map['status'] as String? ?? 'error',
        message: map['message'] as String? ?? '清理结果未知。',
        exitCode: (map['exitCode'] as num?)?.toInt(),
        output: map['output'] as String? ?? '',
      );
}

class LinuxUninstallResult {
  const LinuxUninstallResult({
    required this.removed,
    required this.environment,
  });

  final List<String> removed;
  final LinuxEnvironment environment;

  factory LinuxUninstallResult.fromMap(Map<dynamic, dynamic> map) =>
      LinuxUninstallResult(
        removed:
            (map['removed'] as List?)?.whereType<String>().toList(
              growable: false,
            ) ??
            const [],
        environment: LinuxEnvironment.fromMap(
          map['environment'] as Map? ?? const {},
        ),
      );
}

class LinuxTaskEvent {
  const LinuxTaskEvent({
    required this.taskId,
    required this.type,
    this.stream,
    this.text = '',
    this.status,
    this.exitCode,
    this.message = '',
    this.rootUsed = false,
    this.runsAsAppUid = false,
    this.mounts = const [],
  });

  final String taskId;
  final String type;
  final String? stream;
  final String text;
  final String? status;
  final int? exitCode;
  final String message;
  final bool rootUsed;
  final bool runsAsAppUid;
  final List<String> mounts;

  bool get isDone => type == 'done';

  factory LinuxTaskEvent.fromMap(Map<dynamic, dynamic> map) => LinuxTaskEvent(
    taskId: map['taskId'] as String? ?? '',
    type: map['type'] as String? ?? '',
    stream: map['stream'] as String?,
    text: map['text'] as String? ?? '',
    status: map['status'] as String?,
    exitCode: (map['exitCode'] as num?)?.toInt(),
    message: map['message'] as String? ?? '',
    rootUsed: map['rootUsed'] == true,
    runsAsAppUid: map['runsAsAppUid'] == true,
    mounts:
        (map['mounts'] as List?)?.whereType<String>().toList(growable: false) ??
        const [],
  );
}

/// Environment reads are noninteractive. Privileged actions are called only
/// after the Flutter UI has shown and confirmed the action.
class LinuxBridge {
  const LinuxBridge({this.channel = const MethodChannel('com.longu.ll/linux')});

  final MethodChannel channel;

  AccessState get access =>
      AccessState.forKey(runtimeType == LinuxBridge ? 'native-access' : this);

  ChrootSupportResult? get lastSupport =>
      access.value<ChrootSupportResult>('support');

  RootProbeResult? get lastRoot => access.value<RootProbeResult>('root');

  Future<LinuxEnvironment> loadEnvironment({bool refresh = false}) async {
    if (refresh) access.record('linuxEnvironment', null);
    final environment = await getEnvironment();
    access.record('linuxEnvironment', environment);
    return environment;
  }

  Future<LinuxEnvironment> getEnvironment() =>
      access.read('linuxEnvironment', _readEnvironment);

  Future<LinuxEnvironment> _readEnvironment() async {
    final map = await channel.invokeMapMethod<dynamic, dynamic>(
      'getEnvironment',
    );
    if (map == null) throw const FormatException('empty Linux environment');
    return LinuxEnvironment.fromMap(map);
  }

  Future<LinuxEnvironment> installRootfs(LinuxRootfsRelease release) async {
    final map = await channel.invokeMapMethod<dynamic, dynamic>(
      'installRootfs',
      {
        'version': release.version,
        'sha256': release.sha256,
        'sourceUrl': release.baseUrl,
        'fileName': release.fileName,
      },
    );
    if (map == null) throw const FormatException('empty rootfs result');
    final environment = LinuxEnvironment.fromMap(map);
    access.record('linuxEnvironment', environment);
    return environment;
  }

  Future<LinuxUninstallResult> uninstallRootfs({
    required bool deleteProjects,
  }) async {
    final map = await channel.invokeMapMethod<dynamic, dynamic>(
      'uninstallRootfs',
      {'deleteProjects': deleteProjects},
    );
    if (map == null) throw const FormatException('empty uninstall result');
    final result = LinuxUninstallResult.fromMap(map);
    access.record('linuxEnvironment', result.environment);
    access.record('support', null);
    return result;
  }

  Future<ChrootSupportResult> checkSupport() async {
    try {
      final support = await checkChrootSupport();
      access.record('support', support);
      access.record(
        'root',
        RootProbeResult(
          status: RootProbeStatus.values.byName(support.status.name),
          command: support.command,
          message: support.message,
          uid: support.uid,
          machine: support.machine,
          exitCode: support.exitCode,
          output: support.output,
        ),
      );
      return support;
    } catch (_) {
      invalidateRoot();
      rethrow;
    }
  }

  void invalidateRoot() {
    access.record('root', null);
    access.record('support', null);
  }

  Future<ChrootSupportResult> checkChrootSupport() async {
    final map = await channel.invokeMapMethod<dynamic, dynamic>(
      'checkChrootSupport',
    );
    if (map == null) throw const FormatException('empty chroot support');
    return ChrootSupportResult.fromMap(map);
  }

  Future<ChrootCleanupResult> cleanupChroot() async {
    final map = await channel.invokeMapMethod<dynamic, dynamic>(
      'cleanupChroot',
    );
    if (map == null) throw const FormatException('empty cleanup result');
    final result = ChrootCleanupResult.fromMap(map);
    if (!result.done) invalidateRoot();
    return result;
  }

  Future<String> runChrootCommand({
    required String command,
    required String workingDirectory,
  }) async {
    try {
      final map = await channel.invokeMapMethod<dynamic, dynamic>(
        'runChrootCommand',
        {'command': command, 'workingDirectory': workingDirectory},
      );
      final id = map?['taskId'] as String?;
      if (id == null || id.isEmpty) {
        throw const FormatException('missing task id');
      }
      access.record('linuxEnvironment', null);
      return id;
    } on PlatformException catch (error) {
      if (error.code == 'su_unavailable' || error.code == 'su_denied') {
        invalidateRoot();
      }
      rethrow;
    }
  }

  Future<String> startInteractive({
    required String command,
    required String workingDirectory,
  }) async {
    try {
      final map = await channel.invokeMapMethod<dynamic, dynamic>(
        'startInteractive',
        {'command': command, 'workingDirectory': workingDirectory},
      );
      final id = map?['taskId'] as String?;
      if (id == null || id.isEmpty) {
        throw const FormatException('missing task id');
      }
      access.record('linuxEnvironment', null);
      return id;
    } on PlatformException catch (error) {
      if (error.code == 'su_unavailable' || error.code == 'su_denied') {
        invalidateRoot();
      }
      rethrow;
    }
  }

  Future<void> writeInput(String taskId, String text) async {
    final accepted = await channel.invokeMethod<bool>('writeTaskInput', {
      'taskId': taskId,
      'text': text,
    });
    if (accepted != true) {
      throw StateError('交互终端未确认输入，未自动重试。');
    }
  }

  Future<LinuxEnvironment> installNode() async {
    final map = await channel.invokeMapMethod<dynamic, dynamic>('installNode');
    if (map == null) throw const FormatException('empty Node.js result');
    final environment = LinuxEnvironment.fromMap(map);
    access.record('linuxEnvironment', environment);
    return environment;
  }

  Future<String> cancelTask(String taskId) async {
    final map = await channel.invokeMapMethod<dynamic, dynamic>('cancelTask', {
      'taskId': taskId,
    });
    return map?['status'] as String? ?? 'unknown';
  }

  void listenTaskEvents(void Function(LinuxTaskEvent event) onEvent) {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'taskEvent' && call.arguments is Map) {
        final event = LinuxTaskEvent.fromMap(call.arguments as Map);
        // Failed launch/command results do not prove authorization remains
        // usable. Drop old evidence without initiating another su request.
        if (event.isDone && event.status == 'failed') invalidateRoot();
        if (event.isDone) {
          access.record('linuxEnvironment', null);
          if (event.status == 'succeeded' && event.rootUsed) {
            access.record(
              'root',
              RootProbeResult(
                status: RootProbeStatus.granted,
                command: '',
                uid: 0,
                message: '本次 Linux 任务已成功通过 Root 启动 chroot；命令以应用 UID 运行。',
              ),
            );
          }
        }
        onEvent(event);
      }
      return null;
    });
  }

  void dispose() {
    channel.setMethodCallHandler(null);
  }
}

enum DownloadPhase { idle, downloading, paused, completed, failed }

class _PausedException implements Exception {
  const _PausedException();
}

class RootfsDownloader {
  RootfsDownloader({
    required this.release,
    required this.clientFactory,
    this.onChanged,
  });

  final LinuxRootfsRelease release;
  final http.Client Function() clientFactory;
  void Function()? onChanged;

  DownloadPhase phase = DownloadPhase.idle;
  int bytes = 0;
  int total = 0;
  String? error;

  http.Client? _client;
  StreamSubscription<List<int>>? _subscription;
  Completer<void>? _completer;
  bool _pauseRequested = false;

  Future<void> start(String filePath) => _run(filePath);

  Future<void> resume(String filePath) => _run(filePath);

  void pause() {
    if (phase != DownloadPhase.downloading) return;
    _pauseRequested = true;
    _subscription?.cancel();
    if (_completer != null && !_completer!.isCompleted) {
      _completer!.completeError(const _PausedException());
    }
    _client?.close();
  }

  void dispose() {
    pause();
  }

  Future<void> _run(String filePath) async {
    if (phase == DownloadPhase.downloading) return;
    final file = File(filePath);
    await file.parent.create(recursive: true);
    var existing = await file.exists() ? await file.length() : 0;
    if (existing > release.sizeBytes) {
      await file.delete();
      existing = 0;
    }
    if (existing == release.sizeBytes) {
      phase = DownloadPhase.completed;
      bytes = existing;
      total = release.sizeBytes;
      error = null;
      onChanged?.call();
      return;
    }
    phase = DownloadPhase.downloading;
    error = null;
    bytes = existing;
    total = release.sizeBytes;
    _pauseRequested = false;
    onChanged?.call();
    final client = clientFactory();
    _client = client;
    IOSink? sink;
    StreamSubscription<List<int>>? subscription;
    final completer = Completer<void>();
    _completer = completer;
    try {
      final request = http.Request('GET', Uri.parse(release.downloadUrl));
      if (existing > 0) request.headers['Range'] = 'bytes=$existing-';
      final response = await client.send(request);
      var append = existing > 0;
      if (response.statusCode == 206) {
        final rangeTotal = _contentRangeTotal(
          response.headers['content-range'],
        );
        if (rangeTotal != null && rangeTotal != release.sizeBytes) {
          throw const FormatException('下载文件大小与目录不一致');
        }
        if (!append) throw const FormatException('服务器返回了意外的分段响应');
      } else if (response.statusCode == 200) {
        append = false;
        bytes = 0;
        if (response.contentLength != null &&
            response.contentLength != release.sizeBytes) {
          throw const FormatException('下载文件大小与目录不一致');
        }
      } else if (response.statusCode == 416) {
        if (existing == release.sizeBytes) {
          phase = DownloadPhase.completed;
          onChanged?.call();
          return;
        }
        throw const HttpException('下载服务器拒绝了续传请求（416）');
      } else {
        throw HttpException('下载失败：HTTP ${response.statusCode}');
      }
      sink = file.openWrite(mode: append ? FileMode.append : FileMode.write);
      subscription = response.stream.listen(
        (chunk) {
          if (_pauseRequested) return;
          sink!.add(chunk);
          bytes += chunk.length;
          if (bytes > release.sizeBytes) {
            subscription?.cancel();
            if (!completer.isCompleted) {
              completer.completeError(const FormatException('下载数据超过预期大小'));
            }
            return;
          }
          onChanged?.call();
        },
        onError: (Object error, StackTrace stack) {
          if (!completer.isCompleted) completer.completeError(error, stack);
        },
        onDone: () {
          if (!completer.isCompleted) completer.complete();
        },
        cancelOnError: true,
      );
      _subscription = subscription;
      await completer.future;
    } catch (error) {
      if (!_pauseRequested) {
        phase = DownloadPhase.failed;
        this.error = _downloadError(error);
      }
    } finally {
      await subscription?.cancel();
      _subscription = null;
      _completer = null;
      try {
        await sink?.flush();
        await sink?.close();
      } catch (_) {}
      _client = null;
      client.close();
    }
    if (_pauseRequested) {
      _pauseRequested = false;
      phase = DownloadPhase.paused;
      error = null;
      onChanged?.call();
      return;
    }
    if (phase == DownloadPhase.failed) {
      onChanged?.call();
      return;
    }
    if (bytes == release.sizeBytes) {
      phase = DownloadPhase.completed;
    } else {
      phase = DownloadPhase.failed;
      error = '下载不完整（$bytes / ${release.sizeBytes} 字节）';
    }
    onChanged?.call();
  }

  static int? _contentRangeTotal(String? header) {
    if (header == null) return null;
    final match = RegExp(r'bytes\s+\d+-\d+/(\d+)').firstMatch(header);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  static String _downloadError(Object error) {
    if (error is FormatException) return error.message;
    if (error is HttpException) return error.message;
    return '下载失败，请检查网络后手动重试。';
  }
}

enum RootfsManagerPhase {
  idle,
  preparing,
  downloading,
  paused,
  installing,
  failed,
}

class LinuxRootfsManager extends ChangeNotifier {
  LinuxRootfsManager({
    required this.bridge,
    this.release = ubuntuRootfsRelease,
    http.Client Function()? clientFactory,
    this.assetLoader,
    this.autoInstallBundled = true,
  }) : clientFactory = clientFactory ?? (() => http.Client());

  final LinuxBridge bridge;
  final LinuxRootfsRelease release;
  final http.Client Function() clientFactory;
  final Future<ByteData> Function(String name)? assetLoader;
  final bool autoInstallBundled;
  bool _autoInstallAttempted = false;
  static const _pendingKey = 'linux.rootfs.installPending';
  static const _failureKey = 'linux.rootfs.installError';
  static const _unknownResult = '上次内置 Ubuntu 安装未完成，请确认环境状态后手动重试。';
  static Future<void>? _bundledInstallInFlight;

  LinuxEnvironment? environment;
  bool loading = false;
  bool operationBusy = false;
  RootfsManagerPhase phase = RootfsManagerPhase.idle;
  int downloadedBytes = 0;
  int totalBytes = 0;
  String? message;
  String? error;
  RootfsDownloader? _downloader;
  bool _disposed = false;

  String get archivePath => environment == null
      ? ''
      : '${environment!.downloadsDir}/${release.fileName}';

  Future<void> ensureLoaded() async {
    if (environment != null || loading) return;
    final previous = bridge.access.value<LinuxEnvironment>('linuxEnvironment');
    if (previous != null) {
      environment = previous;
      _notify();
      await _maybeAutoInstall();
      return;
    }
    await refresh();
    await _maybeAutoInstall();
  }

  Future<void> _maybeAutoInstall() async {
    if (!autoInstallBundled ||
        release.bundledAsset == null ||
        _autoInstallAttempted ||
        _disposed) {
      return;
    }
    final env = environment;
    if (env == null || !env.supported || env.rootfs.installed) return;
    _autoInstallAttempted = true;
    final bool pending;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('linux.rootfs.autoInstall') == false) return;
      pending = prefs.getBool(_pendingKey) ?? false;
    } catch (_) {
      // A missing preference store is not evidence that auto-install is allowed.
      return;
    }
    if (_disposed || operationBusy || phase == RootfsManagerPhase.preparing) {
      return;
    }
    if (_bundledInstallInFlight == null && pending) {
      _showBundledFailure();
      return;
    }
    await startDownload();
  }

  void _showBundledFailure() {
    phase = RootfsManagerPhase.failed;
    message = null;
    error = bridge.access.value<String>(_failureKey) ?? _unknownResult;
    _notify();
  }

  Future<void> _startBundledInstall() async {
    final existing = _bundledInstallInFlight;
    if (existing != null) {
      phase = RootfsManagerPhase.preparing;
      message = '正在后台准备内置 Ubuntu…';
      _notify();
      await existing;
      if (_disposed) return;
      message = null;
      await refresh();
      if (error != null) {
        phase = RootfsManagerPhase.failed;
      } else if (environment?.rootfs.installed != true) {
        _showBundledFailure();
        return;
      } else {
        phase = RootfsManagerPhase.idle;
        message = '内置 Ubuntu 已准备完成。';
      }
      _notify();
      return;
    }
    final install = _runBundledInstall();
    _bundledInstallInFlight = install;
    try {
      await install;
    } finally {
      _bundledInstallInFlight = null;
    }
  }

  Future<void> _runBundledInstall() async {
    phase = RootfsManagerPhase.preparing;
    message = null;
    error = null;
    _notify();
    // Persist only a boolean, never platform error text. If the process dies
    // during extraction, opening the page must not replay an unknown result.
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(_pendingKey, true)) {
        throw StateError('Could not save install state');
      }
      if (_disposed) return;
      await _startDownload();
      if (phase == RootfsManagerPhase.idle &&
          environment?.rootfs.installed == true) {
        // A cleanup failure must not turn a verified install into a retry.
        await prefs.remove(_pendingKey).catchError((_) => false);
      }
    } catch (_) {
      phase = RootfsManagerPhase.failed;
      error = _unknownResult;
      _notify();
    } finally {
      bridge.access.record(_failureKey, error);
    }
  }

  Future<void> _setAutoInstallEnabled(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('linux.rootfs.autoInstall', value);
    } catch (_) {
      // Widget tests and non-Android targets may not provide the preference plugin.
    }
  }

  Future<void> refresh() async {
    if (loading) return;
    loading = true;
    _notify();
    try {
      environment = await bridge.loadEnvironment(refresh: true);
      if (phase != RootfsManagerPhase.failed) error = null;
    } on MissingPluginException {
      error = 'Linux 环境管理需要在 Android 应用中使用。';
    } on PlatformException catch (exception) {
      error = exception.message ?? '暂时无法读取 Linux 环境状态。';
    } catch (_) {
      error = '暂时无法读取 Linux 环境状态。';
    }
    loading = false;
    _notify();
  }

  Future<void> startDownload() async {
    if (_disposed || environment == null) return;
    if (phase == RootfsManagerPhase.downloading ||
        phase == RootfsManagerPhase.preparing ||
        phase == RootfsManagerPhase.installing ||
        operationBusy) {
      return;
    }
    if (release.bundledAsset != null) {
      await _startBundledInstall();
    } else {
      await _startDownload();
    }
  }

  Future<void> _startDownload() async {
    final env = environment!;
    if (!env.supported) {
      phase = RootfsManagerPhase.failed;
      error = '仅支持 Android ARM64（arm64-v8a）设备。';
      _notify();
      return;
    }
    final needed = release.sizeBytes + linuxRootfsInstallMarginBytes;
    if (env.freeBytes < needed) {
      phase = RootfsManagerPhase.failed;
      error =
          '存储空间不足：需要至少 ${formatBytes(needed)}，当前可用 ${formatBytes(env.freeBytes)}。';
      _notify();
      return;
    }
    error = null;
    message = null;
    if (release.bundledAsset != null) {
      await _prepareBundled();
      return;
    }
    final downloader = RootfsDownloader(
      release: release,
      clientFactory: clientFactory,
    );
    _downloader = downloader;
    downloader.onChanged = () {
      downloadedBytes = downloader.bytes;
      totalBytes = downloader.total;
      switch (downloader.phase) {
        case DownloadPhase.downloading:
          phase = RootfsManagerPhase.downloading;
          error = null;
        case DownloadPhase.paused:
          phase = RootfsManagerPhase.paused;
        case DownloadPhase.failed:
          phase = RootfsManagerPhase.failed;
          error = downloader.error;
        case DownloadPhase.completed:
        case DownloadPhase.idle:
          break;
      }
      _notify();
    };
    phase = RootfsManagerPhase.downloading;
    totalBytes = release.sizeBytes;
    downloadedBytes = 0;
    _notify();
    await downloader.start(archivePath);
    if (downloader.phase == DownloadPhase.completed) {
      await _install();
    } else if (downloader.phase == DownloadPhase.failed) {
      phase = RootfsManagerPhase.failed;
      error = downloader.error;
      _notify();
    }
  }

  Future<void> _prepareBundled() async {
    final asset = release.bundledAsset!;
    phase = RootfsManagerPhase.preparing;
    totalBytes = release.sizeBytes;
    downloadedBytes = 0;
    error = null;
    _notify();
    IOSink? sink;
    try {
      final loader = assetLoader ?? rootBundle.load;
      final data = await loader(asset);
      if (_disposed) return;
      if (data.lengthInBytes != release.sizeBytes) {
        throw const FormatException('内置 Ubuntu 资源大小与发布信息不一致');
      }
      final file = File(archivePath);
      await file.parent.create(recursive: true);
      sink = file.openWrite();
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      const chunk = 1024 * 1024;
      for (var offset = 0; offset < bytes.length; offset += chunk) {
        final end = offset + chunk < bytes.length
            ? offset + chunk
            : bytes.length;
        sink.add(Uint8List.sublistView(bytes, offset, end));
        await sink.flush();
        downloadedBytes = end;
        if (!_disposed) _notify();
        await Future<void>.delayed(Duration.zero);
        if (_disposed) return;
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (await file.length() != release.sizeBytes) {
        throw const FormatException('内置 Ubuntu 资源不完整');
      }
      await _install();
    } on FormatException catch (exception) {
      if (!_disposed) {
        phase = RootfsManagerPhase.failed;
        error = exception.message;
        _notify();
      }
    } catch (_) {
      if (!_disposed) {
        phase = RootfsManagerPhase.failed;
        error = '内置 Ubuntu 准备失败，请重试。';
        _notify();
      }
    } finally {
      await sink?.close();
    }
  }

  void pauseDownload() {
    if (phase != RootfsManagerPhase.downloading) return;
    _downloader?.pause();
  }

  Future<void> resumeDownload() async {
    final downloader = _downloader;
    if (phase != RootfsManagerPhase.paused || downloader == null) return;
    await downloader.resume(archivePath);
    if (downloader.phase == DownloadPhase.completed) {
      await _install();
    } else if (downloader.phase == DownloadPhase.failed) {
      phase = RootfsManagerPhase.failed;
      error = downloader.error;
      _notify();
    }
  }

  Future<void> _install() async {
    phase = RootfsManagerPhase.installing;
    operationBusy = true;
    error = null;
    _notify();
    try {
      environment = await bridge.installRootfs(release);
      phase = RootfsManagerPhase.idle;
      message = release.bundledAsset != null
          ? '已安装内置 ${release.name} ${release.version}；项目目录保持不变。'
          : '已安装 ${release.name} ${release.version}；项目目录保持不变。';
      await _setAutoInstallEnabled(true);
    } on MissingPluginException {
      phase = RootfsManagerPhase.failed;
      error = 'Linux 环境管理需要在 Android 应用中使用。';
    } on PlatformException catch (exception) {
      phase = RootfsManagerPhase.failed;
      error = exception.message ?? 'rootfs 安装失败，原有环境已保留。';
    } catch (_) {
      phase = RootfsManagerPhase.failed;
      error = 'rootfs 安装失败，原有环境已保留。';
    } finally {
      operationBusy = false;
      _notify();
    }
  }

  Future<void> uninstall({required bool deleteProjects}) async {
    if (operationBusy ||
        phase == RootfsManagerPhase.preparing ||
        phase == RootfsManagerPhase.downloading ||
        phase == RootfsManagerPhase.installing) {
      return;
    }
    operationBusy = true;
    error = null;
    _notify();
    try {
      final result = await bridge.uninstallRootfs(
        deleteProjects: deleteProjects,
      );
      environment = result.environment;
      message = result.removed.isEmpty
          ? '没有需要删除的内容。'
          : '已删除：${result.removed.join('、')}';
      phase = RootfsManagerPhase.idle;
      downloadedBytes = 0;
      totalBytes = 0;
      await _setAutoInstallEnabled(false);
    } on MissingPluginException {
      error = 'Linux 环境管理需要在 Android 应用中使用。';
    } on PlatformException catch (exception) {
      error = exception.message ?? '卸载失败，请查看状态后重试。';
    } catch (_) {
      error = '卸载失败，请查看状态后重试。';
    } finally {
      operationBusy = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _downloader?.dispose();
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}

/// Warms the bundled Ubuntu environment after the app shell is ready. This is
/// deliberately best-effort: non-Android targets simply have no Linux bridge,
/// while Android devices still report a visible status/error on the Linux page.
Future<void> warmBundledLinuxRootfs() async {
  final manager = LinuxRootfsManager(bridge: const LinuxBridge());
  try {
    await manager.ensureLoaded();
  } finally {
    manager.dispose();
  }
}
