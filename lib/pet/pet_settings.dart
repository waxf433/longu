import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'pet_3d_preview.dart';
import 'pet_builtin_preview.dart';
import 'pet_learning_card.dart';
import 'pet_pack_animation.dart';
import 'pet_preview_stage.dart';
import '../settings/settings_ui.dart';

const _petChannelName = 'com.longu.ll/pet';
const _defaultPetAsset = 'assets/pets/dafeiyu/front.png';

/// The state shared by the Flutter pet UI and the native floating-pet service.
class PetState {
  const PetState({
    this.enabled = false,
    this.imageBytes,
    this.size = 80,
    this.fit = 'contain',
    this.longPressMenu = false,
    this.freeMovement = true,
    int frameRate = 60,
    this.petCount = 0,
    this.feedCount = 0,
    this.message = '',
    this.petPack,
    this.usingDefaultImage = true,
    this.builtinMotion = false,
    this.supports3d = false,
    this.builtin3d = false,
  }) : frameRate = frameRate < 15 ? 15 : (frameRate > 120 ? 120 : frameRate);

  final bool enabled;
  final Uint8List? imageBytes;
  final int size;
  final String fit;
  final bool longPressMenu;
  final bool freeMovement;
  final int frameRate;
  final int petCount;
  final int feedCount;
  final String message;
  final Map<String, Object?>? petPack;
  final bool usingDefaultImage;
  final bool builtinMotion;
  final bool supports3d;
  final bool builtin3d;

  PetState copyWith({
    bool? enabled,
    Uint8List? imageBytes,
    bool clearImage = false,
    int? size,
    String? fit,
    bool? longPressMenu,
    bool? freeMovement,
    int? frameRate,
    int? petCount,
    int? feedCount,
    String? message,
    Map<String, Object?>? petPack,
    bool clearPetPack = false,
    bool? usingDefaultImage,
    bool? builtinMotion,
    bool? supports3d,
    bool? builtin3d,
  }) {
    return PetState(
      enabled: enabled ?? this.enabled,
      imageBytes: clearImage ? null : (imageBytes ?? this.imageBytes),
      size: _clampSize(size ?? this.size),
      fit: _validFit(fit ?? this.fit),
      longPressMenu: longPressMenu ?? this.longPressMenu,
      freeMovement: freeMovement ?? this.freeMovement,
      frameRate: frameRate ?? this.frameRate,
      petCount: (petCount ?? this.petCount).clamp(0, 1 << 31),
      feedCount: (feedCount ?? this.feedCount).clamp(0, 1 << 31),
      message: message ?? this.message,
      petPack: clearPetPack ? null : (petPack ?? this.petPack),
      usingDefaultImage: usingDefaultImage ?? this.usingDefaultImage,
      builtinMotion: builtinMotion ?? this.builtinMotion,
      supports3d: supports3d ?? this.supports3d,
      builtin3d: builtin3d ?? this.builtin3d,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
    'enabled': enabled,
    'imageBytes': imageBytes,
    'size': size,
    'fit': fit,
    'longPressMenu': longPressMenu,
    'freeMovement': freeMovement,
    'frameRate': frameRate,
    'petCount': petCount,
    'feedCount': feedCount,
    'message': message,
    'petPack': petPack,
    'usingDefaultImage': usingDefaultImage,
    'builtinMotion': builtinMotion,
    'supports3d': supports3d,
    'builtin3d': builtin3d,
  };

  factory PetState.fromMap(Object? value) {
    if (value is! Map) return const PetState();
    final rawImage = value['imageBytes'];
    Uint8List? image;
    if (rawImage is Uint8List) {
      image = rawImage;
    } else if (rawImage is List) {
      image = Uint8List.fromList(
        rawImage.whereType<num>().map((byte) => byte.toInt()).toList(),
      );
    }
    final rawSize = value['size'];
    final rawFrameRate = value['frameRate'];
    final rawPetCount = value['petCount'];
    final rawFeedCount = value['feedCount'];
    return PetState(
      enabled: value['enabled'] == true,
      usingDefaultImage: value['usingDefaultImage'] is bool
          ? value['usingDefaultImage'] as bool
          : value['imageBytes'] == null && value['petPack'] == null,
      imageBytes: image,
      size: _clampSize(rawSize is num ? rawSize.toInt() : 80),
      fit: _validFit(
        value['fit'] is String ? value['fit'] as String : 'contain',
      ),
      longPressMenu: value['longPressMenu'] == true,
      freeMovement: value['freeMovement'] is bool
          ? value['freeMovement'] as bool
          : true,
      frameRate: rawFrameRate is num ? rawFrameRate.toInt() : 60,
      petCount: _nonNegative(rawPetCount is num ? rawPetCount.toInt() : 0),
      feedCount: _nonNegative(rawFeedCount is num ? rawFeedCount.toInt() : 0),
      message: value['message'] is String ? value['message'] as String : '',
      petPack: value['petPack'] is Map
          ? _packMetadata(value['petPack'] as Map)
          : null,
      builtinMotion: value['builtinMotion'] == true,
      supports3d: value['supports3d'] == true,
      builtin3d: value['builtin3d'] == true,
    );
  }

  static int _clampSize(int value) => value.clamp(48, 128);
  static int _nonNegative(int value) => value < 0 ? 0 : value;
  static String _validFit(String value) =>
      value == 'cover' ? 'cover' : 'contain';
}

const _petPackActions = <String>[
  'idle',
  'walk',
  'jump',
  'fall',
  'climb',
  'fly',
  'drag',
  'pet',
  'feed',
  'play',
];

const _petActionLabels = <String, String>{
  'idle': '待机',
  'walk': '走路',
  'jump': '跳跃',
  'fall': '下落',
  'climb': '攀爬',
  'fly': '飞行',
  'drag': '拖动',
  'pet': '摸摸',
  'feed': '喂食',
  'play': '玩耍',
  'working': '工作',
  'celebrate': '庆祝',
  'stretch': '伸懒腰',
};

String _packFormatLabel(Object? format) => switch (format) {
  'shimeji' => 'Shimeji 角色包',
  'image' => '单张图片',
  _ => 'Dragonbone 角色包',
};

Map<String, int> _packAnimations(Object? value) => <String, int>{
  if (value is Map)
    for (final action in _petPackActions)
      if (value[action] is int && (value[action] as int) > 0)
        action: value[action] as int,
};

Map<String, Object?> _packMetadata(Map value) => <String, Object?>{
  if (value['token'] is String) 'token': value['token'] as String,
  'name': value['name'] is String ? value['name'] as String : '未命名角色包',
  'author': value['author'] is String ? value['author'] as String : '',
  'license': value['license'] is String ? value['license'] as String : '',
  'format': switch (value['format']) {
    'shimeji' => 'shimeji',
    'image' => 'image',
    _ => 'dragonbone',
  },
  'animations': _packAnimations(value['animations']),
};

class PetPackLibraryEntry {
  const PetPackLibraryEntry({
    required this.token,
    required this.name,
    this.author = '',
    this.format = 'dragonbone',
    this.active = false,
    this.bytes = 0,
  });

