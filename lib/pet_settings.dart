import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'pet_pack_animation.dart';
import 'settings_ui.dart';

const _petChannelName = 'com.longu.ll/pet';
const _defaultPetAsset = 'assets/images/dragonbone_icon.jpg';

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
};

String _packFormatLabel(Object? format) =>
    format == 'shimeji' ? 'Shimeji 角色包' : 'Dragonbone 角色包';

Map<String, int> _packAnimations(Object? value) => <String, int>{
  if (value is Map)
    for (final action in _petPackActions)
      if (value[action] is int && (value[action] as int) > 0)
        action: value[action] as int,
};

Map<String, Object?> _packMetadata(Map value) => <String, Object?>{
  'name': value['name'] is String ? value['name'] as String : '未命名角色包',
  'author': value['author'] is String ? value['author'] as String : '',
  'license': value['license'] is String ? value['license'] as String : '',
  'format': value['format'] == 'shimeji' ? 'shimeji' : 'dragonbone',
  'animations': _packAnimations(value['animations']),
};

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

/// The production controller for the native channel. It deliberately does not
/// install a method-call handler: native callbacks are owned by the app shell.
class MethodChannelPetController extends PetController {
  const MethodChannelPetController({
    this.channel = const MethodChannel(_petChannelName),
  });

  final MethodChannel channel;

  @override
  Future<PetState> getPetState() async {
    return PetState.fromMap(await channel.invokeMethod<Object?>('getPetState'));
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

class _PetSettingsScreenState extends State<PetSettingsScreen> {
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
  String? _notice;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? const MethodChannelPetController();
    _imagePicker = widget.imagePicker ?? const GalleryPetImagePicker();
    _packController =
        widget.packController ?? const MethodChannelPetPackController();
    _loadState();
  }

  @override
  void dispose() {
    _packDialogOpen = false;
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
      if (mounted) await _acceptPackState(state, '已移除角色包，恢复静态外观');
    } catch (error) {
      if (mounted) setState(() => _notice = '移除失败，已保留原角色：$error');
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
        _busy = false;
        _notice = '外观设置已保存';
      });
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

