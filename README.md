# Luis_ios · 癸癸与问道

[癸癸工程导航](Guigui/README.md) · [打开 Xcode 工程](Guigui/Guigui.xcodeproj) · [服务与算法](https://github.com/doyoulikelin-wq/Luis_alg) · [资料出处索引](https://github.com/doyoulikelin-wq/Luis_alg/blob/main/materials/INDEX.md) · [问道示例](#问道离线应用)

## 更改日志

- 2026-12-12 · 生辰资料改用公农历与性别滚轮，加入分级出生地和地址经度确认，资料不全时停用个人排盘、星图与喜用。五步指引按账号保存并可回看。32 项 Xcode 单元测试、8 项 Node 测试通过，iPhone 17 Pro 和 SE 三代模拟器验证了资料回读、指引重开、地址确认与功能开关。

- 2026-12-12 · 在「命的形状」点「问癸癸」附上选图，空输入框预填可编辑的「为我解答这个信息。」并等待确认。保留已有草稿，移除引用时只清理未编辑的预填。iPhone 17 Pro 和 SE 三代模拟器验证六层连续发送、历史流日与木分轨重开、编辑和换档。7 项 Xcode 形状测试和 8 项 Node 测试通过。

- 2026-12-12 · 癸癸「命的形状」可从图外上滑收起动力核，保留六个时间选项。在排盘顶部下拉或点标题可恢复原视角。iPhone 17 Pro 和 SE 三代模拟器验证了排盘阅读、切换时间层、图内单指旋转和双指缩放，8 项历法与粒子测试通过。
- 2026-12-12 · 癸癸首页在角色后方增加瘦金风格题字，按当地 23:00 更新运势分数、宜与不宜。进入问答时散墨淡出，提问附带当日简报。默认和流式模拟器构建、8 项 Node 测试、11 项历法测试通过，在 iPhone 17 Pro 和 SE 三代模拟器核对待机、问答及返回首页。
- 2026-12-12 · GitHub 增加癸癸历法和粒子测试，分支连续推送时复查相对 main 的全部日志。8 项测试通过，用相邻 Luis_alg/server 启动临时账号服务后，普通用户和管理员登录均通过。
- 2026-12-12 · 在 [Guigui/](Guigui/) 收录癸癸 1.0（16）的 App、灵动岛、历法、形状引擎、114 个动画及测试。账号测试支持相邻的 Luis_alg/server。8 项 Node 测试、默认与流式两种模拟器无签名测试构建通过。原问道工程保留。启用逐提交日志检查和自动推送。
- 2026-12-07 · [问道动画时长修正](https://github.com/doyoulikelin-wq/Luis_ios/commit/2d4efc87fb29cfbcc5ce7a847034e1c33867475d)，四个较短动画采用实测 WebP 时长。

[完整提交历史](https://github.com/doyoulikelin-wq/Luis_ios/commits/main/) · [提交与推送规则](AGENTS.md)

## 癸癸 iPhone 应用

当前维护工程在 [Guigui](Guigui/README.md)，支持 iOS 17 及以上。打开 [Guigui.xcodeproj](Guigui/Guigui.xcodeproj)，选择 Guigui 方案。App 使用服务器登录、排盘上下文与流式对话。查看 [App 入口](Guigui/App/GuiguiApp.swift)、[对话请求](Guigui/App/GuiguiStore.swift)、[排盘](Guigui/Calendar/)、[形状](Guigui/Shape/) 和 [角色素材署名](Guigui/Character/GuiguiCharacterAssets/ASSET-LICENSE.md)。

## 问道离线应用

向大肥鱼道长提出一个问题，查看它归入哪个主题、答复依据哪条社区讨论，并听角色边做动作边回答。应用自带 20 类问题索引和全套 114 项动画。

**[问题与动作触发索引](docs/触发索引.md)　[20 类社区问法与原帖](docs/社区问题索引.md)　[114 项动态 WebP](assets/webp/蓝发锦袍清晰版-全量114)　[动画 benchmark 与优化经验](docs/动画发布与优化.md)**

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

问答、动作索引和 iOS 离线应用均使用 PR #2 中的 114 项蓝发锦袍动态 WebP。动作编号沿用历次索引，104 未收录。可在「114 项动作索引」中选择任一项，或直接打开原文件。[动作清单](assets/animations.json) · [播放说明](docs/动作索引与播放.md) · [动画文件](assets/webp/蓝发锦袍清晰版-全量114)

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
- 在本地服务打开 [播放器专项测试](http://127.0.0.1:8000/tests/player.html)，复测连续输入时的动作与台词，以及播完回到待机。

问法来自 PTT、Dcard、命理网、Reddit 的公开讨论，目录列出原帖链接与中文意译。答复是本地编辑的文化问答，未收录或有歧义的输入可以手动选类或继续澄清。角色和服装改编的作者、来源及非商业同方式共享条款见[数字资产署名](ASSET-LICENSE.md)。