  final String token;
  final String name;
  final String author;
  final String format;
  final bool active;
  final int bytes;

  factory PetPackLibraryEntry.fromMap(Map value) {
    final token = value['token'];
    if (token is! String || token.isEmpty) {
      throw const FormatException('角色库标识无效');
    }
    final metadata = _packMetadata(value);
    return PetPackLibraryEntry(
      token: token,
      name: metadata['name']! as String,
      author: metadata['author']! as String,
      format: metadata['format']! as String,
      active: value['active'] == true,
      bytes: value['bytes'] is int && (value['bytes'] as int) >= 0
          ? value['bytes'] as int
          : 0,
    );
  }
}

/// A native-validated ZIP stage. Picking and previewing never activate the pack.
class PetPackPreview {
  const PetPackPreview({
    required this.token,
    required this.name,
    this.author = '',
    this.license = '',
    this.format = 'dragonbone',
    this.animations = const {},
    this.warnings = const [],
    required this.previewBytes,
  });

  final String token;
  final String name;
  final String author;
  final String license;
  final String format;
  final Map<String, int> animations;
  final List<String> warnings;
  final Uint8List previewBytes;

  factory PetPackPreview.fromMap(Map value) {
    final token = value['token'];
    final bytes = value['previewBytes'];
    if (token is! String || token.isEmpty || bytes is! Uint8List) {
      throw const FormatException('角色包预览数据无效');
    }
    final metadata = _packMetadata(value);
    return PetPackPreview(
      token: token,
      name: metadata['name']! as String,
      author: metadata['author']! as String,
      license: metadata['license']! as String,
      format: metadata['format']! as String,
      animations: metadata['animations']! as Map<String, int>,
      warnings: value['warnings'] is List
          ? (value['warnings'] as List).whereType<String>().toList()
          : const [],
      previewBytes: bytes,
    );
  }
}

/// Separate from [PetController] so existing integrations remain compatible.
abstract class PetPackController {
  const PetPackController();

  Future<PetPackPreview?> pickPetPack();
  Future<PetState> confirmPetPack(String token);
  Future<void> cancelPetPack(String token);
  Future<PetState> removePetPack();

  Future<List<PetPackLibraryEntry>> getPetPackLibrary() async => const [];
  Future<PetState> activatePetPack(String token) =>
      Future.error(UnsupportedError('当前接口不支持角色库'));
  Future<void> deletePetPack(String token) =>
      Future.error(UnsupportedError('当前接口不支持角色库'));

  Future<PetPackAnimation> getPetPackPreview(
    String token,
    String action,
    bool facingLeft,
  ) => Future.error(UnsupportedError('当前角色包接口不支持动画预览'));
}

class MethodChannelPetPackController extends PetPackController {
  const MethodChannelPetPackController({
    this.channel = const MethodChannel(_petChannelName),
  });

  final MethodChannel channel;

  @override
  Future<List<PetPackLibraryEntry>> getPetPackLibrary() async {
    final value = await channel.invokeMethod<Object?>('getPetPackLibrary');
    if (value is! List ||
        value.length > 64 ||
        value.any((entry) => entry is! Map)) {
      throw const FormatException('角色库数据无效');
    }
    final entries = value
        .map((entry) => PetPackLibraryEntry.fromMap(entry as Map))
        .toList();
    if (entries.map((entry) => entry.token).toSet().length != entries.length) {
      throw const FormatException('角色库标识重复');
    }
    return entries;
  }

  @override
  Future<PetState> activatePetPack(String token) async => PetState.fromMap(
    await channel.invokeMethod<Object?>('activatePetPack', {'token': token}),
  );

  @override
  Future<void> deletePetPack(String token) =>
      channel.invokeMethod<void>('deletePetPack', {'token': token});

  @override
  Future<PetPackAnimation> getPetPackPreview(
    String token,
    String action,
    bool facingLeft,
  ) async => PetPackAnimation.fromMap(
    await channel.invokeMethod<Object?>('getPetPackPreview', {
      'token': token,
      'action': action,
      'facingLeft': facingLeft,
    }),
  );

  @override
  Future<PetPackPreview?> pickPetPack() async {
    final value = await channel.invokeMethod<Object?>('pickPetPack');
    if (value == null) return null;
    if (value is! Map) throw const FormatException('角色包预览数据无效');
    try {
      return PetPackPreview.fromMap(value);
    } catch (_) {
      final token = value['token'];
      if (token is String && token.isNotEmpty) {
        try {
          await cancelPetPack(token);
        } catch (_) {
          // Preserve the original validation error.
        }
      }
      rethrow;
    }
  }

  @override
  Future<PetState> confirmPetPack(String token) async => PetState.fromMap(
    await channel.invokeMethod<Object?>('confirmPetPack', {'token': token}),
  );

  @override
  Future<void> cancelPetPack(String token) async {
    await channel.invokeMethod<void>('cancelPetPack', {'token': token});
  }

  @override
  Future<PetState> removePetPack() async =>
      PetState.fromMap(await channel.invokeMethod<Object?>('removePetPack'));
}

/// Pet operations used by [PetSettingsScreen]. Implement this interface in
/// tests or when the app needs a different persistence layer.
abstract class PetController {
  const PetController();

  Future<PetState> getPetState();

  Future<bool?> isFloatingPetRunning() async => (await getPetState()).enabled;

  Future<PetState> savePetAppearance({
    Uint8List? imageBytes,
    bool? resetImage,
    required int size,
    required String fit,
    required bool longPressMenu,
    required bool freeMovement,
    int frameRate = 60,
  });

  Future<PetState> interactWithPet(String action);

  Future<bool> startFloatingPet();

