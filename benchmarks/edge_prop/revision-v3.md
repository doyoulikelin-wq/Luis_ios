# 边缘与互动道具修复 · v3

从 v2 的 115 项图集重建互动播放器、MP4 和透明 WebM。播放时先沿用东张西望待机，等到动作自己的接入相位再切换，播完回到指定待机相位。帧号从零起算，原速每秒 24 帧。

| 动作 | 发现及处置 | 复核位置 |
| --- | --- | --- |
| 16 写福字 | 从同帧 H3 原画找回被抠穿的墨迹，恢复白纸和红卷轴各自出现的时段。用落地前最后一帧的原笔杆接回笔尖、笔尾，再让整笔一起淡出。 | 白纸 F43–84。笔杆从 F52 连续至 F68，F69 消失。分别测纸内透明像素、阶段颜色、字符区域覆盖及整笔连通性。 |
| 21 放风筝 | 原驱动的透明通道与生成原画共同定位左侧发绺间的空隙。对待机过渡段，沿制作该段时使用的运动场传递发隙透明度。 | 在白、深灰、米色三个底上复看 F11、46、48、80、119。逐帧核对黑底合成的颜色，并保留精确接回待机的帧。 |
| 29 蝴蝶蜜蜂环绕头顶开花 | 花冠和光点的边缘混入了黑底色。局部恢复透明度和前景颜色，保护花瓣、叶片和昆虫。 | F46、47 在固定花冠区域测最大连通深色轮廓，再检查全片持续暗边。 |
| 39 侧身急躁跑 | 跟踪相邻帧的汗滴，修正 F104 单帧颜色突然变黑。 | F102–106 对照。核对汗滴颜色、原透明度及其余 169 帧。 |
| 111 装点圣诞树 | 树下地面补片有直边，驱动内也含量化台阶。从对应相位的透明驱动重建灯光投影，保留树干、鞋子与落地雪花。 | F63–108 在地面有效区域测连续至少 12 像素、局部额外透明度跳变至少 15 级的横竖线。雪花由原驱动独立定位。 |

## 在本机重建

以下命令在仓库根目录运行。第一个步骤所需的 H3 原画、原驱动和历史待机来自此次制作时留存的本机输入。重建器验证这些输入的指纹。

```powershell
$py = 'D:/guoxueapp/H3-runtime/venv/Scripts/python.exe'
$base = 'D:/guoxueapp/outputs/动态比例复筛与修复'
$pilots = 'D:/guoxueapp/outputs/边缘与道具复核'
$out = 'D:/guoxueapp/outputs/边缘道具修复发行'
$catalog = "$base/候选资产/catalog.json"
$h3 = 'D:/guoxueapp/H3-runtime'
$motion16 = 'D:/guoxueapp/大肥鱼道长/H3首批30/input/dpsk30/motion/16.mkv'
$ffmpeg = 'C:/Users/lin/AppData/Local/Temp/dpsk-taoist-preview/ffmpeg.exe'
$font = 'C:/Windows/Fonts/msyh.ttc'
& $py benchmarks/edge_prop/pilot_repair.py --catalog $catalog --h3-rgb "$h3/ComfyUI/output/h3" --out "$pilots/试修" --font $font --ffmpeg $ffmpeg
& $py benchmarks/edge_prop/prop_sweat39.py --catalog $catalog --out "$pilots/道具/39试修" --ffmpeg $ffmpeg --font $font
& $py benchmarks/edge_prop/fix16_brush.py --catalog $catalog --paper-trial "$pilots/试修/16" --motion16 $motion16 --out "$out/专项/16" --font $font
& $py benchmarks/edge_prop/fix21_hair.py --catalog $catalog --raw "$h3/ComfyUI/output/h3/21-return-v2" --motion "$env:LOCALAPPDATA/Temp/dpsk-h3-30-inputs/21-放风筝.webm" --out "$out/专项/21"
& $py benchmarks/edge_prop/fix111_floor.py --catalog $catalog --driver-raw "$h3/temp/remaining-generation/variants/111-phases/source.raw" --driver-map "$h3/temp/remaining-generation/drivers/111.json" --out "$out/专项/111"
```

若需要从原始透明 WebM 重建 111 的驱动，运行 `fix111_driver.py --webm <原始111文件> --out <驱动目录> --ffmpeg <ffmpeg路径>`。它校验 241 帧原视频并重建 120 个样本。21 的进出动作投影可通过仓库随附的 `fix21-handoff.npz` 在 CPU 上重放。

已有专项 RGBA、逐帧蒙版和试修回执时，从下面的命令开始。流程会核对 v2 发行指纹，重建实际播放的图集页，从图集导出成片，然后全库解码并生成独立安装包。

```powershell
& $py benchmarks/edge_prop/run_revision.py --base $base --pilots $pilots --out $out --motion16 $motion16 --ffmpeg $ffmpeg --workers 4
```

启动发行目录内的 `start.py` 后，可用已安装 Playwright 的 Python 执行真实浏览器验收。结果记录问答触发、五个动作每一帧的顺序、回到待机后的连续相位和媒体下载。

```powershell
& $py benchmarks/edge_prop/verify_player.py --url http://127.0.0.1:8769 --browser-executable 'C:/Program Files/Google/Chrome/Application/chrome.exe' --out "$out/生产播放器验收.json"
```

## 怎样读验收结果

- `benchmark-report.json` 逐项记录原生 RGBA 摘要、变更帧与像素数。全部待机像素与原档逐帧比较。动作接入和退出时的连续帧也逐帧对回原待机的实际相位。人物体型沿用 v2 的头宽、头高和脸颊宽测量，复算首尾两侧的趋势。
- `全库复核/115项检测索引.csv` 同时列出原画和成片的候选。地面检测会单独标记经过的雪花，汗滴专项保留单帧检查。颜色、透明度或语义明确的道具需要逐件注明可见时段和保护区域。
- `边缘道具验收.json` 绑定本版图集、媒体解码和专项证据。所有实际改色或改透明度的像素都须落在逐帧编辑蒙版内。16 另列纸面的细微纹理提示，可直接回看邻帧。
- `本地发行/当前版本.json` 指向已验收的不可变版本。安装器从 ZIP 逐文件检查图集与两种成片，动作索引页可触发每个动作并观察回到动态待机。

本机这一版共修改 289 帧。115 项的 15,305 帧已复测，682 个动态待机接缝保护帧与历史待机逐像素相等，114 个动作的体型指标与接缝轨迹复算值与 v2 一致。独立安装核对 1,296 张图集页和 230 个视频文件。16 的纸内细纹仍有 12 个提示帧，主要笔画在相邻帧连续。[本次发行与各修复项的像素指纹](release-v3.json)
