# 龙骨角色包、Shimeji 与大肥鱼素材兼容

角色包是 ZIP 内的数据与图像，不执行脚本。支持原有龙骨 JSON 格式，以及下文定义的
Shimeji XML **静态动画子集**、大肥鱼三视图和 Codex v2 图集；不提供原桌面程序运行时。
导入会先在私有临时目录校验，显示本地预览后等待用户确认；确认前不切换角色。

预览默认暂停，可选择包内已有动作、切换左右朝向并播放/暂停；帧时长沿用导入结果。
预览使用最长边96像素的等比缩略图，每个动作最多预览前64帧，超过时显示完整帧数及截断提示；
这不改变确认后的完整动画。预览图按文件去重、单张不超过32KiB、总量不超过2MiB。
左右朝向与悬浮宠物采用相同素材选择及镜像规则。切换动作或方向只加载最新选择，不排队重复请求。
应用退到后台或预览不可见时暂停，返回后需手动播放；预览读取失败可重试，仍可取消或确认使用。
确认/取消会先等待在途缩略图读取完成；在等待确认时退出设置则取消导入。此阶段只访问暂存包，
不会启动悬浮窗、改变当前角色或请求 Root/Linux 权限。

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
`feed`、`play`、`climb`；未提供的动作回退到 `idle`。宠物仍使用龙骨自己的运动引擎，
不会从包中读取速度公式或执行行为代码。图像建议统一画布、透明背景和朝右绘制。

限制：

- ZIP 压缩文件最多 20 MiB，全部文件解压后总计最多 24 MiB，最多 96 项。
- 最多 64 张不同图片，每张源文件最多 2 MiB；导入后规范化为最长边不超过 512 像素。
- 支持 PNG、JPEG、WebP；每动作最多 32 帧，每帧 50–2000 ms。
- 名称必填且最多 80 字符；作者最多 120、许可说明最多 500 字符。
- 作者或许可缺失时显示“未注明”，不表示素材获准再发布。
- 不允许绝对路径、路径跳转、反斜杠路径、大小写重复文件、脚本或其他未知文件。
  JSON 包仍不允许混入 XML。

## Shimeji ZIP

支持以下两种目录结构（只能有一个角色根目录，不能同时包含 `pet.json`）：

```text
conf/actions.xml             或  MyCharacter/conf/actions.xml
conf/behaviors.xml（可选）        MyCharacter/conf/behaviors.xml（可选）
img/shime1.png                   MyCharacter/img/shime1.png
img/shime2.png                   MyCharacter/img/shime2.png
```

根目录下的 `README.txt`、`README.md`、`LICENSE`、`LICENSE.txt` 可存在（大小写不限），
仅作为不执行的附带文本忽略，不从中猜测作者或授权。包名取单层目录名，无目录时为 `Shimeji`。
作者和许可显示“未注明”。`behaviors.xml` 会做相同的安全 XML 检查，但不驱动行为。
运行库、JAR、Java、脚本、额外配置 XML、可执行文件等会使导入失败；请只打包角色数据。

示例声明：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<Shimeji xmlns="http://www.group-finity.com/Mascot">
  <ActionList>
    <Action Name="Stand" Type="Stay">
      <Animation>
        <Pose Image="/shime1.png" ImageAnchor="64,128" Duration="6"/>
        <Pose Image="/shime2.png" ImageAnchor="64,128" Duration="12"/>
      </Animation>
    </Action>
    <Action Name="Walk" Type="Sequence">
      <ActionReference Name="Stand"/>
      <ActionReference Name="Stand"/>
    </Action>
  </ActionList>