  Future<void> stopFloatingPet();
}

/// Optional: controllers predating the built-in renderer stay 2D-only.
abstract interface class Pet3DController {
  Future<PetState> setPet3D(bool enabled);
}

/// The production controller for the native channel. It deliberately does not
/// install a method-call handler: native callbacks are owned by the app shell.
class MethodChannelPetController extends PetController
    implements Pet3DController {
  const MethodChannelPetController({
    this.channel = const MethodChannel(_petChannelName),
  });

  final MethodChannel channel;

  @override
  Future<PetState> getPetState() async {
    return PetState.fromMap(await channel.invokeMethod<Object?>('getPetState'));
  }

  // Resuming the page does not need the pack metadata or preview bytes.
  @override
  Future<bool?> isFloatingPetRunning() =>
      channel.invokeMethod<bool>('isFloatingPetRunning');

  @override
  Future<PetState> setPet3D(bool enabled) async {
    final result = await channel.invokeMethod<Object?>('setPet3D', {
      'enabled': enabled,
    });
    if (result is! Map ||
        result['builtin3d'] is! bool ||
        result['supports3d'] != true) {
      throw const FormatException('Missing 3D renderer state');
    }
    return PetState.fromMap(result);
  }

  @override
  Future<PetState> savePetAppearance({
    Uint8List? imageBytes,
    bool? resetImage,
    required int size,
    required String fit,
    required bool longPressMenu,
    required bool freeMovement,
    int frameRate = 60,
  }) async {
    final args = <String, Object?>{
      'imageBytes': ?imageBytes,
      'resetImage': ?resetImage,
      'size': PetState._clampSize(size),
      'fit': PetState._validFit(fit),
      'longPressMenu': longPressMenu,
      'freeMovement': freeMovement,
      'frameRate': frameRate.clamp(15, 120),
    };
    return PetState.fromMap(
      await channel.invokeMethod<Object?>('savePetAppearance', args),
    );
  }

  @override
  Future<PetState> interactWithPet(String action) async {
    if (action != 'pet' && action != 'feed' && action != 'play') {
      throw ArgumentError.value(action, 'action');
    }
    return PetState.fromMap(
      await channel.invokeMethod<Object?>('interactWithPet', {
        'action': action,
      }),
    );
  }

  @override
  Future<bool> startFloatingPet() async {
    final result = await channel.invokeMethod<Object?>('startFloatingPet');
    return result is bool ? result : false;
  }

  @override
  Future<void> stopFloatingPet() async {
    await channel.invokeMethod<void>('stopFloatingPet');
  }
}

/// Image picker seam for widget tests and alternate gallery implementations.
abstract class PetImagePicker {
  const PetImagePicker();

  Future<XFile?> pickImage();
}

class GalleryPetImagePicker extends PetImagePicker {
  const GalleryPetImagePicker({this.picker});

  final ImagePicker? picker;

  @override
  Future<XFile?> pickImage() =>
      (picker ?? ImagePicker()).pickImage(source: ImageSource.gallery);
}

/// Settings and interaction page for the reusable floating pet.
class PetSettingsScreen extends StatefulWidget {
  const PetSettingsScreen({
    super.key,
    this.controller,
    this.imagePicker,
    this.pickImage,
    this.packController,
  });

  final PetController? controller;
  final PetImagePicker? imagePicker;
  final Future<XFile?> Function()? pickImage;
  final PetPackController? packController;

  @override
  State<PetSettingsScreen> createState() => _PetSettingsScreenState();
}

class _PetSettingsScreenState extends State<PetSettingsScreen>
    with WidgetsBindingObserver {
  final _roomKey = GlobalKey();
  final _previewKey = GlobalKey<PetPreviewStageState>();
  final _yaw = ValueNotifier<double>(0);
  bool _preview3DFailed = false;
  final _libraryKey = GlobalKey();
  final _activityKey = GlobalKey();
  final _learningKey = GlobalKey();
  late final PetController _controller;
  late final PetImagePicker _imagePicker;
  late final PetPackController _packController;
  String? _stagedPackToken;
  Future<PetPackAnimation>? _previewOperation;
  bool _packDialogOpen = false;
  PetState _state = const PetState();
  PetState _savedState = const PetState();
  Uint8List? _pendingImage;
  bool _loading = true;
  bool _busy = false;
  int _overlayRevision = 0;
  String? _notice;
  List<PetPackLibraryEntry> _library = const [];
  String? _libraryError;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? const MethodChannelPetController();
    _imagePicker = widget.imagePicker ?? const GalleryPetImagePicker();
    _packController =
        widget.packController ?? const MethodChannelPetPackController();
    WidgetsBinding.instance.addObserver(this);
    _loadState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final revision = ++_overlayRevision;
    if (state == AppLifecycleState.resumed && !_loading) {
      unawaited(_refreshOverlay(revision));
    }
  }

  Future<void> _refreshOverlay(int revision) async {
    // Permission revocation and the notification's stop action happen outside
    // this page. Only merge the flag if no newer native snapshot has arrived.
    final saved = _savedState;
    final bool enabled;
    try {
      final running = await _controller.isFloatingPetRunning();
      if (running == null) return;
      enabled = running;
    } catch (_) {
      return; // An unavailable channel is not evidence that the service stopped.
    }
    if (!mounted ||
        revision != _overlayRevision ||
        !identical(saved, _savedState) ||
        enabled == _state.enabled) {
      return;
    }
    setState(() => _setOverlayEnabled(enabled));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _packDialogOpen = false;
    _yaw.dispose();
    unawaited(_cancelStagedPack());
    super.dispose();
  }

  Future<void> _cancelPackToken(String token) async {
    await _waitPreview();
    try {
      await _packController.cancelPetPack(token);
    } catch (_) {
      // Cancellation must never replace the active character or escape dispose.
    }
  }

  Future<void> _waitPreview() async {
    try {
      await _previewOperation;
    } catch (_) {
      // An unavailable preview must not prevent stage cleanup or confirmation.
    }
  }

  Future<PetPackAnimation> _loadPackAnimation(
    String token,
    String action,
    bool facingLeft,
  ) {
    if (!mounted || !_packDialogOpen || _stagedPackToken != token) {
      return Future.error(StateError('角色包预览已关闭'));
    }
    final operation = _packController.getPetPackPreview(
      token,
      action,
      facingLeft,
    );
    _previewOperation = operation;
    return operation;
  }

  Future<void> _cancelStagedPack() async {
    final token = _stagedPackToken;
    _stagedPackToken = null;
    if (token != null) await _cancelPackToken(token);
  }

