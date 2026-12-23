import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'root_settings.dart';
import 'settings_ui.dart';

/// System permission changes are requested here only after an explicit tap.
class PermissionSettingsScreen extends StatefulWidget {
  const PermissionSettingsScreen({super.key});

  @override
  State<PermissionSettingsScreen> createState() =>
      _PermissionSettingsScreenState();
}

class _PermissionSettingsScreenState extends State<PermissionSettingsScreen>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('com.longu.ll/pet');
  bool? _overlayAllowed;
  bool _checking = false;
  bool _opening = false;
  bool _available = true;
  String? _notice;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    setState(() => _checking = true);
    try {
      final allowed = await _channel.invokeMethod<bool>('canDrawOverlays');
      if (!mounted || generation != _generation) return;
      setState(() {
        _overlayAllowed = allowed;
        _available = true;
        _notice = allowed == null ? '暂时无法读取权限状态，请刷新重试。' : null;
      });
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || generation != _generation) return;
      if (allowed == true && (prefs.getBool('pet.autoShow') ?? true)) {
        try {
          final state = await _channel.invokeMapMethod<dynamic, dynamic>(
            'getPetState',
          );
          if (!mounted || generation != _generation) return;
          if (state?['manuallyClosed'] == true) {
            await prefs.setBool('pet.autoShow', false);
            return;
          }
          if (state?['enabled'] == true) return;
          final started = await _channel.invokeMethod<bool>('startFloatingPet');
          if (started != true && mounted && generation == _generation) {
            setState(() => _notice = '权限已开启，但桌宠暂时未能显示，请返回主页重试。');
          }
        } catch (_) {
          if (mounted && generation == _generation) {
            setState(() => _notice = '权限已开启，但桌宠暂时未能显示，请返回主页重试。');
          }
        }
      }
    } on MissingPluginException {
      if (!mounted || generation != _generation) return;
      setState(() {
        _overlayAllowed = null;
        _available = false;
        _notice = '权限管理需要在 Android 应用中使用。';
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _overlayAllowed = null;
        _notice = '暂时无法读取权限状态，请刷新重试。';
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _checking = false);
      }
    }
  }

  Future<void> _openOverlay() async {
    if (_opening || _checking || !_available) return;
    setState(() {
      _opening = true;
      _notice = null;
    });
    try {
      await _channel.invokeMethod<void>('openOverlayPermission');
      // Opening the system page does not establish a grant. Read it again.
      if (mounted) await _refresh();
    } on MissingPluginException {
      if (mounted) {
        setState(() {
          _available = false;
          _notice = '权限管理需要在 Android 应用中使用。';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _notice = '无法打开授权页，请在系统应用设置中管理龙骨的悬浮窗权限。');
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  void dispose() {
    ++_generation;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SettingsPageFrame(
    title: '权限管理',
    children: [
      SettingsGroup(
        title: '悬浮窗',
        icon: Icons.picture_in_picture_alt_rounded,
        children: [
          Text(
            '允许龙骨显示在其他应用上层。桌宠默认开启，授权后自动显示；在主页手动关闭后会记住选择。',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Chip(
                avatar: Icon(
                  _overlayAllowed == true
                      ? Icons.check_circle_outline_rounded
                      : Icons.info_outline_rounded,
                  size: 18,
                ),
                label: Text(
                  _checking
                      ? '正在检查'
                      : _overlayAllowed == true
                      ? '已授权'
                      : _overlayAllowed == false
                      ? '未授权'
                      : '状态不可用',
                ),
              ),
              TextButton.icon(
                onPressed: _checking || _opening ? null : _refresh,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('刷新状态'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _checking || _opening || !_available
                ? null
                : _openOverlay,
            icon: const Icon(Icons.open_in_new_rounded),
            label: Text(
              _opening
                  ? '正在打开…'
                  : _overlayAllowed == true
                  ? '管理悬浮窗权限'
                  : '开启悬浮窗权限',
            ),
          ),
          if (_notice != null) ...[
            const SizedBox(height: 12),
            Text(_notice!, style: Theme.of(context).textTheme.bodySmall),
          ],
        ],
      ),
      const SizedBox(height: 16),
      SettingsGroup(
        title: 'Root / Sui',
        icon: Icons.shield_outlined,
        children: [
          Text(
            'Root 环境检查与 Sui/Shizuku 授权在打开的页面中按需手动发起，不会在后台请求。',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const ValueKey('permission-root-sui-entry'),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => const RootSettingsScreen(),
              ),
            ),
            icon: const Icon(Icons.shield_outlined),
            label: const Text('管理 Root / Sui'),
          ),
        ],
      ),
      const SizedBox(height: 16),
      const SettingsGroup(
        title: '按功能使用',
        icon: Icons.touch_app_outlined,
        children: [
          Text('图片与角色包'),
          SizedBox(height: 6),
          Text('导入时使用系统选择器，只访问你选中的文件，无需开启全部存储或相册访问。'),
          SizedBox(height: 16),
          Text('语音输入与朗读'),
          SizedBox(height: 6),
          Text('手动语音输入由系统识别服务处理，其权限由该服务管理；龙骨不直接申请麦克风权限。离线朗读使用已安装的中文语音。'),
          SizedBox(height: 16),
          Text('联网'),
          SizedBox(height: 6),
          Text('联网权限由安装时声明，无需手动授权；只有配置模型并使用相关功能时才连接服务。'),
        ],
      ),
      const SizedBox(height: 16),
      const SettingsGroup(
        title: '其他说明',
        icon: Icons.extension_outlined,
        children: [Text('后台语音唤醒尚未接入；其余权限在使用对应功能时再按需处理。')],
      ),
    ],
  );
}
