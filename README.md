# Luis_ios · 问道

向大肥鱼道长提出一个问题，查看它归入哪个主题、答复依据哪条社区讨论，并听角色边做动作边回答。应用自带 20 类问题索引和 14 项动画，完整素材库共 115 项。

**[问题与动作触发索引](docs/触发索引.md)　[20 类社区问法与原帖](docs/社区问题索引.md)　[115 项修复版动画 v3](https://github.com/doyoulikelin-wq/Luis_ios/releases/tag/dpsk-taoist-assets-v3)　[动画 benchmark 与优化经验](docs/动画发布与优化.md)**

## 打开问答

**iOS**　在 Mac 上用 Xcode 打开 [Luis 工程](ios/Luis.xcodeproj)，选择模拟器或自己的设备运行。原生入口使用同一份本地问答和动画，并通过系统中文语音朗读。[iOS 运行说明](ios/README.md)

**浏览器**　在本仓库根目录运行以下命令，打开 [本机问答](http://127.0.0.1:8000/index.html)。不需要 API 密钥。声音由用户点「开启语音」后启用。GitHub 文件预览可用来阅读代码和索引。

```sh
python -m http.server 8000 --bind 127.0.0.1
```

| 可以试问 | 会发生什么 |
|---|---|
| “八字五行缺水，就一定要补水吗？” | 查到八字类的具体答复、原帖和 113「轻快记录」。 |
| “用神怎么取？” | 显示八字和六爻两个候选。选中一个，带着原问继续回答。 |
| “中秋家里送的糕点都能叫月饼吗？” | 查到地方节俗的答复，在 24「中秋赏月吃月饼」首帧触发台词。 |
| 点角色，然后接连问两句 | 当前动作播完回到呼吸，待播台词跟随最新问题；旧台词可以随时停止。 |

## 数字资产

全库有 **1 段五秒待机呼吸和 114 段可触发动作**，均有透明 WebM、预览 MP4 和逐帧互动图集。仓库内置的 14 项足以运行全部问答。进入页面底部的「115 项动作索引」，可按编号、名称和安装状态检索，查看片长、视频路径与 SHA-256。[动作索引与播放说明](docs/动作索引与播放.md)

**观看**　黑底合集按编号收录 115 项完整动画，共 15 分 31.875 秒，章节从各动作第一帧起算。上一轮重点检查的 17「穿针乞巧」从 02:07.458 开始。[黑底全集 MP4](https://github.com/doyoulikelin-wq/Luis_ios/releases/download/dpsk-taoist-assets-v3/dpsk-all-115-black.mp4) · [115 项时间索引 CSV](https://github.com/doyoulikelin-wq/Luis_ios/releases/download/dpsk-taoist-assets-v3/chapters-115.csv)

**安装**　v3 完整 ZIP 包含 1,296 页互动图集、230 个视频和逐帧核验证据，共 1,451,248,142 字节。使用 Python 3.11 或更新版本，在仓库根目录下载、校验并安装。[完整动画 ZIP](https://github.com/doyoulikelin-wq/Luis_ios/releases/download/dpsk-taoist-assets-v3/dpsk-taoist-115-v3.zip) · [115 项验收索引 CSV](https://github.com/doyoulikelin-wq/Luis_ios/releases/download/dpsk-taoist-assets-v3/acceptance-115.csv)

```sh
python tools/download_assets.py
python tools/install_assets.py downloads/dpsk-taoist-115-v3.zip
```

若只需要某个动作，可在安装命令后追加 `--ids 31`。只安装互动图集可追加 `--frames-only`。v3 整包 SHA-256 为 `4bbafe9eb016934eaa3fc105f128481414018a830a8ca0ee6fd2e6827a2da0c0`。首版制作档案与历史分卷仍可按原标签取得。[v3 发行指纹](benchmarks/edge_prop/release-v3.json) · [v3 资产目录](assets/catalog.json) · [v1 历史发行](https://github.com/doyoulikelin-wq/Luis_ios/releases/tag/dpsk-taoist-assets-v1)

## 验证与维护

已有二次复核报告时，可对仍标为疑点的动画逐条填写意见。运行 `python tools/serve_disputed_review.py --report-root 报告目录` 后打开[疑点复核页](http://127.0.0.1:8767/)。页面会播放已截取的片段，也能按原片帧号查看截图、把当前帧引用到意见里。点击「保存并看下一条」将答复写入报告目录内单独的 JSON 文件，刷新后可以继续填写。

已有报告可直接打开随附的截图与片段。重建 v1 的审核证据时，安装 PyAV 和 Pillow，在仓库根目录运行以下命令。工具按 `复核结果.json` 的标记时间与代表帧截取，并核对原片解码像素。处理 v3 报告时，使用 v3 的素材目录并省略 `--catalog`。

```sh
python tools/build_disputed_evidence.py --report-root 报告目录 --assets v1解包目录 --catalog benchmarks/sources/catalog-v1.json
```

在仓库根目录运行 `python tools/serve_video_review.py`，打开[本机动画审核页](http://127.0.0.1:8765/video-review.html)。服务使用已安装的 MP4，或用 `--assets 解包目录` 指向完整发行素材。第一轮从 01 起逐条播放，选择“没有问题”或“有问题”后进入下一条。第二轮仅回看标记为有问题的视频，可以输入秒数、暂停取点或逐帧定位，同一条可记多个时间点。审核进度保存在当前浏览器，支持在清单中改判，结果可导出为包含素材编号、秒数、零基帧号及视频 SHA-256 的 JSON。

人物动画按 12 类缺陷逐项验收。首版基准记录了动作 93 的双下颌，收录时的审核状态为 1 项确认失败、114 项待审。[缺陷分类、阶段对照与首版验收记录](docs/人物动画缺陷与验收.md) · [复跑人物基准](benchmarks/character_video/README.md)

动作 17「穿针乞巧」另有已实测的体型渐变。专项基准用同相位待机作参照，在进入动作和回到待机的两段分别量头宽、头高与下颊宽，并用 10 个实审可接受动作做回归对照。[动作 17 溯源与体型筛查方法](benchmarks/character_shape/README.md)

活动待机版使用会左右转头的旧 01，对 114 个动作分别选择进入与恢复相位。复筛、参数固化、短桥重建、逐项复核和双格式导出可在本地复跑。[活动待机比例基准与发行工作流](benchmarks/dynamic_proportion/README.md)

边缘和互动道具专项按原生透明图集、动作驱动、实际播放成片分别定位灰影、黑边、方块、纸面透底和道具断裂，并保留逐帧候选与试修证据。[边缘与互动道具基准](benchmarks/edge_prop/README.md)

- `npm test` 使用 Node.js 22 或更新版本，无需安装 npm 依赖。覆盖标准问句、改写、繁体、同词歧义、手动改类、无关问题以及用户更换话题的情形。
- `python tools/build_index.py --check` 核对这里引用的社区目录和运行时数据是否同步。增补主题、问答和论坛出处的步骤见[触发索引](docs/触发索引.md#增补和复测)。
- 在本地服务打开 [播放器专项测试](http://127.0.0.1:8000/tests/player.html)。安装全库后可用 `?scope=installed` 复测 114 个动作、两种底色和台词首帧。发布包的原制作验收另记录了 228 个进出接点、1,840 个浏览器边界帧及整库实速播放。

问法来自 PTT、Dcard、命理网、Reddit 的公开讨论，目录列出原帖链接与中文意译。答复是本地编辑的文化问答，未收录或有歧义的输入可以手动选类或继续澄清。角色和服装改编的作者、来源及非商业同方式共享条款见[数字资产署名](ASSET-LICENSE.md)。
