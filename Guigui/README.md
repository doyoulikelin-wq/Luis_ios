# 癸癸 iPhone 应用

当前工程为 1.0（24），支持 iOS 17 及以上。用 Xcode 26.3 打开 [Guigui.xcodeproj](Guigui.xcodeproj)，选择 `Guigui` 和 iPhone 模拟器。工程已生成，修改目标、版本号或资源配置时同步更新 [project.yml](project.yml) 和 Xcode 工程。开发设备如仅需本地实时活动，可用 `Guigui-LocalDevice` 方案。

[仓库更改日志](../README.md) · [后端与算法](https://github.com/doyoulikelin-wq/Luis_alg) · [原问道示例](../ios/README.md)

## 人理与天机

登录后先到人理。在首页向右滑或点「生辰核」看动静，向左滑或点「合盘」选两个人。相邻页面只在进入后开放顶部操作。在人理可以聊日常、说心事，也可以请癸癸帮忙写作或翻译。点「对话记录」右边的圆星切到天机，再点一次回到人理。应用按设备当地时间切换昼夜水墨，早上 7 点起用日间配色，晚上 7 点起用夜间配色。两种视图共用同一段对话、草稿、图片和引用。

**人理先看简答**　问「最近财运怎么样？」或追问「那下个月呢？」，简答会留在人理。点这条回复下方的「详细推演」才进入天机对应的那一轮。回答还在生成时也能打开，主动切回人理后仍会继续生成。想回看旧回答，可以在「设置 → 全部记忆」搜索，点带「详细推演」的结果直达原轮次，无需再问一次。

**新建和切换对话**　在人理或天机点左上角「＋」开始新对话，保留当前模式。也可以从「对话记录」点「新对话」。底部的图片按钮仍用于添加附件。新建或切到另一段对话前，若有未发送的文字、图片、引用或待重试的问题，App 会先询问。取消可继续编辑，确认后清除未发送的内容，已保存的对话仍能从记录中打开。回答生成时，等它完成或先停止再新建。

**人理空对话**　新开人理对话时，癸癸的小气泡默认显示「今天过得怎么样？」。回访时，如果「癸癸眼中的我」有新的问候，气泡就改用这句问候。

问候气泡在癸癸上方。屏幕可用空间和字号相同时，问候出现、消失或换行，癸癸的位置、大小和点按区域都保持不变。短问候的气泡随文字收窄，长问候按可用宽度换行。右侧出现细条时，在气泡内上下滑动就能读到末行。点一下癸癸可以互动，动作结束后回到待机。

点进输入框或开始听写时，问候和快问收起。如果只输入了空格或换行，且没有附图或主动选择引用，收起键盘后问候和快问会回到原位。点快问只发送题目，重新点进输入框仍可编辑原有空白和换行。

**聊天中的癸癸**　最近一条回复左侧的小癸癸可以点按互动。下拉它或点「展开癸癸」看完整角色，上滑或点「返回对话」收起。翻看旧消息后，点「回到最新回答」回到底部。

### 癸癸眼中的我

在人理聊出具体线索后，从相关回复下面的「癸癸眼中的我」查看猜想和自己的聊天原话。可确认、改写或不留。也可以随时从设置进入。留下印象或回答后，新对话的人理页会有回看入口。有可继续的对话时，点「接着聊上次的事」打开原对话，由你决定下一句说什么。

按手机本地日期，首次主动打开时最多有两道小问题。一次只显示一道，每题三个选项下方都有「用自己的话说」输入框。答完可以再聊一题、跳过或今天先到这。点以往回答可以改写或忘掉。没有合适问题时只展示已有内容。与下方三日快问分开计数。

入口与状态在 [GuiguiHome.swift](App/GuiguiHome.swift)、[GuiguiSettings.swift](App/GuiguiSettings.swift) 和 [GuiguiImpressions.swift](App/GuiguiImpressions.swift)，内容页在 [GuiguiImpressionView.swift](App/GuiguiImpressionView.swift)。[服务接口](https://github.com/doyoulikelin-wq/Luis_alg/tree/main/server#癸癸眼中的我) 需要登录。旧版服务不支持时保留原对话。使用下文合成流夹具运行 `GuiguiFlowUITests` 中的 `testImpressions` 系列。

### 三日快问

空对话里点一条快捷题，再打开新对话时，只换刚才点过的那一条。人理和天机各有 36 道替补题。两边都能点「从日主读我的盘」，点过后两边的第一格分别换题。想再看日主，可随时打开命盘点「日主」。还没填好生辰时，第一格仍可填写或补全资料。

本机按账号保存进度。第一次点题或查看日主当天算第 1 天，第 4 天按手机当地日期重置。期间再点其他题不延后重置。题库用完会从头接着选，跳过当前显示的三题。

## 双人合盘

在合盘页点右上角「＋」添加人物。本人资料来自个人档案，其他人的资料按当前账号保存在这台设备上。同名时核对区分标记再选。分别选好上盘和下盘，缺时辰先点「补时辰」，选定两位不同且资料完整的人后点「开始合盘」。

两人的头像之间显示一个总分。分数仅供查看，点按不会展开。下方可以读相处小结、建议和避免事项。点「更换人选」可重新组合。选人和计算在本机完成。

在人理或天机里说出想合盘的两个人，也可按提示选择或补资料，再点「查看这份合盘」。

在结果页下方的问答区上滑，或轻点「问答」一栏，上方的合盘解读会收起。展开后，在正文里上下滑动可读长回答、回看之前的问答。要再看合盘解读，向下拖动「问答」一栏，或再点一次。展开和收起时会保留输入框里的草稿。

先核对甲方和乙方。使用较大字号时，若姓名显示不全，可上滑展开查看。输入问题后点右侧的向上箭头发送，收到回答后可继续追问。若没有收到回答，点「重试」可重发原问题。

在结果页向 AI 追问时，用甲方和乙方代称，避免写入姓名、住址和生日。主动发送后，发往服务的提问包含两组四柱和问题，并存入对话记录。若选了两位他人又想问自己，先回到合盘页重新选人。

## 星空对话

- **翻看问答**　每轮卡片有四字题签和时间。下滑看上一轮，上滑看下一轮。拖动右侧时间轴时，癸癸沿银弧移动，松手后停在选中的一轮。在已加载的最早一轮点「更早的问答」继续往前看，点「回到此刻」回到最新一轮。小屏上两个按钮并排时，可能分别显示为上箭头和下箭头。
- **合盘追问**　打开[双人合盘](#双人合盘)可核对人选。翻阅已有星空对话时，紧接双人合盘比较双方十神、反过来问另一方，题签沿用「双人合盘」。明确换到个人财运或工作时，题签跟随新问题。
- **阅读与查证**　点卡片右上角放大，或点「详细推演」「展开全文」。放大后上下滑动只滚动本轮内容，缩小后仍停在这一轮。天机正文使用系统换行策略 `.pushOut`，有时末行仍较短，可滚动读完。点「出处」直达引文，长按古籍原句可复制。
- **简答和详情**　只有详解的完整首段与简答相同，或仅在两个汉字之间的同一位置把「。」换成「；」或反向替换，才折叠这段重复内容。同段追加的条件、措辞有差异的首段和后文再次出现的原句都会保留。长按详解选「复制全文」，复制的是包含原首段和原标点的完整详情。
- **查看提问和追问**　回答下方的「你问」问笺按空间预览问题。点问笺可展开阅读完整提问和时辰信息。若问笺带有仍有效的星图引用，点它会打开对应星图，放大卡片也能读到提问全文。点推荐的追问会直接发送。放大旧卡片后，若它带有仍有效的时辰引用，点卡片里的推荐追问会沿用当时的时辰。

## 对话输入

在「设置 → 当前城市」搜索所在城市，点确认后生效。海外城市可用英文名搜索。选择跟随本机当前账号，可随时更换或清除，无需定位。聊天随问题发送国家或地区、省州和城市，出生地保留原值。可问「按当地时间列出明天十二时辰的宜忌和配饰建议」或「明后天的运势怎么样」，展开详情逐项查看。

等待回答时可以看当前阶段和已用时间，也能写下一条。配套服务收到提问后，切到后台仍会继续生成。返回时如连接中断，App 用同一条消息接回结果。主动点停止会向服务端发送取消请求。停止或失败后，点「重新编辑」可把原问题填回只有空格或换行的输入框。新写的正文、新添的图片和重新选定的引用都不会被覆盖。

点麦克风开始中文听写，再点一次停止。识别结果追加到草稿，可编辑后再发送。点「取消」恢复听写前的文字。优先使用设备识别，仅在需要 Apple 联网识别时另行询问。癸癸服务只接收确认发送的文字。

点输入框左侧的「添加图片」可从相册按顺序多选、拍照或粘贴，每条最多 4 张。点缩略图预览，点角上的叉号单独移除。添加菜单内可选「更换第几张」，再从相册、相机或剪贴板替换这一张。取消更换或处理失败时保留原图。App 将每张图片压缩为最长边不超过 2,048 像素、最大 2 MiB 的 JPEG。发出后，人理、天机的展开卡片和对话记录都可逐张查看。人理消息和天机展开页中，三张图排成一行，四张图分成两行。删除会话会删除附件。

配套服务每轮先用 GPT。从首次模型调用到出现可见正文，文字等 30 秒，带图等 60 秒。超时或上游临时故障时，备用 DeepSeek 只接收文字。带图时会说明本次看不到图片，纯图没有配文时由服务直接提示。已经开始回答、主动停止或明确拒答后不会改用另一模型续写。

八字、流年、风水和清浊等专业解读先显示短答，尽量在 50 字内说清，保留关键条件时可放宽至 100 字，含标点。简答保留判断和适用条件，无法安全缩短时会提示阅读原文。点「出处」查看依据，按可选字段 `source_kind` 区分古籍和癸癸规则。古籍原句 `quote` 可长按复制。服务端随完成事件及历史消息返回可选的 `detail`，展开不再请求模型。

## 按功能找代码

| 要查什么 | 从这里开始 |
| --- | --- |
| 登录与首页 | [应用入口](App/GuiguiApp.swift) · [登录](App/GuiguiLogin.swift) · [首页](App/GuiguiHome.swift) · [会话](App/GuiguiStore.swift) · [钥匙串](App/GuiguiSession.swift) |
| 三页切换与外观 | [滑动分页](App/GuiguiInkPager.swift) · [昼夜切换](App/GuiguiLocalAppearance.swift) · [动静](App/GuiguiRipplePreview.swift) |
| 人物与合盘 | [人物资料](App/GuiguiPairLibrary.swift) · [选人](App/GuiguiPairPage.swift) · [总分](App/GuiguiPairScore.swift) · [水墨绘制](App/GuiguiPairInk.swift) · [结果](App/GuiguiPairResult.swift) |
| 合盘对话 | [聊天选人](App/GuiguiPairConversation.swift) · [相处建议](App/GuiguiPairAdvice.swift) · [追问与重试](App/GuiguiPairFollowup.swift) |
| 聊天与媒体 | [输入](App/GuiguiChatComposer.swift) · [听写](App/GuiguiDictation.swift) · [图片](App/GuiguiChatMedia.swift) · [消息和出处](App/GuiguiTranscript.swift) |
| 人理待机与最近回复 | [待机和点按互动](Character/GuiguiCharacter.swift) · [最近回复左侧的角色](App/GuiguiTranscript.swift) · [新建对话与展开角色](App/GuiguiHome.swift) |
| 星空切换与阅读 | [模式切换](App/GuiguiHome.swift) · [星轨、时间轴与阅读位置](App/GuiguiStarTrackStage.swift) · [问答配对](App/GuiguiStarTurn.swift) · [卡片、长文与出处](App/GuiguiStarCard.swift) |
| 星空画面与角色 | [昼夜背景与问笺](App/GuiguiStarSky.swift) · [天机强调字号](App/GuiguiKai.swift) · [四字题签与文字配色](App/GuiguiTopicClassifier.swift) · [角色动作](Character/GuiguiStarCompanion.swift) |
| App、小组件和实时活动的字体 | [字重与辅助字号](Shared/GuiguiType.swift) · [按需加载与刷新](App/GuiguiAppFonts.swift) · [回退与签名](#行楷简体) · [字体测试](Tests/GuiguiTypeTests.swift) |
| 发送、重试与历史 | [对话状态](App/GuiguiChatStore.swift) → [消息模型](App/GuiguiChatModels.swift) → [请求](App/GuiguiAPI.swift) → [流式解析](App/GuiguiAnswerStream.swift) |
| 档案读写与排盘刷新 | [生辰字段](App/GuiguiProfile.swift) · [快照与时点](App/GuiguiProfileStore.swift) |
| 每日运势、宜与不宜 | [评分和短语](Calendar/GuiguiDailyFortune.swift) · [行楷题字](App/GuiguiFortuneHeader.swift) · [散墨](App/GuiguiInkDispersion.metal) |
| 账号、喜用排名、用户管理 | [设置](App/GuiguiSettings.swift)、[管理员界面](App/GuiguiAdminView.swift)、[使用统计](App/GuiguiUsage.swift) |
| 出生信息与排盘 | [命盘页面](App/GuiguiBirthWindow.swift)、[历法计算](Calendar/CalendarEngine.swift)、[历法资源](CalendarResources/) |
| 命的形状与五层流盘 | [交互入口](Shape/GuiguiShapeWindow.swift)、[轨迹计算](Shape/OrbitEngine.swift)、[本命粒子分配](Shape/Resources/natal-particles.js)、[算法说明](https://github.com/doyoulikelin-wq/Luis_alg/tree/main/shape) |
| 角色、灵动岛与锁屏 | [动作播放](Character/GuiguiCharacter.swift)、[实时活动控制](Character/GuiguiIslandController.swift)、[时段同步](Calendar/IslandSync.swift)、[共享数据](Shared/)、[小组件](Island/) |

## 生辰与首次使用

登录后从[个人档案](App/GuiguiProfileStore.swift)读取账号的 `guide_completed`。初次使用可在[指引](App/GuiguiGuide.swift)中填写生辰，了解命盘、命的形状、水墨首页、历史和对话，再体验桌面小组件。资料不足时跳过流盘切换，聊天照常可用。最后在小组件指引页点「完成」才会提交 `PUT /guide`，提前关闭仅跳过本次。

已完成旧指引的账号首次升级会看到精简的新功能指引。关闭或完成后，本机按账号记住选择。设置中的「回看使用指引」和「桌面小组件」可以随时重看，不改变档案版本或问答记录。

- [公历和农历](App/GuiguiBirthPickers.swift) 切换时保持同一民用日期，农历的大小月与闰月沿用排盘的 lunar-js。新建资料需移动日期滚轮或明确确认日期。性别、出生时分和日期可留空，未确认的日期不参与计算。
- [出生地](App/GuiguiBirthplace.swift) 按国家或地区、省市、区县联动。国内选择区县，海外可选择主要城市。离线结果是地区中心的近似经度。输入街道门牌会清除先前经度，在「确认经度」时才将所填地名发给系统地图，不读取设备位置。结果不唯一时保留未确认状态。保存时详细地址单独写入用户档案，不附在模型使用的地区名称中。详见[地区数据来源和许可](CalendarResources/Birthplace-LICENSE.txt)。
- 首页「命盘」和「命的形状」始终可以打开。首次读取失败可在窗口内重试，资料不足可就地补填。旧版仅有地名、未选分级地区的档案，若只缺经度，可按已保存的出生地民用时间和时区在本机排盘及查看六盘。真太阳时单列，使用城市中心经度时注明估算。带图提问、喜用和灵动岛仍需完整资料。变更档案会清理之前的排盘与引用。

## 问清与动静

从人理首页向右滑进入生辰核。资料齐全时，成数下方的「问癸癸」附上这一刻的流日、流时、动静与成数。输入框保留手写草稿，空白时给出可改的问题。点发送才提交。移除标签会一并清掉自动填入且尚未编辑的问题，手写内容保留。点左上角返回，或向左滑回人理。

[显示取样](Shape/Resources/core-ripple.html)把同一次取样的时间交给[首页](App/GuiguiRipplePreview.swift)，由[对话](App/GuiguiChatStore.swift)发送一次。历史保留原标签，下一轮是否沿用结论由[后端](https://github.com/doyoulikelin-wq/Luis_alg/blob/main/shape/README.md#清浊与宜动宜静)判断。

## 生辰核桌面小组件

桌面静态显示生辰核，点星砂切换视角，点下方文字打开 App 内的连续动画。「设置 → 桌面小组件」保留点按示例和添加步骤。星砂随流日改变形状，宜动、宜静与[水墨首页](App/GuiguiRipplePreview.swift)用同一份日时计算。

[主应用](App/RippleScheduleSync.swift)加载完整生辰资料后，在本机预生成最多 72 小时的轨迹和时段。资料不全、退出登录或缓存到期时，小组件提示打开癸癸。真机签名前，主应用和 GuiguiIsland 扩展都需要启用 App Groups 并关联 `group.com.guoxue.guigui`。共享区只写入轨迹点、时段和显示参数。

## 从 App 追到服务器

[对话状态](App/GuiguiChatStore.swift)从进度、正文片段和完成消息读取 `answer_mode`。`tianji` 标记这轮是专业回答。人理显示简答和详情入口，即使重放时缺少模式也会保留已确认的判断。[服务端](https://github.com/doyoulikelin-wq/Luis_alg/blob/main/SERVER.md#app-与测试台的专业短答)在 `content` 返回简答，长答的全文随 `detail` 返回。只有完整重复的第一段会在展示时省去。同一行后面还有条件、开头不完全相同或后文再次出现时，原文照常显示。用户手动切换后，本轮后续消息不会切走当前视图。重选当前会话时，App 按助手消息的 `client_id` 找回已保存的答复，保留新草稿。

[历史和搜索](App/GuiguiChatModels.swift)优先读取助手回复中有效的 `renli` 或 `tianji`。旧回复缺少有效模式时，有非空详解 `detail`、规则出处 `source_kind=rule` 或旧书名「癸癸风水规则」，才按天机回答处理。没有这些依据、当前登录期间也未确认过模式的旧回复，在人理仍显示原文。仅凭提问或回复中出现「风水」「命理」等词，或附有普通古籍引文，无法判定为天机。

同一条消息从第一次实际发送起固定 `client_id`、正文、图片、当前城市和星图引用。首次未附引用、明确移除和附带引用三种状态在断流重试时分别保留。已知资料版本变更时须重新核对引用。编辑框有新文字或图片时，保留新草稿并暂停「重新编辑」，清空后可恢复失败的消息。

每日简报按设备所在地 23:00 换日。App 在前台时定时刷新，恢复运行时核对时区和有效期。取子初的月支、日支确定建除十二值日及基础分，再结合本命日柱与流日的生克、合冲害调整分数和短语。暂时无法排盘时显示通用运势。分值是首页展示规则，与 GX 取用排名独立。仅在资料完整并取得本命日柱后，发消息时随档案版本传递当日的 `daily_fortune`，包含流日干支、时区、整数分和宜、不宜各两条四字短语。

常规构建使用 `/guigui/api/v1` 的线上服务。App 每次通过服务端身份验证，登录有效期就延长到当时起的 90 天。断网时保留钥匙串凭据，恢复连接后再确认会话。登录和完整聊天需要账号与网络。排盘后，客户端按可用信息附带 `profile_revision`、`analysis_input`、`observation_context` 和 `shape_context`。喜用排名请求 `POST /analysis`，对话请求 `POST /conversations/{id}/messages`。

排查一条回答的出处时，先查看流式 `progress.sources` 和最终 `done.message.citations`。客户端的 `GuiguiCitation` 显示 `book` 和 `chapter`。模型测试、资料评注及索引核对在 [Luis_alg 的服务端](https://github.com/doyoulikelin-wq/Luis_alg/tree/main/server) 进行，可对照 [LLM 说明](https://github.com/doyoulikelin-wq/Luis_alg/tree/main/llm) 与 [资料目录](https://github.com/doyoulikelin-wq/Luis_alg/tree/main/materials)。更改服务端引用结构时需兼容已保存的历史对话。

## 本地检查

[自动检查](../.github/workflows/guigui.yml)运行 Node 测试，用 App 实际资源与后端主分支校验清浊结果，并在 iPhone 17 Pro 模拟器串行运行 GuiguiTests。模拟器测试附加 `GUIGUI_STREAM_TEST` 编译条件，档案和重试测试通过 URLProtocol 模拟响应。

在本目录执行以下命令。Node 测试覆盖历法信息与本命粒子。Xcode 命令仅编译 App、扩展和测试目标，不安装应用。

```sh
node --test Tests/*.cjs
xcodebuild -project Guigui.xcodeproj -scheme Guigui -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$(mktemp -d)" CODE_SIGNING_ALLOWED=NO build-for-testing
```

- 在 Xcode 选择具体模拟器，通过测试导航器运行 [GuiguiTests](Tests/)。正常运行需保留默认签名以访问钥匙串。
- [流式测试](UITests/stream_fixture.py) 与 [账号测试](UITests/account_service_fixture.py) 分别使用本地服务。隔离测试需给 App 和 UI 测试目标同时添加 Swift 编译条件 `GUIGUI_STREAM_TEST`，并在测试进程设置 `GUIGUI_STREAM_TEST_PORT`。仅设置端口不会切换常规构建的服务地址。
- 检查首次登录时，运行 `python3 -B UITests/stream_fixture.py --port 19737` 启动本机合成流夹具，将测试进程的 `GUIGUI_STREAM_TEST_PORT` 设为 `19737`。[GuiguiFlowUITests](UITests/GuiguiFlowUITests.swift) 中的 `testStarLongStreamSelectionAndCopy` 和 `testBirthWindowShowsSourceFieldsAndReturnsToSameChat` 分别覆盖天机和人理。每个用例都从未登录且已开启软键盘的隔离模拟器开始，已登录时会跳过登录页。
- 每个用例启动时都会重置夹具场景。共用同一端口的服务时，请依次运行这两个用例。并行运行时，为每台模拟器单独启动一个服务进程，使用不同端口，并将各自的 `GUIGUI_STREAM_TEST_PORT` 设为对应端口。
- 用 `testAnswerModeIsChosenForEachNewTurn` 检查人理简答、手动打开天机和旧回复兼容，用 `testManualSwitchDuringThinkingWinsOverLateModeAndDone` 检查手动选择和新草稿是否保留，用 `testStarFollowupUsesTheHourBeingRead` 检查旧卡片追问的时辰。
- 用 [ImpressionTests](Tests/ImpressionTests.swift) 的 `GuiguiGreetingLayoutTests` 核对问候换行、滚动停点和角色点击区域。用 `testBlankRenliDraftKeepsGreetingAndQuickQuestionWithoutErasingSpaces` 和 `testBlankLinesRestoreRenliLayoutAndRemainEditable` 在常规及最大辅助字号下检查空白草稿、快问和重新编辑。
- 用 [人物资料测试](Tests/GuiguiPairLibraryTests.swift)、[合盘选人测试](Tests/GuiguiPairConversationTests.swift)和[追问测试](Tests/GuiguiPairAdviceTests.swift)核对账号隔离、同名消歧、换人及提问范围。用[总分测试](Tests/GuiguiPairScoreTests.swift)核对本地结果。
- 在独立模拟器上使用上面的合成流夹具，依次运行 `testOnlyCurrentPageExposesNavigation`、`testRenliSlidesBothWaysAndKeepsCharacterTarget` 和 `testWaterGuideAndWidgetReplay`，检查当前页按钮唯一、横滑后角色可点及引导可回放。再用 `testPairIncompleteThenCompleteSwapAndRetryFollowup` 检查补时辰、交换人选和重试。
- 用 [StarTopicTests](Tests/StarTopicTests.swift) 的 `testPairQuestionDoesNotAssumeRomanceOrAWorkReading` 核对合盘题签与换题。在 [StarTurnTests](Tests/StarTurnTests.swift) 中，`testStarDetailSkipsOneWholeOpeningButCopiesTheOriginal` 核对重复首段和复制原文，`testStarDetailOnlyEquatesFullWidthStopsAndSemicolonsBetweenHanCharacters` 核对汉字间的标点差异，`testStarDetailKeepsQualificationsAndNonidenticalOpenings` 核对同段条件和不同开头。
- 用 `testRenliIdleAndTouchWithoutDailyProps` 检查人理空对话、点按、切回和重启后的界面，用 `testRealPlaybackThinkingEndingAndAvailableTapClips` 核对待机、触摸动作与播放结束后的状态。
- 用 `testPullCompanionFromConversationAndReturn` 检查最新回复旁的小癸癸和展开后返回对话，用 `testStarCompanionAndQuestionFollowSelectedTurn` 检查天机银弧与问笺是否跟随轮次。
- 用 `testChatNewProtectsTextPhotosAndHourDraft` 检查新建时的草稿保护，用 `testMemorySwitchProtectsDraftAndTargetsExactOlderAnswer` 检查从搜索结果回到旧回答。
- 用 `testMultiplePhotosAppendDeleteSwitchAndReopenHistory` 检查追加、单删、指定替换、两种视图和历史回读。用 `testStarMultiPhotoManualRetryKeepsExplicitRipple` 检查断流重试保留多图与原时辰引用。
- 用 `testStarSwitchDuringStreamAndRetry` 和 `testStarManualRetryKeepsExplicitRipple` 核对生成中切换视图、断流重试与时辰引用。用 `testStarTrackReadingLockKeyboardAndReturn` 核对长文滚动、出处、复制与键盘收放。
- 在隔离账号服务上运行 `testGuideProfilePersistenceAndReplay` 可验证完整指引及资料回读。流式夹具中的 `testConfirmDetailedBirthLongitude` 需设置 `GUIGUI_GEOCODER_TEST=1`，测试将调用系统地图查询公开地址。
- 账号测试使用临时数据库。将两个仓库放在同一父目录，夹具会加载 `Luis_alg/server`。自定义位置可设置 `GUIGUI_BACKEND` 指向含 `server.py` 的目录。按以下命令显示的文件路径读取测试进程环境变量，运行 [GuiguiAccountUITests](UITests/GuiguiAccountUITests.swift)。文件包含临时登录信息，停止夹具后用 `rm "$runner_env"` 删除。

```sh
runner_env="$(mktemp)"
printf '%s\n' "$runner_env"
python3 UITests/account_service_fixture.py --port 19738 --runner-env "$runner_env"
```

## 随包资源

[动作清单](Character/GuiguiCharacterAssets/animations.json) 保留 [114 个原始 WebP](Character/GuiguiCharacterAssets/clips/)。[构建脚本](Character/pack_actions.py) 仅将 01、03、04、15、44、48、74、76、110 和 113 复制到应用，约 56 MB，同时生成扩展文件大小和 SHA-256 清单。未安装完整包时，天机用挥手回应原先的敲击场景。

设置 → 癸癸的动作 → 下载完整动作包。通过[独立静态地址](https://github.com/doyoulikelin-wq/Luis_alg/blob/main/SERVER.md#癸癸动作下载)补齐 104 个动作，另需约 605 MB。每个文件校验后才保存，暂停或中断后从未完成的文件继续。下载完成后即可离线使用全部 114 个动作，移除后保留内置的 10 个。保留[角色素材署名与许可](Character/GuiguiCharacterAssets/ASSET-LICENSE.md)。

历法与地理资料许可见 [lunar](CalendarResources/lunar-MIT-LICENSE.txt) 和 [GeoNames](CalendarResources/GeoNames-LICENSE.txt)。

App 的 [taoniq-engine.js](Shape/Resources/taoniq-engine.js) 内嵌参数，Luis_alg 的形状引擎从单独的 JSON 加载参数。修改两端共用算法时，请分别运行本目录测试与 Luis_alg 的形状测试。

## 行楷简体

App、桌面小组件与实时活动共用[行楷·简](Shared/GuiguiType.swift)。正文用选字册 06（`STXingkaiSC-Light`），标题和重点用 62（`STXingkaiSC-Bold`）。「命的形状」只换字形，沿用原有布局与计算。

首次打开时，[主应用](App/GuiguiAppFonts.swift)通过 Core Text 向系统按需请求缺少的字重。下载期间或离线时可以先用系统字体阅读。联网后回到前台会重试，字体就绪后界面更新，主应用通知小组件和实时活动刷新。扩展每次绘制时独立检查可用字重。部分表情在 iOS 26.3.1 模拟器使用系统字体时也会显示为方框。

按 [Apple 字体管理说明](https://developer.apple.com/documentation/technologyoverviews/managing-the-fonts-for-your-app)，工程只启用 Fonts 下的 Use Installed Fonts（`com.apple.developer.user-fonts` 中的 `app-usage`）。App 的 Debug 和 Release 使用 [Guigui.entitlements](Config/Guigui.entitlements)，LocalDevice 与 GuiguiIsland 扩展的所有配置使用 [Ripple.entitlements](Config/Ripple.entitlements)。

1.0（24）的主应用和承载小组件、灵动岛的 GuiguiIsland 扩展已通过 Release 开发签名验证。两个目标的字体权限都只申请了 `app-usage`，并保留原有的共享组。主应用同时保留推送权限。本次真机核对覆盖安装、版本读回和主应用启动。上一版 1.0（23）已验证开发签名和发行签名。

应用和扩展均不打包 Apple 字体，也不再通过 `UIAppFonts` 注册旧字体。仓库保留四款旧题字字体及[旧星图样式](Shape/Resources/natal-sky-type.css)，[工程配置](project.yml)已将它们排除在构建资源外。原字体许可见[瘦金](Artwork/GuiguiShoujin-LICENSE.txt)、[墨宋与星图字库](Shape/Resources/natal-sky-type-LICENSE.txt)、[毛笔](Shape/Resources/GuiguiBrush-LICENSE.txt)和[旧行楷](Shape/Resources/GuiguiXingkai-LICENSE.txt)。旧文楷的两款字体及专属许可已一并移除。
