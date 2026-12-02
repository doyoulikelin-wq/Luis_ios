# 问道 iOS

打开 [Luis.xcodeproj](Luis.xcodeproj)，选择 **Luis** 方案和 iOS 16 或更高版本的 iPhone 或 iPad 模拟器，点击运行。构建需要 macOS、Xcode 和可通过 `python3` 调用的 Python 3.8 或更高版本。Python 脚本只使用标准库。真机运行时在 **Signing & Capabilities** 选择自己的开发团队，必要时更改 Bundle Identifier。

首页提供道士问答和主题索引，页脚可进入全部 115 项动作的索引。点「开启语音」后，回答在对应动作实际播放第一帧时交给系统的中文朗读声音。关闭语音、切换页面或切到后台会停止朗读。问答和已装动画均可在飞行模式使用；点击社区出处或 GitHub 发行页时，会在系统浏览器打开链接。

## 内置素材

Xcode 的 **Bundle offline site** 阶段调用 [build_ios_site.py](../tools/build_ios_site.py)。它复用网页的问答、分类、语音事件和播放器代码，复制问题数据，并按清单核对动画图集的 SHA-256。默认检出含 14 个可播放动作（含待机）。要带入更多动作，先在仓库目录按[主说明](../README.md)安装对应素材，然后重新构建，图集会随应用一起安装。

动作索引始终显示 115 项。未随应用安装的动作保留名称、编号、帧数、原文件路径和校验值。在 Xcode 的用户自定义构建设置中添加 `LUIS_EMBED_VIDEO_FILES = YES`，会额外复制安装清单中已有的视频文件，供动作索引中的两个格式链接打开。

可在任意系统生成与 Xcode 相同的网页资源目录。在仓库根目录运行：

```sh
python3 tools/build_ios_site.py /tmp/luis-site
python3 -m http.server 8093 --bind 127.0.0.1 --directory /tmp/luis-site
```

浏览器访问 `http://127.0.0.1:8093/index.html`。这可复测问答、索引与实际图集，不涉及原生音频会话。

## 原生接口

应用为 `WKWebView` 启动只读的本地 HTTP 服务，显式绑定 IPv4 回环地址 `127.0.0.1` 和系统分配的端口。每次启动生成独立路径；服务只响应安装包 `Site` 内允许类型的文件。网页使用标准模块和同源 JSON 请求。视频支持区间读取。

`window.webkit.messageHandlers.daoVoice` 接收 `{type: "speak", text: "..."}` 和 `{type: "cancel"}`。原生层校验主框架、来源协议、地址、端口及页面路径后调用 `AVSpeechSynthesizer`。外部 HTTPS 链接由系统浏览器处理。

## 验证

Windows 已验证 Xcode 工程文件与共享方案可解析、资源构建和图集哈希，以及构建所得页面的提问、纠错、切换主题、语音桥事件和播放。Windows 无法运行 Xcode 模拟器或验证 iPhone 扬声器。可在 macOS 运行：

```sh
xcodebuild -project ios/Luis.xcodeproj -scheme Luis -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/luis-derived CODE_SIGNING_ALLOWED=NO build
bash ios/smoke.sh /tmp/luis-derived/Build/Products/Debug-iphonesimulator/Luis.app /tmp/luis-smoke
```

模拟器脚本运行 Debug 安装包，等待真实 WKWebView 显示 20 个主题、启用提问按钮、在画布绘出待机和建立原生语音桥，并保存本次运行的 `page.json`、`launch.png`。可用 `LUIS_SIMULATOR_UDID` 选择指定设备。

在模拟器或真机中依次点「开启语音」、提交两道不同主题的问题、进入「115 项动作索引」、播放 04，再点社区出处。这样可核对当前回答的朗读、切页停音、完整动作接回呼吸及系统外链。
