# 动作与待机比例复核

网页直接读取离线 RGBA 图集。启动时提供独立候选目录和原发行目录。使用已安装 Pillow 的 Python 3.11 或更新版本。

```powershell
python tools/serve_proportion_review.py --candidate "候选资产" --original "H3余下全部" --report "benchmark-report.json"
```

打开 [动作比例复核](http://127.0.0.1:8768/#17)，可将链接中的编号替换为任意已生成的动作编号。两侧以同一份旧 01 为待机，先播放完整一圈，再播放动作并接回待机。

- 左侧固定在下一个待机相位 F60 接入原发行的动作，随后从待机 F60 恢复。这是针对新待机的对照条件，原应用中的触发相位仍由其发行目录决定。
- 右侧按候选动作的 `entry` 和 `resume` 接入、恢复。若两侧的动作时长不同，各自在最后一帧后回到待机。
- 两侧的时间轴一致。可切换单侧播放、拖动进度、逐帧前进或后退，也可用“看进场”“看回待机”从接点前半秒播放。
- `--report` 默认读取候选目录上一层的 `benchmark-report.json`。报告应含 `items` 数组及逐项 `id` 和 `status`。`review`、`failed`、`insufficient` 的动作进入“待人工复核”。对于全库报告，若动作的 `candidate_sha256` 与当前图集不匹配，该动作也进入复核队列。没有报告时可查看全部已生成的动作。

候选目录含 `catalog.json` 和 `frames/`，几何字段与应用的 `assets/catalog.json` 相同。服务按目录记录的 SHA-256 校验浏览器请求的每张图集，然后恢复整幅原生画布。批量重新生成后，刷新页面即可读取新的候选目录和报告。原发行目录默认使用 `benchmarks/sources/catalog-v1.json`，如需复核其他发行版本，可用 `--original-catalog` 指向对应文件。服务只监听本机，并只读两套素材与审核报告。

## 校验浏览器实际播放的画面

审核服务启动后，可用 Playwright、NumPy 和 Pillow 对照浏览器实际画布与原始图集，对每个动作采样接入前、接入时、动作中、末帧和回到待机的位置。结果记录每个动作两版图集的 SHA-256、相位和采样数。浏览器对半透明颜色的预乘可能舍入，检查覆盖每个像素的透明度，以及全部不透明像素的 RGB。

```powershell
python tools/proportion_review/check_player.py --candidate "本轮输出目录/候选资产" --original "原发行目录/连续播放" --output "本轮输出目录/目视复核/播放器实测.json"
```

如使用已安装的 Chrome，可加 `--chromium "C:/Program Files/Google/Chrome/Application/chrome.exe"`。

## 封装已检验的数字资产

本轮输出目录须含完整的 `候选资产/catalog.json`、`成片/编号-名称/{preview.mp4,transparent.webm,encoding.json}` 和最终 `benchmark-report.json`。在仓库根目录用装有 Pillow 的 Python 运行：

```powershell
python tools/package_dynamic_release.py "本轮输出目录"
```

发布器要求全库复筛报告的 `scope` 为 `full`，且每个动作的验收状态为 `verified` 或 `visual_checked`。它逐项核对报告与候选图集的版本、成片编码记录的相位和长度，边写 ZIP 边校验原始文件字节，成功后再写入 `本地发行/当前版本.json`。ZIP 内含全部图集、双格式成片、编码记录、最终审核报告和内容清单。与 ZIP 同目录的 `catalog.json` 绑定封包完成后的真实大小和 SHA-256。相同输入会产生相同的 ZIP。

在该发行版本目录内启动 `start.cmd`，或运行 `python start.py --port 8769`，即可打开 [本地问道](http://127.0.0.1:8769/) 和 [115 项动作索引](http://127.0.0.1:8769/actions.html)。入口运行原应用的问答、互动和逐帧播放器。图集与媒体优先使用固定输入的硬链接，跨盘时复制。每次封包独立保留发布时的相位和安装清单。

单独安装时从发行目录执行以下命令。默认放到同目录的 `installed-assets`，选择安装时会同时带上待机。下载或交接数字资产时，可一并带走 ZIP、`catalog.json` 和 `install_assets.py`。

```powershell
python install_assets.py "大肥鱼道长-活动待机115项-v2.zip" --catalog catalog.json --ids 17
```