  Future<void> _interact(String action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final state = await _controller.interactWithPet(action);
      if (!mounted) return;
      setState(() {
        _state = state;
        _savedState = state;
        _busy = false;
      });
    } on MissingPluginException {
      _saveFailed('预览环境暂未接入宠物原生插件');
    } catch (error) {
      _saveFailed('互动失败：$error');
    }
  }

  Future<void> _toggleFloatingPet(bool enabled) async {
    if (_busy) return;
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
        _state = _state.copyWith(enabled: enabled);
        _savedState = _savedState.copyWith(enabled: enabled);
        _busy = false;
        _notice = enabled ? '桌宠已开启' : '桌宠已关闭';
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
          final previewBytes = _pendingImage ?? _state.imageBytes;
          return Scaffold(
            appBar: AppBar(title: const Text('桌宠设置')),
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
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                      _group(
                        pageContext,
                        title: '角色预览',
                        icon: Icons.pets_outlined,
                        children: [
                          _buildPreview(pageContext, previewBytes),
                          const SizedBox(height: 12),
                          Text(
                            _pendingImage != null
                                ? '待确认的新外观'
                                : _state.petPack?['name'] as String? ?? '龙骨',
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
                                  _state.petPack == null
                                      ? '静态外观'
                                      : _packFormatLabel(
                                          _state.petPack?['format'],
                                        ),
                                ),
                              ),
                              Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text(_state.enabled ? '桌宠已开启' : '桌宠未开启'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('显示悬浮桌宠'),
                            subtitle: const Text('使用当前角色在其他应用上方活动'),
                            value: _state.enabled,
                            onChanged: _busy ? null : _toggleFloatingPet,
                          ),
                          Text(
                            '桌面上拖动移动 · 单击互动 · 双击玩耍',
                            textAlign: TextAlign.center,
                            style: Theme.of(pageContext).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 16),
                          _responsiveActions(
                            pageContext,
                            _pendingImage != null
                                ? [
                                    OutlinedButton(
                                      onPressed: _busy
                                          ? null
                                          : () => setState(
                                              () => _pendingImage = null,
                                            ),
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
                                      icon: const Icon(
                                        Icons.photo_library_outlined,
                                      ),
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
                        title: '动画角色包',
                        icon: Icons.animation_outlined,
                        children: [
                          Text(
                            _state.petPack == null
                                ? '当前使用静态外观'
                                : '当前角色包：${_state.petPack!['name']}',
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            '支持 Shimeji ZIP（conf/actions.xml + img 图片）和 Dragonbone ZIP（pet.json）。选取素材 → 检查动作 → 确认使用。',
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
                                child: const Text('移除角色包，恢复静态外观'),
                              ),
                          ]),
                          const SizedBox(height: 8),
                          const Text(
                            'Shimeji 导入静态动作与帧时长；动态表达式和桌面窗口行为暂不兼容。切换素材保留人格、记忆和互动计数。',
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      _group(
                        pageContext,
                        title: '大小与显示',
                        icon: Icons.photo_size_select_large_outlined,
                        children: [
                          _valueHeading(
                            pageContext,
                            '大小：${_state.size}',
                            '${_state.size}',
                          ),
                          Slider(
                            min: 48,
                            max: 128,
                            divisions: 80,
                            value: _state.size.toDouble(),
                            label: '${_state.size}',
                            onChanged: _busy
                                ? null
                                : (value) => setState(() {
                                    _state = _state.copyWith(
                                      size: value.round(),
                                    );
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
                            subtitle: const Text(
                              'Shimeji 模式：在屏幕内走动、跳跃、贴边攀爬和短暂飞行；关闭后仍可拖动互动',
                            ),
                            value: _state.freeMovement,
                            onChanged: _busy
                                ? null
                                : (value) => setState(() {
                                    _state = _state.copyWith(
                                      freeMovement: value,
                                    );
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
                                    _state = _state.copyWith(
                                      frameRate: value.round(),
                                    );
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
                                  onSelected: _busy
                                      ? null
                                      : (_) => _saveFrameRate(rate),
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
                                    _state = _state.copyWith(
                                      longPressMenu: value,
                                    );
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
                      _group(
                        pageContext,
                        title: '互动',
                        icon: Icons.favorite_border,
                        children: [
                          _responsiveActions(pageContext, [
                            OutlinedButton(
                              onPressed: _busy ? null : () => _interact('pet'),
                              child: const Text('摸摸'),
                            ),
                            OutlinedButton(
                              onPressed: _busy ? null : () => _interact('feed'),
                              child: const Text('喂食'),
                            ),
                            OutlinedButton(
                              onPressed: _busy ? null : () => _interact('play'),
                              child: const Text('玩耍'),
                            ),
                          ]),
                          const SizedBox(height: 8),
                          Text(
                            '摸摸 ${_state.petCount} 次 · 喂食 ${_state.feedCount} 次',
                          ),
                          if (_state.message.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              _state.message,
                              style: Theme.of(pageContext).textTheme.bodyLarge,
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
          );
        },
      ),
    );
  }

  Widget _group(
    BuildContext context, {
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Card(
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
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Icon(icon, size: 19, color: colors.primary),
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

  Widget _buildPreview(BuildContext context, Uint8List? bytes) {
    final image = bytes == null
        ? Image.asset(
            _defaultPetAsset,
            fit: _imageFit,
            cacheWidth: 512,
            cacheHeight: 512,
            errorBuilder: _fallbackImage,
          )
        : Image.memory(
            bytes,
            fit: _imageFit,
            cacheWidth: 512,
            cacheHeight: 512,
            errorBuilder: _fallbackImage,
          );
    return GestureDetector(
      onTap: _busy ? null : () => _interact('pet'),
      onDoubleTap: _busy ? null : () => _interact('play'),
      child: Container(
        height: 180,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Theme.of(context).colorScheme.primaryContainer,
              Theme.of(context).colorScheme.surfaceContainerLow,
            ],
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SizedBox.square(
            dimension: _state.size.toDouble() + 32,
            child: image,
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
