# 癸癸 iPhone 应用

当前工程为 1.0（20），支持 iOS 17 及以上。用 Xcode 26.3 打开 [Guigui.xcodeproj](Guigui.xcodeproj)，选择 `Guigui` 和 iPhone 模拟器。工程已生成，修改目标、版本号或资源配置时同步更新 [project.yml](project.yml) 和 Xcode 工程。开发设备如仅需本地实时活动，可用 `Guigui-LocalDevice` 方案。

[仓库更改日志](../README.md) · [后端与算法](https://github.com/doyoulikelin-wq/Luis_alg) · [原问道示例](../ios/README.md)

## 对话输入

点麦克风开始中文听写，再点一次停止。识别结果追加到草稿，可编辑后再发送。点「取消」恢复听写前的文字。优先使用设备识别，仅在需要 Apple 联网识别时另行询问。癸癸服务只接收确认发送的文字。

点输入框左侧的「添加图片」图标可从相册选择、拍照或粘贴一张图片。可单发图片，或搭配文字与听写。发送前可预览和移除。App 把图片转为最长边不超过 2,048 像素、最大 2 MiB 的 JPEG。发图当轮将图片发给模型识别，历史图片可点击放大，删除会话会删除附件。

风水短答尽量在 50 字内说清，保留关键条件时可放宽至 100 字，含标点。「出处」和「详细分析」分别展开，分析正文有独立圆角边框，打开长文时保留开头。出处留在框外，按可选字段 `source_kind` 区分古籍和癸癸规则。古籍原句 `quote` 可长按复制。服务端随完成事件及历史消息返回可选的 `detail`，展开不再请求模型。旧消息和普通回答沿用原有显示方式。

## 按功能找代码

| 要查什么 | 从这里开始 |
| --- | --- |
| 登录与首页 | [应用入口](App/GuiguiApp.swift) · [登录](App/GuiguiLogin.swift) · [首页](App/GuiguiHome.swift) · [会话](App/GuiguiStore.swift) · [钥匙串](App/GuiguiSession.swift) |
| 聊天与媒体 | [输入](App/GuiguiChatComposer.swift) · [听写](App/GuiguiDictation.swift) · [图片](App/GuiguiChatMedia.swift) · [消息和出处](App/GuiguiTranscript.swift) |
| 发送、重试与历史 | [对话状态](App/GuiguiChatStore.swift) → [消息模型](App/GuiguiChatModels.swift) → [请求](App/GuiguiAPI.swift) → [流式解析](App/GuiguiAnswerStream.swift) |
| 档案读写与排盘刷新 | [生辰字段](App/GuiguiProfile.swift) · [快照与时点](App/GuiguiProfileStore.swift) |
| 每日运势、宜与不宜 | [评分和短语](Calendar/GuiguiDailyFortune.swift) · [题字](App/GuiguiFortuneHeader.swift) · [散墨](App/GuiguiInkDispersion.metal) · [字体许可](Artwork/GuiguiShoujin-LICENSE.txt) |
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

登录后打开水墨首页。资料齐全时，成数下方的「问癸癸」附上这一刻的流日、流时、动静与成数。输入框保留手写草稿，空白时给出可改的问题。点发送才提交，移除标签可取消引用。底部「癸癸」进入普通聊天。

[显示取样](Shape/Resources/core-ripple.html)把同一次取样的时间交给[首页](App/GuiguiRipplePreview.swift)，由[对话](App/GuiguiChatStore.swift)发送一次。历史保留原标签，下一轮是否沿用结论由[后端](https://github.com/doyoulikelin-wq/Luis_alg/blob/main/shape/README.md#清浊与宜动宜静)判断。

## 生辰核桌面小组件

打开「设置 → 桌面小组件」可预览星砂自动流转、查看添加步骤，回到 App 后自动检查是否已添加。桌面上的生辰核自行旋转，轻点任意位置即可进入 App，拖动大图调整视角。形状随流日改变，宜动、宜静与[水墨首页](App/GuiguiRipplePreview.swift)使用同一份日时计算。

[星砂渲染](Shared/RippleDust.swift)按个人轨迹生成 50 帧灰度图，每帧 168 × 168 像素、2700 粒星砂。[小组件](Island/RippleWidget.swift)在 iOS 18 及以上用 SwiftUI [时间数据源](https://developer.apple.com/documentation/swiftui/timedatasource)和 [RippleDial 字体](Island/RippleDial.ttf)生成遮罩，按十分之一秒选帧，约 5 秒一圈。iOS 17 按整秒选帧。系统控制实际刷新频率。启用「减弱动态效果」或屏幕变暗时保留静帧。仅在重新生成字体时需要 fontTools，运行 `python3 Tests/build_ripple_dial.py` 即可。

时间线按时辰更新。当前和随后两个时段包含动画。若系统延迟刷新，余下时段用静帧显示对应的形状和宜动、宜静。桌面界面测试需先将小组件放在模拟器首屏，并在测试进程设置 `GUIGUI_WIDGET_CENTER=x,y`，坐标为小组件中心的屏幕点数。

[主应用](App/RippleScheduleSync.swift)加载完整生辰资料后，在本机预生成最多 72 小时的轨迹和时段。资料不全、退出登录或缓存到期时，小组件提示打开癸癸。真机签名前，主应用和 GuiguiIsland 扩展都需要启用 App Groups 并关联 `group.com.guoxue.guigui`。共享区只写入轨迹点、时段和显示参数。

## 从 App 追到服务器

同一条消息从第一次实际发送起固定 `client_id`、正文、图片和星图引用。首次未附引用、明确移除和附带引用三种状态在断流重试时分别保留。已知资料版本变更时须重新核对引用。编辑框有新文字或图片时，保留新草稿并暂停「重新编辑」，清空后可恢复失败的消息。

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
- 在隔离账号服务上运行 `testGuideProfilePersistenceAndReplay` 可验证完整指引及资料回读。流式夹具中的 `testConfirmDetailedBirthLongitude` 需设置 `GUIGUI_GEOCODER_TEST=1`，测试将调用系统地图查询公开地址。
- 账号测试使用临时数据库。将两个仓库放在同一父目录，夹具会加载 `Luis_alg/server`。自定义位置可设置 `GUIGUI_BACKEND` 指向含 `server.py` 的目录。按以下命令显示的文件路径读取测试进程环境变量，运行 [GuiguiAccountUITests](UITests/GuiguiAccountUITests.swift)。文件包含临时登录信息，停止夹具后用 `rm "$runner_env"` 删除。

```sh
runner_env="$(mktemp)"
printf '%s\n' "$runner_env"
python3 UITests/account_service_fixture.py --port 19738 --runner-env "$runner_env"
```

## 随包资源

[动作清单](Character/GuiguiCharacterAssets/animations.json) 对应 [114 个离线 WebP](Character/GuiguiCharacterAssets/clips/)，共约 630 MiB。动画按编号读取，待机使用 01，思考使用 74。保留文件夹结构和[角色素材署名与许可](Character/GuiguiCharacterAssets/ASSET-LICENSE.md)。历法、地理资料和字体分别见 [lunar](CalendarResources/lunar-MIT-LICENSE.txt)、[GeoNames](CalendarResources/GeoNames-LICENSE.txt) 和 [字体许可](Shape/Resources/natal-sky-type-LICENSE.txt)。

App 的 [taoniq-engine.js](Shape/Resources/taoniq-engine.js) 内嵌参数，Luis_alg 的形状引擎从单独的 JSON 加载参数。修改两端共用算法时，请分别运行本目录测试与 Luis_alg 的形状测试。