</Shimeji>
```

解析 `Shimeji/ActionList/Action/Animation/Pose`，也接受 `ActionList` 为 XML 根元素。
`Action` 的 `Type` 可省略，或为 `Stay`、`Move`、`Animate`、`Sequence`、`Embedded`。
`Embedded` 仅读取静态 `Animation`，忽略其动作引用，不加载 `Class` 或执行内置行为，预览会提示。
每个动作选第一个不带 `Condition` 的 `Animation`，保留其 `Pose` 顺序。
`ActionReference Name="…"` 按出现顺序展开一次，可前向引用和嵌套；循环引用、缺失引用、
引用深度超过 32 或展开超过 256 姿势会拒绝导入。其他 `Type`（含 `Select`）
跳过并提示，不将随机选择或外部行为误当作静态序列。

`Pose Image` 支持 `/shime1.png`、`shime1.png`、`img/shime1.png`、`/img/shime1.png`，
均指向 ZIP 角色根目录内的 `img/shime1.png`。开头单个 `/` 仅为 Shimeji 图片根目录记法，
不会访问文件系统绝对路径。禁止 `..`、反斜杠、盘符、双斜杠和大小写重复资源。
姿势仅引用 PNG 图片；允许目录中有其他已支持的 PNG/JPEG/WebP 图片，但未引用的图片不保存。

`Duration` 必须是 1–3600 的整数字面量，单位为 Shimeji 60Hz tick，
转成毫秒时四舍五入：1 tick → 17ms、2 → 33ms、6 → 100ms、12 → 200ms。
缺少必要字段或使用动态字段的姿势跳过并提示；没有任何可用静态姿势则拒绝导入。

`ImageAnchor="x,y"` 接受两个 -32768–32768 的整数字面量（可含周围空格，允许负数和图外锚点）。
锚点是原图中的像素坐标：角色位置减去锚点得到图片左上角。所有映射动作按原始尺寸与锚点
一起计算统一比例，生成 512×512 透明画布，水平锚点固定在正中；图像并集贴画布底边，多余
竖直空间留在顶部。不会各帧单独拉满，也不会把图外锚点强行截到图片边缘。
同图不同锚点或镜像方式会生成不同的规范化图片；左右素材合计最多 256 个
“图片路径＋锚点＋镜像方式”组合，超过则拒绝。
极远的锚点可能让角色显得很小；这保留其相对位置，不代表复刻 Shimeji 的地板或窗口物理。
缺省锚点采用龙骨兼容策略：图片底部中心（奇数宽度的 x 向下取整），预览提示；这不是上游默认值。
锚点含表达式时跳过该姿势，错误的静态格式或超范围坐标会拒绝整个导入，保持当前角色。

Shimeji 的 `Image` 按朝左原图解释；`ImageRight` 可提供独立的静态右向 PNG，路径规则与
`Image` 完全相同。其锚点使用 `(右图宽度−左图锚点x, 左图锚点y)`，即使两图尺寸不同也采用
全部动作与左右图片共同计算的比例和画布。没有显式锚点时，先从左图尺寸取得兼容锚点，再
派生右图锚点；不会独立猜测右图中心。派生锚点可超过 XML 坐标范围，内部有独立边界校验。
含动态 `ImageRight` 的姿势跳过并提示；非法静态路径、缺少图片会拒绝导入，保持当前角色。

有 `ImageRight` 时按运动方向切换独立左右图片，转向保持当前动作和帧时长，不会从首帧重播；
屏幕关闭时转向也不会开始解码。切换到未缓存方向时保留上一画面直到新图解码，避免桌宠消失；
短暂过渡可能仍显示上一方向的镜像。缓存命中则直接替换。没有 `ImageRight` 时使用 `Image` 镜像作为朝右素材。
左右文件都预处理成与现有视图翻转配合的基准，避免二次翻转。已保存包没有可选 `leftFile`
时继续沿用原有镜像行为；需要重新导入原 ZIP 才采用新的双向素材。持久化只写入生成的
私有扁平文件名；`leftFile` 是内部清单字段，原始 Dragonbone JSON 包不接受它。
`LookRight` 不是通用 Pose 镜像属性；其内置 Look 动作及其他动态朝向逻辑不执行。
Dragonbone JSON 包保持原有独立图片归一化方式。

动作名映射不区分大小写，依次选择首个有可用姿势的候选：

| 龙骨动作 | Shimeji 动作名 |
| --- | --- |
| idle | idle、Stand、Standing、Sit、Sitting、Stay |
| walk | walk、Walking |
| jump | jump、Jumping |
| fall | fall、Falling |
| climb | climb、ClimbWall、Climbing、ClimbCeiling |
| drag | drag、Dragged、Dragging、Resist |
| play | play、Dance、Dancing、Spin |

没有匹配的 idle 时用 XML 中第一个可播放静态动作，并显示提示。其余缺失动作回退 idle。
移动和动作选择仍由龙骨的运动引擎控制；爬墙时明确选择 climb，拖拽优先选择 drag。
导入后的每个时间线循环播放，切换动作从首帧开始；暂停后恢复当前帧的完整时长。

兼容限制会出现在导入预览 warnings：含 `Condition` 的分支跳过；不求值 `#{…}`、`${…}`，
不执行脚本、Java/JAR、概率、行为切换或动作循环控制。静态 `ImageAnchor` 用于渲染，
`Velocity`、动态朝向、边界等属性不驱动龙骨物理。多个静态 Animation 只取第一个。
引用上的 Duration/循环属性忽略，动作引用仅按静态顺序展开一次。

