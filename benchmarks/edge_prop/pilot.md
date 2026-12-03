# 福字与花冠的局部试修

试修读取本次活动待机版的 16「写福字」、29「蝴蝶蜜蜂环绕头顶开花」以及原始 H3 黑底 PNG。H3 输入的第 0 帧对应动作图集 F5，画布均为 640 × 360。算法核对两条原始图集与逐帧重放的 H3 RGB 指纹。

**16 写福字。** 先在原 H3 黑底图上确认墨迹，再看透明图集的墨迹内部是否被抠穿。只在纸面内恢复被误抠的墨迹至不透明。参考驱动显示手持正面白纸和侧面红色卷轴是相继的两个阶段。F57–89 的提前红印来自生成画面，修补用同一帧周围的白纸拟合光照，以 H3 原墨迹恢复边缘，保留手、纸缘和笔的动作。核对前景低透明像素的口径见 `prop_scan.py`。这次试修未调整落在地上的断笔。

**29 花冠与离体光点。** 原始有透明通道的驱动和 H3 输出都保留花瓣轮廓。试修标记离体中性光点和花冠外沿，在浅底和深底上复核。离体光点在原 H3 黑底中用亮度估计覆盖率。花冠外沿在降低透明度时相应调整非预乘 RGB，以保留在黑底上的色彩。粉色花瓣、绿色叶片、靠近的彩蝶和蜜蜂需要独立保护。花瓣旁仍可见自然及残余灰边。

以下在仓库根目录运行。输出目录使用独立副本。

```powershell
$py = 'D:/guoxueapp/H3-runtime/venv/Scripts/python.exe'
$catalog = 'D:/guoxueapp/outputs/动态比例复筛与修复/候选资产/catalog.json'
$trials = 'D:/guoxueapp/outputs/边缘与道具复核/试修'
& $py benchmarks/edge_prop/pilot_repair.py --catalog $catalog --h3-rgb D:/guoxueapp/H3-runtime/ComfyUI/output/h3 --out $trials --font C:/Windows/Fonts/msyh.ttc --ffmpeg C:/Users/lin/AppData/Local/Temp/dpsk-taoist-preview/ffmpeg.exe
& $py benchmarks/edge_prop/pilot_verify.py --catalog $catalog --trials $trials
```

每条试修生成原生 RGBA PNG、逐帧二值编辑范围、双底对照图、24 fps 原速对比 MP4、逐帧测量和指纹。独立复查会重新读取导出的每张 PNG，确认编辑范围外和进出待机的连续守卫帧零像素差异，并解码比较视频确认帧数与时间戳。29 同时用 `edge-rules.json` 的阈值对整个画面及原生花冠区域 (254, 9)–(400, 107) 重测，报告各自最大的相连深色外圈面积。