  Future<void> _choosePack() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final preview = await _packController.pickPetPack();
      if (preview == null) return;
      if (!mounted) {
        await _cancelPackToken(preview.token);
        return;
      }
      _stagedPackToken = preview.token;
      _packDialogOpen = true;
      var previewClosed = false;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) =>
            _buildPackDialog(dialogContext, preview, (confirmed) {
              if (previewClosed) return;
              previewClosed = true;
              _packDialogOpen = false;
              Navigator.of(dialogContext).pop(confirmed);
            }),
      );
      _packDialogOpen = false;
      if (!mounted || confirmed != true) {
        await _cancelStagedPack();
        return;
      }
      await _waitPreview();
      if (!mounted || _stagedPackToken != preview.token) return;
      _stagedPackToken = null;
      PetState state;
      try {
        state = await _packController.confirmPetPack(preview.token);
      } on PlatformException catch (error) {
        if (error.code == 'library_full' && mounted) {
          // The native stage is retained while the user reviews the capacity rejection.
          _stagedPackToken = preview.token;
          await showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('角色库已满'),
              content: Text(
                '${error.message ?? '请先删除不需要的素材再导入。'}\n原角色和已保存素材均已保留。',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消本次导入'),
                ),
              ],
            ),
          );
          await _cancelStagedPack();
          return;
        }
        await _cancelPackToken(preview.token);
        rethrow;
      } catch (_) {
        await _cancelPackToken(preview.token);
        rethrow;
      }
      if (!mounted) return;
      _pendingImage = null;
      await _acceptPackState(state, '动画角色包已启用');
    } catch (error) {
      await _cancelStagedPack();
      if (mounted) {
        setState(() => _notice = '角色包导入失败，已保留原角色：$error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removePack() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final state = await _packController.removePetPack();
      if (mounted) await _acceptPackState(state, '已停用角色包，素材仍保存在角色库');
    } catch (error) {
      if (mounted) setState(() => _notice = '移除失败，已保留原角色：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshLibrary() async {
    try {
      final entries = await _packController.getPetPackLibrary();
      if (mounted) {
        setState(() {
          _library = entries;
          _libraryError = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _libraryError = '暂时无法读取角色库：$error');
    }
  }

  Future<void> _activateLibraryEntry(PetPackLibraryEntry entry) async {
    if (_busy || entry.active) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final state = await _packController.activatePetPack(entry.token);
      if (!mounted) return;
      _pendingImage = null;
      await _acceptPackState(state, '已切换为${entry.name}');
    } catch (error) {
      if (mounted) setState(() => _notice = '切换失败，已保留原角色：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteLibraryEntry(PetPackLibraryEntry entry) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      var dialogClosed = false;
      void closeDeleteDialog(BuildContext context, bool value) {
        if (dialogClosed) return;
        dialogClosed = true;
        Navigator.pop(context, value);
      }

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('从角色库删除？'),
          content: Text(
            '将永久删除「${entry.name}」的本地素材。${entry.active ? '当前角色会先停用，恢复静态外观。' : ''}需要再次使用时须重新导入。',
          ),
          actions: [
            TextButton(
              onPressed: () => closeDeleteDialog(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => closeDeleteDialog(context, true),
              child: const Text('删除素材'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      if (entry.active) {
        final state = await _packController.removePetPack();
        if (!mounted) return;
        await _acceptPackState(state, '已停用当前角色');
      }
      await _packController.deletePetPack(entry.token);
      if (!mounted) return;
      await _refreshLibrary();
      if (mounted) setState(() => _notice = '已从角色库删除${entry.name}');
    } catch (error) {
      await _refreshLibrary();
      if (mounted) setState(() => _notice = '删除未完成，素材仍可在角色库查看：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _acceptPackState(PetState saved, String notice) async {
    setState(() {
      _state = saved;
      _savedState = saved;
      _notice = notice;
    });
    try {
      final refreshed = await _controller.getPetState();
      if (mounted) {
        setState(() {
          _state = refreshed;
          _savedState = refreshed;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _notice = '$notice；暂时无法刷新状态');
    }
    await _refreshLibrary();
  }

  Widget _buildPackDialog(
    BuildContext context,
    PetPackPreview preview,
    ValueChanged<bool> close,
  ) {
    String credit(String value) => value.trim().isEmpty ? '未注明' : value;
    return Theme(
      data: settingsTheme(Theme.of(context)),
      child: Builder(
        builder: (dialogContext) => AlertDialog(
          title: const Text('预览动画角色包'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  PetPackAnimationPreview(
                    fallbackBytes: preview.previewBytes,
                    actions: preview.animations,
                    load: (action, facingLeft) =>
                        _loadPackAnimation(preview.token, action, facingLeft),
                  ),
                  const SizedBox(height: 12),
                  const Text('可轻点、双击或拖动角色试试看；确认前不保存互动。'),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Chip(label: Text(_packFormatLabel(preview.format))),
                  ),
                  Text('名称：${preview.name}'),
                  Text('作者：${credit(preview.author)}'),
                  Text('许可：${credit(preview.license)}'),
                  const SizedBox(height: 12),
                  const Text('动作映射'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final action in _petPackActions)
                        Tooltip(
                          message: _petActionLabels[action]!,
                          child: Chip(
                            visualDensity: VisualDensity.compact,
                            avatar: Icon(
                              preview.animations.containsKey(action)
                                  ? Icons.check_circle_outline
                                  : Icons.subdirectory_arrow_right,
                              size: 16,
                            ),
                            label: Text(
                              preview.animations.containsKey(action)
                                  ? '$action：${preview.animations[action]} 帧'
                                  : '$action → idle（缺省）',
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('兼容说明'),
                  Text(
                    preview.format == 'shimeji'
                        ? '已读取静态动作、图片和帧时长，由桌宠行为引擎驱动。动态表达式、桌面窗口交互及 Java 插件不参与运行。'
                        : '按 pet.json 中的动作和帧时长播放；未提供的动作使用待机动画。',
                  ),
                  if (preview.warnings.isEmpty)
                    const Text('未发现其他不支持内容')
                  else
                    for (final warning in preview.warnings) Text('• $warning'),
                  const SizedBox(height: 8),
                  const Text('请核查素材许可；确认后才替换当前角色外观。'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => close(false), child: const Text('取消')),
            FilledButton(
              onPressed: () => close(true),
              child: const Text('确认使用角色包'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _loadState() async {
    try {
      final state = await _controller.getPetState();
      if (!mounted) return;
      setState(() {
        _state = state;
        _savedState = state;
        _loading = false;
      });
      // A resume during the first read could not safely merge a flag yet.
      // Coalesce those resumes, but never query while the page is backgrounded.
      if (_overlayRevision != 0 &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_refreshOverlay(_overlayRevision));
      }
      await _refreshLibrary();
    } on MissingPluginException {
      _finishLoading('预览环境暂未接入宠物原生插件');
    } catch (error) {
      _finishLoading('暂时无法读取宠物设置：$error');
    }
  }

  void _finishLoading(String notice) {
    if (!mounted) return;
    setState(() {
      _loading = false;
      _notice = notice;
    });
  }

  Future<void> _chooseImage() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final file = await (widget.pickImage?.call() ?? _imagePicker.pickImage());
      if (!mounted) return;
      if (file == null) {
        setState(() => _busy = false);
        return;
      }
      final length = await file.length();
      if (!mounted) return;
      if (length > 10 * 1024 * 1024) {
        setState(() {
          _busy = false;
          _notice = '图片不能超过 10 MB，已保留原图片';
        });
        return;
      }
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final validation = _validateImage(file.name, bytes);
      if (validation != null) {
        setState(() {
          _busy = false;
          _notice = validation;
        });
        return;
      }
      setState(() {
        _pendingImage = bytes;
        _busy = false;
        _notice = file.name.toLowerCase().endsWith('.gif')
            ? 'GIF 将导入第一帧，请确认预览'
            : '请确认本地预览后再导入';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = '图片读取失败，已保留原图片：$error';
      });
    }
  }

  String? _validateImage(String name, Uint8List bytes) {
    if (bytes.length > 10 * 1024 * 1024) return '图片不能超过 10 MB，已保留原图片';
    final lower = name.toLowerCase();
    final isPng =
        bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47;
    final isJpeg =
        bytes.length >= 3 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff;
    final isWebp =
        bytes.length >= 12 &&
        String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
        String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP';
    final isGif =
        bytes.length >= 6 &&
        (String.fromCharCodes(bytes.sublist(0, 6)) == 'GIF87a' ||
            String.fromCharCodes(bytes.sublist(0, 6)) == 'GIF89a');
    final extensionAllowed =
        lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif');
    if (!extensionAllowed || !(isPng || isJpeg || isWebp || isGif)) {
      return '只支持 PNG、JPEG、WebP 或 GIF 图片，已保留原图片';
    }
    return null;
  }

  Future<void> _confirmImage() async {
    final image = _pendingImage;
    if (image == null || _busy) return;
    final saved = await _save(imageBytes: image);
    if (!mounted) return;
    if (saved) setState(() => _pendingImage = null);
  }

  Future<void> _resetImage() async {
    if (_busy) return;
    await _save(resetImage: true);
  }

  Future<void> _saveFrameRate(int value) async {
    if (_busy) return;
    setState(() => _state = _state.copyWith(frameRate: value));
    await _save();
  }

  Future<bool> _save({Uint8List? imageBytes, bool? resetImage}) async {
    if (_busy) return false;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final state = await _controller.savePetAppearance(
        imageBytes: imageBytes,
        resetImage: resetImage,
        size: _state.size,
        fit: _state.fit,
        longPressMenu: _state.longPressMenu,
        freeMovement: _state.freeMovement,
        frameRate: _state.frameRate,
      );
      if (!mounted) return false;
      setState(() {
        _state = state;
        _savedState = state;
        _notice = '外观设置已保存';
      });
      if (imageBytes != null || resetImage == true) await _refreshLibrary();
      if (mounted) setState(() => _busy = false);
      return true;
    } on MissingPluginException {
      await _restoreAfterSaveFailure('预览环境暂未接入宠物原生插件');
    } catch (error) {
      await _restoreAfterSaveFailure('保存失败，已恢复已保存的设置：$error');
    }
    return false;
  }

  Future<void> _restoreAfterSaveFailure(String notice) async {
    var restored = _savedState;
    try {
      restored = await _controller.getPetState();
    } catch (_) {
      // Keep the last confirmed settings when the native state is unavailable.
    }
    if (!mounted) return;
    setState(() {
      _state = restored;
      _savedState = restored;
      _busy = false;
      _notice = notice;
    });
  }

  void _saveFailed(String notice) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _notice = notice;
    });
  }

  bool get _defaultRole =>
      _pendingImage == null &&
      _state.usingDefaultImage &&
      _state.petPack == null;

  bool get _canSwitch3D =>
      _defaultRole &&
      _state.supports3d &&
      _controller is Pet3DController &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  bool get _show3D => _canSwitch3D && _state.builtin3d;

  // Both interactions and renderer changes persist independently of the
  // appearance form. Only a real appearance save may commit those edits.
  void _mergePetState(PetState saved) {
    if (saved.enabled != _state.enabled && _notice == _overlayFeedback) {
      _notice = null;
    }
    _savedState = saved;
    _state = saved.copyWith(
      size: _state.size,
      fit: _state.fit,
      longPressMenu: _state.longPressMenu,
      freeMovement: _state.freeMovement,
      frameRate: _state.frameRate,
    );
  }

  Future<void> _setPet3D(bool enabled) async {
    if (_busy || !_canSwitch3D || enabled == _state.builtin3d) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final saved = await (_controller as Pet3DController).setPet3D(enabled);
      if (!mounted) return;
      _yaw.value = 0;
      setState(() {
        _mergePetState(saved);
        _preview3DFailed = false;
        _busy = false;
        if (_show3D != enabled) _notice = '未能切换显示模式，已保留当前角色。';
      });
    } catch (_) {
      _saveFailed('未能确认显示模式，请重新进入宠物小窝查看。');
    }
  }

  Future<void> _interact(String action) async {
    if (_busy || _pendingImage != null) return;
    setState(() => _busy = true);
    try {
      final state = await _controller.interactWithPet(action);
      if (!mounted) return;
      setState(() {
        _mergePetState(state);
        _busy = false;
      });
    } on MissingPluginException {
      _saveFailed('预览环境暂未接入宠物原生插件');
    } catch (error) {
      _saveFailed('互动失败：$error');
    }
  }

  String get _overlayFeedback => _state.enabled ? '桌宠已开启' : '桌宠已关闭';

  void _setOverlayEnabled(bool enabled) {
    _mergePetState(_savedState.copyWith(enabled: enabled));
  }

  Future<void> _toggleFloatingPet(bool enabled) async {
    if (_busy) return;
    ++_overlayRevision;
    setState(() => _busy = true);
    try {
      if (enabled) {
        final started = await _controller.startFloatingPet();
        if (!mounted) return;
        if (!started) {
          _saveFailed('未能开启桌宠，请在权限设置中允许悬浮窗后重试');
          return;
        }
      } else {
        await _controller.stopFloatingPet();
      }
      if (!mounted) return;
      setState(() {
        _setOverlayEnabled(enabled);
        _busy = false;
        _notice = _overlayFeedback;
      });
    } catch (error) {
      _saveFailed('切换桌宠失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: settingsTheme(Theme.of(context)),
      child: Builder(
        builder: (pageContext) {
          return Scaffold(
            appBar: AppBar(title: const Text('宠物小窝')),
            bottomNavigationBar: _notice == null
                ? null
                : SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: _noticeBox(pageContext, _notice!),
                    ),
                  ),
            body: _loading
                ? const Center(child: CircularProgressIndicator())
                : Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: _roomContents(pageContext),
                        ),
                      ),
                    ),
                  ),
          );
        },
      ),
    );
  }

  List<Widget> _roomContents(BuildContext pageContext) {
    final previewBytes = _pendingImage ?? _state.imageBytes;
    return [
      Text(
        '陪它玩一会儿，让它在桌面陪你。',
        style: Theme.of(pageContext).textTheme.bodyMedium?.copyWith(
          color: Theme.of(pageContext).colorScheme.onSurfaceVariant,
        ),
      ),
      const SizedBox(height: 8),
      _sectionLinks(pageContext),
      const SizedBox(height: 12),
      _group(
        pageContext,
        key: _roomKey,
        title: '角色预览',
        icon: Icons.pets_outlined,
        children: [
          if (_canSwitch3D) ...[
            _buildModeControl(pageContext),
            const SizedBox(height: 10),
          ],
          _buildPreview(pageContext, previewBytes),
          if (_show3D && !_preview3DFailed) _buildRotation(pageContext),
          if (_show3D && _preview3DFailed)
            const Text('3D 预览暂不可用，已显示 2D 预览。', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          Text(
            _show3D
                ? '大肥鱼 · 3D 测试'
                : _pendingImage != null
                ? '待确认的新外观'
                : _state.petPack?['name'] as String? ??
                      (_state.usingDefaultImage
                          ? (_state.builtinMotion
                                ? 'DeepSeek 大肥鱼 · 灵动版'
                                : 'DeepSeek 大肥鱼')
                          : '自定义图片'),
            textAlign: TextAlign.center,
            style: Theme.of(pageContext).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text(
                  _show3D && !_preview3DFailed
                      ? '立体模型'
                      : _pendingImage != null
                      ? '待确认图片'
                      : _state.petPack == null
                      ? (_state.usingDefaultImage
                            ? (_state.builtinMotion ? '灵动逐帧' : '内置三视图')
                            : '静态外观')
                      : _packFormatLabel(_state.petPack?['format']),
                ),
              ),
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text(_state.enabled ? '桌宠已开启' : '桌宠未开启'),
              ),
            ],
          ),
          if (_defaultRole &&
              _state.builtinMotion &&
              (!_show3D || _preview3DFailed)) ...[
            const SizedBox(height: 4),
            Text(
              '社区二创动作素材：PC2005-cloud/dsh-pet · CC BY-NC-SA 4.0（非商业使用）',
              textAlign: TextAlign.center,
              style: Theme.of(pageContext).textTheme.bodySmall?.copyWith(
                color: Theme.of(pageContext).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('显示悬浮桌宠'),
            subtitle: const Text('使用当前角色在其他应用上方活动'),
            value: _state.enabled,
            onChanged: _busy ? null : _toggleFloatingPet,
          ),
          Text(
            _pendingImage == null
                ? '预览里轻点摸摸 · 双击玩耍 · 拖动后会回到中间'
                : '这是本地试用，确认前不会替换角色或记录互动',
            textAlign: TextAlign.center,
            style: Theme.of(pageContext).textTheme.bodySmall,
          ),
          if (_pendingImage == null) ...[
            const SizedBox(height: 12),
            _companionActions(pageContext),
          ],
          const SizedBox(height: 16),
          _responsiveActions(
            pageContext,
            _pendingImage != null
                ? [
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() => _pendingImage = null),
                      child: const Text('取消导入'),
                    ),
                    FilledButton(
                      onPressed: _busy ? null : _confirmImage,
                      child: const Text('确认导入'),
                    ),
                  ]
                : [
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _chooseImage,
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('导入图片'),
                    ),
                    OutlinedButton(
                      onPressed: _busy ? null : _resetImage,
                      child: const Text('恢复默认'),
                    ),
                  ],
          ),
          const SizedBox(height: 12),
          Text(
            '单张图片不超过 10 MB，GIF 仅取第一帧。想使用完整动作，请在下方导入角色包。',
            style: Theme.of(pageContext).textTheme.bodySmall,
          ),
        ],
      ),
      const SizedBox(height: 16),
      _group(
        pageContext,
        key: _libraryKey,
        title: '动画角色包',
        icon: Icons.animation_outlined,
        children: [
          Text(
            _show3D
                ? '当前使用内置大肥鱼 · 3D 测试'
                : _state.petPack == null
                ? (_state.usingDefaultImage
                      ? (_state.builtinMotion
                            ? '当前使用内置 DeepSeek 大肥鱼 · 灵动版'
                            : '当前使用内置 DeepSeek 大肥鱼')
                      : '当前使用静态外观')
                : '当前角色包：${_state.petPack!['name']}',
          ),
          const SizedBox(height: 8),
          const Text(
            '支持 Shimeji、Dragonbone、大肥鱼三视图和 Codex v2 精灵图 ZIP。选取素材 → 检查动作 → 确认使用，素材保留到角色库。',
          ),
          if (_state.petPack != null) ...[
            const SizedBox(height: 10),
            _buildActionSummary(pageContext),
          ],
          const SizedBox(height: 12),
          _responsiveActions(pageContext, [
            FilledButton.icon(
              onPressed: _busy ? null : _choosePack,
              icon: const Icon(Icons.folder_zip_outlined),
              label: const Text('导入 ZIP 角色包'),
            ),
            if (_state.petPack != null)
              TextButton(
                onPressed: _busy ? null : _removePack,
                child: const Text('停用当前角色，保留素材'),
              ),
          ]),
          const SizedBox(height: 8),
          const Text('Shimeji 导入静态动作与帧时长；动态表达式和桌面窗口行为暂不兼容。切换素材保留人格、记忆和互动计数。'),
          const SizedBox(height: 16),
          Text(
            '已保存的角色（${_library.length}/12）',
            style: Theme.of(pageContext).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          const Text(
            '导入的图片和角色包会保存在此，随时切换。最多 12 个素材，累计 128 MiB，每包 24 MiB；满后请单独删除。',
          ),
          if (_libraryError != null) ...[
            Text(_libraryError!),
            TextButton(
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      try {
                        await _refreshLibrary();
                      } finally {
                        if (mounted) {
                          setState(() => _busy = false);
                        }
                      }
                    },
              child: const Text('重新读取角色库'),
            ),
          ],
          if (_library.isEmpty && _libraryError == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('尚未保存素材，导入确认后会出现在这里'),
            ),
          for (final entry in _library) ...[
            const Divider(),
            Text(
              entry.name,
              key: ValueKey('library-name-${entry.token}'),
              style: Theme.of(pageContext).textTheme.titleSmall,
            ),
            Text(
              '来源：${_packFormatLabel(entry.format)}${entry.author.trim().isEmpty ? '' : ' · ${entry.author}'}',
            ),
            if (entry.active)
              const Text('当前使用', style: TextStyle(fontWeight: FontWeight.bold)),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  key: ValueKey('library-use-${entry.token}'),
                  onPressed: _busy || entry.active
                      ? null
                      : () => _activateLibraryEntry(entry),
                  child: const Text('切换到此角色'),
                ),
                TextButton(
                  key: ValueKey('library-delete-${entry.token}'),
                  onPressed: _busy ? null : () => _deleteLibraryEntry(entry),
                  child: const Text('删除'),
                ),
              ],
            ),
          ],
        ],
      ),
      const SizedBox(height: 16),
      _group(
        pageContext,
        key: _activityKey,
        title: '大小与显示',
        icon: Icons.photo_size_select_large_outlined,
        children: [
          _valueHeading(pageContext, '大小：${_state.size}', '${_state.size}'),
          Slider(
            min: 48,
            max: 128,
            divisions: 80,
            value: _state.size.toDouble(),
            label: '${_state.size}',
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    _state = _state.copyWith(size: value.round());
                  }),
          ),
          const SizedBox(height: 4),
          _buildFitControl(pageContext),
        ],
      ),
      const SizedBox(height: 16),
      _group(
        pageContext,
        title: '自由活动与刷新率',
        icon: Icons.speed_outlined,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('自由活动'),
            subtitle: const Text('Shimeji 模式：在屏幕内走动、跳跃、贴边攀爬和短暂飞行；关闭后仍可拖动互动'),
            value: _state.freeMovement,
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    _state = _state.copyWith(freeMovement: value);
                  }),
          ),
          _valueHeading(
            pageContext,
            '运动刷新率：${_state.frameRate} Hz',
            '${_state.frameRate}',
          ),
          Slider(
            key: const ValueKey('pet-frame-rate'),
            min: 15,
            max: 120,
            divisions: 105,
            value: _state.frameRate.toDouble(),
            label: '${_state.frameRate} Hz',
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    _state = _state.copyWith(frameRate: value.round());
                  }),
            onChangeEnd: _busy
                ? null
                : (value) => _saveFrameRate(value.round()),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final rate in const [30, 60, 90, 120])
                ChoiceChip(
                  label: Text('$rate Hz'),
                  selected: _state.frameRate == rate,
                  onSelected: _busy ? null : (_) => _saveFrameRate(rate),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '可自定义 15–120 Hz，松手或点选后自动保存。目标帧率受屏幕刷新率和系统性能限制，高 Hz 会增加耗电。'
            '这是运动刷新率；角色包仍按每帧时长播放，不会加速。',
            style: Theme.of(pageContext).textTheme.bodySmall,
          ),
        ],
      ),
      const SizedBox(height: 16),
      _group(
        pageContext,
        title: '长按菜单设置',
        icon: Icons.touch_app_outlined,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('长按菜单'),
            subtitle: const Text('默认关闭，开启后长按桌宠显示菜单'),
            value: _state.longPressMenu,
            onChanged: _busy
                ? null
                : (value) => setState(() {
                    _state = _state.copyWith(longPressMenu: value);
                  }),
          ),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: const Text('保存外观设置'),
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      PetLearningCard(key: _learningKey, refreshToken: _savedState),
    ];
  }

  Widget _sectionLinks(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final (key, icon, label) in [
        (_roomKey, Icons.pets_outlined, '陪伴'),
        (_libraryKey, Icons.collections_outlined, '角色库'),
        (_activityKey, Icons.tune_rounded, '活动设置'),
        (_learningKey, Icons.psychology_outlined, '动作偏好'),
      ])
        ActionChip(
          avatar: Icon(icon, size: 18),
          label: Text(label),
          onPressed: () {
            final section = key.currentContext;
            if (section == null) return;
            unawaited(
              Scrollable.ensureVisible(
                section,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
              ),
            );
          },
        ),
    ],
  );

  Widget _companionActions(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final (action, icon, label) in const [
                  ('pet', Icons.favorite_outline, '摸摸'),
                  ('feed', Icons.restaurant_outlined, '喂食'),
                  ('play', Icons.toys_outlined, '玩耍'),
                ])
                  FilledButton.tonalIcon(
                    onPressed: _busy
                        ? null
                        : () {
                            _previewKey.currentState?.react(action);
                            unawaited(_interact(action));
                          },
                    icon: Icon(icon, size: 18),
                    label: Text(label),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '摸摸 ${_state.petCount} 次 · 喂食 ${_state.feedCount} 次',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSecondaryContainer,
              ),
            ),
            if (_state.message.isNotEmpty) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  _state.message,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSecondaryContainer,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _group(
    BuildContext context, {
    Key? key,
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Card.outlined(
      key: key,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.primaryContainer,
                  ),
                  child: Icon(icon, size: 19, color: colors.onPrimaryContainer),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _buildActionSummary(BuildContext context) {
    final animations = _packAnimations(_state.petPack?['animations']);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final action in animations.keys)
          Chip(
            visualDensity: VisualDensity.compact,
            avatar: const Icon(Icons.animation, size: 16),
            label: Text('${_petActionLabels[action]} ${animations[action]} 帧'),
          ),
      ],
    );
  }

  Widget _responsiveActions(BuildContext context, List<Widget> actions) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 420) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var index = 0; index < actions.length; index++) ...[
                SizedBox(width: double.infinity, child: actions[index]),
                if (index < actions.length - 1) const SizedBox(height: 8),
              ],
            ],
          );
        }
        return Wrap(spacing: 8, runSpacing: 8, children: actions);
      },
    );
  }

  Widget _valueHeading(BuildContext context, String title, String badge) {
    return Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(badge, style: Theme.of(context).textTheme.labelLarge),
        ),
      ],
    );
  }

  Widget _buildFitControl(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        void choose(String fit) => setState(() {
          _state = _state.copyWith(fit: fit);
        });
        if (constraints.maxWidth < 380) {
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('完整显示'),
                selected: _state.fit == 'contain',
                onSelected: _busy ? null : (_) => choose('contain'),
              ),
              ChoiceChip(
                label: const Text('填满裁切'),
                selected: _state.fit == 'cover',
                onSelected: _busy ? null : (_) => choose('cover'),
              ),
            ],
          );
        }
        return SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'contain', label: Text('完整显示')),
            ButtonSegment(value: 'cover', label: Text('填满裁切')),
          ],
          selected: {_state.fit},
          onSelectionChanged: _busy
              ? null
              : (selection) => choose(selection.first),
        );
      },
    );
  }

  Widget _noticeBox(BuildContext context, String notice) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Text(
        notice,
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }

  Widget _buildModeControl(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact =
          constraints.maxWidth < 240 ||
          MediaQuery.textScalerOf(context).scale(14) > 18;
      return SegmentedButton<bool>(
        key: const ValueKey('pet-render-mode'),
        expandedInsets: EdgeInsets.zero,
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
            value: false,
            icon: compact ? null : const Icon(Icons.photo_outlined),
            label: const Text('2D'),
          ),
          ButtonSegment(
            value: true,
            icon: compact ? null : const Icon(Icons.view_in_ar_rounded),
            label: const Text('3D 测试'),
          ),
        ],
        selected: {_show3D},
        onSelectionChanged: _busy ? null : (values) => _setPet3D(values.single),
      );
    },
  );

  Widget _buildRotation(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: _yaw,
    builder: (context, yaw, _) => Column(
      children: [
        const SizedBox(height: 6),
        Row(
          children: [
            Icon(
              Icons.rotate_90_degrees_ccw_rounded,
              size: 18,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '预览角度  ${yaw.round()}°',
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
            TextButton(
              onPressed: yaw == 0 ? null : () => _yaw.value = 0,
              child: const Text('回正'),
            ),
          ],
        ),
        Slider(
          key: const ValueKey('pet-3d-yaw'),
          min: -180,
          max: 180,
          value: yaw,
          semanticFormatterCallback: (value) => '预览角度 ${value.round()} 度',
          onChanged: (value) => _yaw.value = value,
        ),
      ],
    ),
  );

  Widget _buildPreview(BuildContext context, Uint8List? bytes) {
    final colors = Theme.of(context).colorScheme;
    // Android includes fallback bytes even when the selected role is built-in.
    final defaultRole = _defaultRole;
    final builtin = defaultRole && _state.builtinMotion;
    final image = bytes == null || defaultRole
        ? Image.asset(
            defaultRole
                ? 'assets/pets/dafeiyu/shown-front.webp'
                : _defaultPetAsset,
            fit: _imageFit,
            excludeFromSemantics: true,
            errorBuilder: _fallbackImage,
          )
        : TickerMode(
            // Single-image import uses the first frame, including GIF/WebP.
            enabled: false,
            child: Image(
              image: ResizeImage(
                MemoryImage(bytes),
                width: 512,
                height: 512,
                policy: ResizeImagePolicy.fit,
                allowUpscaling: false,
              ),
              fit: _imageFit,
              excludeFromSemantics: true,
              errorBuilder: _fallbackImage,
            ),
          );
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [colors.primaryContainer, colors.surfaceContainerLow],
          ),
        ),
        child: CustomPaint(
          painter: _PetRoomBackdrop(colors.onPrimaryContainer),
          child: PetPreviewStage(
            key: _previewKey,
            character: (
              _pendingImage,
              _state.petPack?['token'],
              _state.usingDefaultImage,
              _state.builtinMotion,
              _show3D,
            ),
            height: _show3D ? 220 : 176,
            spriteSize: _state.size.toDouble() + (_show3D ? 76 : 32),
            onAction: _busy
                ? null
                : (action) {
                    if (_pendingImage == null) unawaited(_interact(action));
                  },
            sprite: (context, cue) {
              final fallback = builtin
                  ? PetBuiltinPreview(cue: cue, fit: _imageFit, fallback: image)
                  : image;
              return ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: _show3D && !_preview3DFailed
                    ? ValueListenableBuilder<double>(
                        valueListenable: _yaw,
                        builder: (_, yaw, _) => Pet3DPreview(
                          yaw: yaw,
                          cue: cue,
                          fallback: image,
                          onUnavailable: () =>
                              setState(() => _preview3DFailed = true),
                        ),
                      )
                    : fallback,
              );
            },
          ),
        ),
      ),
    );
  }

  BoxFit get _imageFit => _state.fit == 'cover' ? BoxFit.cover : BoxFit.contain;

  Widget _fallbackImage(
    BuildContext context,
    Object error,
    StackTrace? stack,
  ) => const Center(child: Icon(Icons.pets, size: 56));
}

class _PetRoomBackdrop extends CustomPainter {
  const _PetRoomBackdrop(this.accent);

  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = Offset(size.width / 2, size.height * .49);
    final radius = size.shortestSide * .38;
    final paint = Paint()..color = accent.withValues(alpha: .06);
    canvas.drawCircle(middle, radius, paint);
    paint
      ..color = accent.withValues(alpha: .14)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawCircle(middle, radius + 10, paint);
    for (final (x, y, r) in const [
      (.15, .70, 5.0),
      (.22, .36, 8.0),
      (.78, .25, 5.0),
      (.85, .57, 10.0),
    ]) {
      canvas.drawCircle(Offset(size.width * x, size.height * y), r, paint);
    }
  }

  @override
  bool shouldRepaint(_PetRoomBackdrop oldDelegate) =>
      accent != oldDelegate.accent;
}