安全与资源限制：

- ZIP 仍最多 20 MiB，解压累计最多 24 MiB，每张源图最多 2 MiB；图片解码/缩小与 JSON 包相同。
- Shimeji 最多 512 个 ZIP 项、256 张图片，每个映射动作最多 256 个展开姿势；JSON 包保留 96 项、64 图、32 帧限制。
- 每份 XML 最多 128 KiB，UTF-8 编码；最多 4096 个元素、32 层嵌套、每元素 32 属性、每属性 2048 字符。
- 禁止 DTD、实体声明、外部实体和处理指令；不读取远程 schema 或外部资源。
- ZIP 不按提供的路径解压，图片只写入私有暂存目录内生成的扁平文件名；确认才原子切换 active 指针。
- 取消、失败或中断会清理暂存，保持已激活角色。持久化保留 format，旧版已保存 JSON 包无 format 时仍按 dragonbone 读取。

导入预览与已激活角色的 metadata 提供 `format: "dragonbone" | "shimeji"`、名称、作者、许可和
`animations: {动作名: 帧数}`。stage 额外返回 token、warnings 和首帧 previewBytes。

导入失败保留现有外观。确认后的动画包和新导入单图都进入本机角色库，可以随时切换；
最多12个角色、累计128MiB，每个角色最多24MiB。达到容量时明确拒绝，不自动删除旧宠物。
“停用”或恢复默认只退出当前角色，不删除素材；从角色库删除需要单独确认，当前角色须先停用。
旧版活动包和旧自定义图会尝试迁入库；库满时旧图仍保留为原文件，恢复默认也不删除它。
人格、互动计数、模型渠道和长期记忆均独立保留。角色库清单采用原子写入，暂存目录与库隔离，
删除中断留下的目录按已提交索引恢复后才清理。单图在库内标记为 `image`，其余兼容格式转换为 `dragonbone`。

## 大肥鱼三视图素材 ZIP

支持根目录 `sprites/正面.png`、`sprites/侧面.png`、`sprites/背面.png`，或共同放在一层角色目录内。
可携带完整的同尺寸后缀套装，如 `正面_187.png` / `侧面_187.png` / `背面_187.png`；
有无后缀套装优先，否则选最大的完整数字套装。缺视图、混合根目录、不完整套装会拒绝。
可带 `sprites/icon.png` 和 README/LICENSE 文本；不要把 Python 源码、可执行文件或整个项目仓库打包。
映射为本地待机/侧向移动/背面攀爬等静态姿势，侧面按上游朝左素材预镜像为右向基准；
呼吸、摆动与随机运动采用龙骨引擎，不执行原 PySide6 程序。兼容提示不代表素材授权。

