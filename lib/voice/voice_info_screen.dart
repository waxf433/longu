part of '../main.dart';

class VoiceInfoScreen extends StatelessWidget {
  const VoiceInfoScreen({super.key});

  @override
  Widget build(BuildContext context) => const SettingsPageFrame(
    title: '语音输入与朗读',
    children: [
      SettingsGroup(
        title: '手动语音输入',
        icon: Icons.mic_none_rounded,
        children: [
          Text(
            '在聊天页点麦克风，每次确认后打开系统语音识别界面。系统服务可能联网；识别结果只追加到草稿，点发送才会发给已配置模型。取消不改变草稿。',
          ),
        ],
      ),
      SizedBox(height: 16),
      SettingsGroup(
        title: '手动离线朗读',
        icon: Icons.volume_up_outlined,
        children: [
          Text(
            '在已完成或中断的回复下点“朗读”，使用系统已安装的离线中文语音，语速为标准速度。没有可用语音时会提示，不会自动下载。系统引擎的实际可用性需要设备确认；网页版暂不支持。',
          ),
          SizedBox(height: 12),
          Text(
            '长回复按句末优先分段，每段完成后才继续。单条回复最多 60000 个 UTF-16 字符单位，超过会提示，内容不会被静默截断。发送、识别、清空会话、离开聊天页或应用进入后台时停止朗读。',
          ),
        ],
      ),
      SizedBox(height: 16),
      SettingsGroup(
        title: 'AI 语音对话',
        icon: Icons.phone_outlined,
        children: [
          Text(
            '主页顶栏电话按钮打开语音对话。点说话后使用系统识别（可能联网），确认识别结果再发送给当前模型并朗读完整回复；不包含输入框草稿或待发图片。这不是拨号或持续实时监听。',
          ),
          SizedBox(height: 12),
          Text(
            '免提/听筒会请求切换 Android 通信音频输出，不支持或被占用时提示失败。挂断、离开或后台会停止朗读并释放输出设置，不自动恢复。实际输出受设备和系统语音引擎限制，需要真机验证。',
          ),
        ],
      ),
      SizedBox(height: 16),
      SettingsGroup(
        title: '后台唤醒未实现',
        icon: Icons.privacy_tip_outlined,
        children: [Text('没有唤醒词、后台聆听或持续麦克风服务。应用不新增麦克风权限；系统识别服务自行处理它需要的权限。')],
      ),
    ],
  );
}
