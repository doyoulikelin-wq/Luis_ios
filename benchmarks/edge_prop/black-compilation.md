# 黑底全集与动作章节

全集按编号播放 01 至 115，保留 640 × 360 原画布、24 fps 和未裁剪的逐帧动作。每帧从 v3 RGBA 图集合成到纯黑底，再编码成 H.264。黑色与黑边在同色背景上会融在一起，边缘验收仍需查看透明图集在浅底上的表现。[边缘与道具验收方法](README.md)

## 重建

安装 v3 全部动作图集后，在仓库根目录用配有 Pillow 的 Python 和支持 libx264 的 FFmpeg 运行以下命令。若仅有仓库内置的 14 项素材，先完成全库安装。[完整数字资产](../../README.md#数字资产)

```sh
python benchmarks/edge_prop/compile_black.py --catalog assets/catalog.json --out out/black
```

`--ffmpeg` 可填写 FFmpeg 可执行文件路径。`--atlas` 可指向单独存放图集的安装或解包目录。输出为一份带 115 个章节的 MP4，以及一份 CSV，含各动作起始时刻、结束时刻、原帧数和衔接待机帧数。章节从对应动作的第一帧起算。CSV 的结束时刻指向该动作播放完之后的首帧。

## 接点与校验

播放器先从刚结束动作的 `resume` 相位恢复待机，再正向走到下一动作的 `entry`。两个相位相同时仍需实际显示一次恢复待机，故经过完整的 120 帧待机再进入下一个动作。末项播放后走回待机相位 0，便于循环播放。[播放器相位逻辑](../../app/player.js)

本次成片有 15,305 个素材帧与 7,060 个衔接帧，共 22,365 帧，时长 15 分 31.875 秒。发行验收对照原生图集复核全部时间戳和画面顺序，逐项验证 115 个章节。另外抽查 1,106 张原尺寸画面，覆盖动作首、中、末、所有接点及 16、21、29、39、111 的修复区。FFmpeg 构建与编码库的变化可能影响文件级指纹。

本次发布的 MP4 为 123,379,203 字节，SHA-256 为 `01b7ca4ebdfeb7a0238e081b387a103d960ce5ec41cff52213874ab2954555b1`。[黑底全集](https://github.com/doyoulikelin-wq/Luis_ios/releases/download/dpsk-taoist-assets-v3/dpsk-all-115-black.mp4) · [115 项动作时间索引](https://github.com/doyoulikelin-wq/Luis_ios/releases/download/dpsk-taoist-assets-v3/chapters-115.csv)