格式参考 [dafeiyu-pet](https://github.com/1190fasheqi/dafeiyu-pet/tree/5b0e01856116bd2bae82df1f43c32faa5f056196)，
该版本以 MIT 分发；本项目独立实现数据识别。默认桌宠内置其 `_306` 三视图PNG，
源文件不改字节，附带完整MIT许可和固定版本来源；侧面在运行时镜像为龙骨的朝右基准。
默认形象的私有缓存独立于导入角色库，不占用户12个角色槽位。升级保留已选外部角色，恢复默认才退出活动包。
原创三视图示例可运行：

```sh
python3 tools/create_sample_dafeiyu_pack.py /path/to/original-three-view.zip
```

## Codex v2 精灵图 ZIP

支持根目录或一层角色目录内的 `pet.json` 与其 `spritesheetPath` 指定的 PNG/WebP。
清单包含 `spriteVersionNumber: 2`，允许 `id`、`displayName`、`description`，拒绝未知字段和外部路径。
图集只接受已核实的1536×1872或1536×2288布局：8列，192×208单元内从y+16裁出192×192。
读取 idle、walk（独立左右两行）、jump、pet（wave）、play（understood）；其余动作回退待机。
每帧100ms是龙骨兼容策略，不代表复现原播放器节拍、行为或桌面窗口交互。
最多4张源图、每张2MiB，仍受20MiB ZIP/24MiB解压总量限制；图集尺寸检查后才进行有界解码切片。

格式参考 [codex-exporter](https://github.com/YunYueSama/codex-deepseek-pet/blob/15aa825e16c832a049800797789506e639ddba09/packages/codex-exporter/build.cjs)。
该项目使用自定义署名许可，部分原始参考图授权另列于其 ASSET_LICENSE；龙骨未捆绑这些图片，
用户应核对自己导入素材的权利。当前不支持 whale-girl 的另一种多状态manifest格式，不能与Codex v2混用。

生成项目原创的 CC0 小芽龙示例包：

```sh
python3 tools/create_sample_pet_pack.py /path/to/dragonbone-sprout.zip
```

该示例由脚本绘制 40 张透明 PNG，演示全部 JSON 动作映射（含 climb）。未使用第三方角色素材。

生成同一原创角色的 Shimeji 子集示例（28 张 PNG，7 种动作）：

```sh
python3 tools/create_sample_pet_pack.py --shimeji /path/to/dragonbone-sprout-shimeji.zip
```

生成独立左右素材版本（56 张 PNG，左右各 28 张；左向粉色标记，右向金色标记）：

```sh
python3 tools/create_sample_pet_pack.py --shimeji --directional /path/to/dragonbone-sprout-directional.zip
```

纯 JVM 回归 fixture 位于 `android/app/src/test/resources/shimeji/actions.xml`，使用常见 namespace、
Action/Animation/Pose、锚点和前向/嵌套动作引用；对应测试校验顺序、tick 转换、动作映射、
播放器时钟、方向切换失效回调、共用画布几何、双向派生锚点与恶意 ZIP/XML 拒绝。
Shimeji 示例每帧包含不同透明边距及匹配锚点，
用于验收位置稳定性；fixture 图片使用测试字节占位，不用于 Android 图片解码验收。

本机已有 Gradle 分发自带的 Kotlin 编译器和 JUnit 4 时，可跳过 Android Gradle/NDK 直接回归：

```sh
bash android/app/src/test/run-pet-pack-tests.sh /path/to/dragonbone-sprout-shimeji.zip
```

可用 `KOTLIN_COMPILER_LIB` 指定编译器 lib 目录，`JUNIT_JAR`、`HAMCREST_JAR` 指定测试依赖。
最后一个 ZIP 参数可选；提供时额外实际扫描 ZIP 并验证 7 种动作和引用图片的 PNG 签名。
这些 JVM 测试不模拟 Android Bitmap 解码、私有文件系统或真实设备上的原子确认/取消；
Android importer/player 源码另用 Android SDK 类型检查，设备端导入仍需在 App 内验收。

坐标与朝向语义参考 [Shimeji-ee Mascot](https://github.com/gil/shimeji-ee/blob/0a24ef484fc9fc8b6fc1931dd574c57a51b1bb63/src/com/group_finity/mascot/Mascot.java)、
[ImagePairLoader](https://github.com/gil/shimeji-ee/blob/0a24ef484fc9fc8b6fc1931dd574c57a51b1bb63/src/com/group_finity/mascot/image/ImagePairLoader.java) 与
[AnimationBuilder](https://github.com/gil/shimeji-ee/blob/0a24ef484fc9fc8b6fc1931dd574c57a51b1bb63/src/com/group_finity/mascot/config/AnimationBuilder.java)。
