# 龙骨角色包 v1

角色包是 ZIP 内的数据与图像，不执行脚本。它不是 Shimeji XML 兼容格式。
导入会先在私有临时目录校验，显示本地预览后等待用户确认；确认前不切换角色。

ZIP 根目录只放 `pet.json`，图片放在 `frames/`，例如：

```json
{
  "formatVersion": 1,
  "name": "我的宠物",
  "author": "作者名字",
  "license": "素材许可或授权说明",
  "animations": {
    "idle": [
      {"file": "frames/idle_0.png", "durationMs": 160},
      {"file": "frames/idle_1.png", "durationMs": 160}
    ],
    "walk": [{"file": "frames/walk_0.png", "durationMs": 120}]
  }
}
```

`idle` 必需。可选动作包括 `walk`、`jump`、`fall`、`fly`、`drag`、`pet`、
`feed`、`play`；未提供的动作回退到 `idle`。宠物仍使用龙骨自己的运动引擎，
不会从包中读取速度公式或执行行为代码。图像建议统一画布、透明背景和朝右绘制。

限制：

- ZIP 压缩文件最多 20 MiB，全部文件解压后总计最多 24 MiB，最多 96 项。
- 最多 64 张不同图片，每张源文件最多 2 MiB；导入后规范化为最长边不超过 512 像素。
- 支持 PNG、JPEG、WebP；每动作最多 32 帧，每帧 50–2000 ms。
- 名称必填且最多 80 字符；作者最多 120、许可说明最多 500 字符。
- 作者或许可缺失时显示“未注明”，不表示素材获准再发布。
- 不允许绝对路径、路径跳转、反斜杠路径、大小写重复文件、脚本、XML 或其他未知文件。

导入失败保留现有外观。移除动画包恢复原先单张图片或默认图，不删除人格、互动计数、
模型渠道和长期记忆。重新导入单张图片或恢复默认图会退出动画包；仅修改大小、显示方式、
自由活动和长按菜单开关会保留当前动画包。

生成项目原创的 CC0 小芽龙示例包：

```sh
python3 tools/create_sample_pet_pack.py /path/to/dragonbone-sprout.zip
```

该示例由脚本绘制 36 张透明 PNG，演示全部动作映射。未使用第三方角色素材。
