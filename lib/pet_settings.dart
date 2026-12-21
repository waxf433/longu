import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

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
    this.petCount = 0,
    this.feedCount = 0,
    this.message = '',
  });

  final bool enabled;
  final Uint8List? imageBytes;
  final int size;
  final String fit;
  final bool longPressMenu;
  final bool freeMovement;
  final int petCount;
  final int feedCount;
  final String message;

  PetState copyWith({
    bool? enabled,
    Uint8List? imageBytes,
    bool clearImage = false,
    int? size,
    String? fit,
    bool? longPressMenu,
    bool? freeMovement,
    int? petCount,
    int? feedCount,
    String? message,
  }) {
    return PetState(
      enabled: enabled ?? this.enabled,
      imageBytes: clearImage ? null : (imageBytes ?? this.imageBytes),
      size: _clampSize(size ?? this.size),
      fit: _validFit(fit ?? this.fit),
      longPressMenu: longPressMenu ?? this.longPressMenu,
      freeMovement: freeMovement ?? this.freeMovement,
      petCount: (petCount ?? this.petCount).clamp(0, 1 << 31),
      feedCount: (feedCount ?? this.feedCount).clamp(0, 1 << 31),
      message: message ?? this.message,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
    'enabled': enabled,
    'imageBytes': imageBytes,
    'size': size,
    'fit': fit,
    'longPressMenu': longPressMenu,
    'freeMovement': freeMovement,
    'petCount': petCount,
    'feedCount': feedCount,
    'message': message,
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
      petCount: _nonNegative(rawPetCount is num ? rawPetCount.toInt() : 0),
      feedCount: _nonNegative(rawFeedCount is num ? rawFeedCount.toInt() : 0),
      message: value['message'] is String ? value['message'] as String : '',
    );
  }

  static int _clampSize(int value) => value.clamp(48, 128);
  static int _nonNegative(int value) => value < 0 ? 0 : value;
  static String _validFit(String value) =>
      value == 'cover' ? 'cover' : 'contain';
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
  }) async {
    final args = <String, Object?>{
      'imageBytes': ?imageBytes,
      'resetImage': ?resetImage,
      'size': PetState._clampSize(size),
      'fit': PetState._validFit(fit),
      'longPressMenu': longPressMenu,
      'freeMovement': freeMovement,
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
  });

  final PetController? controller;
  final PetImagePicker? imagePicker;
  final Future<XFile?> Function()? pickImage;

  @override
  State<PetSettingsScreen> createState() => _PetSettingsScreenState();
}

class _PetSettingsScreenState extends State<PetSettingsScreen> {
  late final PetController _controller;
  late final PetImagePicker _imagePicker;
  PetState _state = const PetState();
  Uint8List? _pendingImage;
  bool _loading = true;
  bool _busy = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? const MethodChannelPetController();
    _imagePicker = widget.imagePicker ?? const GalleryPetImagePicker();
    _loadState();
  }

  Future<void> _loadState() async {
    try {
      final state = await _controller.getPetState();
      if (!mounted) return;
      setState(() {
        _state = state;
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
      );
      if (!mounted) return false;
      setState(() {
        _state = state;
        _busy = false;
        _notice = '外观设置已保存';
      });
      return true;
    } on MissingPluginException {
      _saveFailed('预览环境暂未接入宠物原生插件');
    } catch (error) {
      _saveFailed('保存失败，已保留原图片：$error');
    }
    return false;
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
        _busy = false;
      });
    } on MissingPluginException {
      _saveFailed('预览环境暂未接入宠物原生插件');
    } catch (error) {
      _saveFailed('互动失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final previewBytes = _pendingImage ?? _state.imageBytes;
    return Scaffold(
      appBar: AppBar(title: const Text('桌宠设置')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                _buildPreview(previewBytes),
                const SizedBox(height: 12),
                Text(
                  '拖动移动 · 单击互动 · 双击玩耍 · 菜单需开启后长按',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                if (_pendingImage != null) ...[
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() => _pendingImage = null),
                          child: const Text('取消导入'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: _busy ? null : _confirmImage,
                          child: const Text('确认导入'),
                        ),
                      ),
                    ],
                  ),
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _chooseImage,
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('导入图片'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _busy ? null : _resetImage,
                          child: const Text('恢复默认'),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  '仅使用你选取的图片（不超过 10 MB）；GIF 仅导入单帧。恢复默认只清除自定义图片，不影响人格与记忆。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                Text(
                  '大小：${_state.size}',
                  style: Theme.of(context).textTheme.titleMedium,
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
                          _state = _state.copyWith(size: value.round());
                        }),
                ),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'contain', label: Text('完整显示')),
                    ButtonSegment(value: 'cover', label: Text('填满裁切')),
                  ],
                  selected: {_state.fit},
                  onSelectionChanged: _busy
                      ? null
                      : (selection) => setState(() {
                          _state = _state.copyWith(fit: selection.first);
                        }),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('自由活动'),
                  subtitle: const Text('在屏幕内走动、跳跃和短暂飞行；关闭后仍可拖动互动'),
                  value: _state.freeMovement,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() {
                          _state = _state.copyWith(freeMovement: value);
                        }),
                ),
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
                FilledButton(
                  onPressed: _busy ? null : _save,
                  child: const Text('保存外观设置'),
                ),
                const SizedBox(height: 16),
                Text('互动', style: Theme.of(context).textTheme.titleMedium),
                Wrap(
                  spacing: 8,
                  children: [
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
                  ],
                ),
                Text('摸摸 ${_state.petCount} 次 · 喂食 ${_state.feedCount} 次'),
                if (_state.message.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    _state.message,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ],
                if (_notice != null) ...[
                  const SizedBox(height: 12),
                  Text(_notice!, style: Theme.of(context).textTheme.bodySmall),
                ],
              ],
            ),
    );
  }

  Widget _buildPreview(Uint8List? bytes) {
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
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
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
