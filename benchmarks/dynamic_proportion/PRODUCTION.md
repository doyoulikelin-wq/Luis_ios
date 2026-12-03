# 重建活动待机衔接图集

`build_candidates.py` 从已发行的透明图集和三份核准参考生成独立目录。其中的 `catalog.json`、`frames/` 记录本版本真实的进入和恢复相位；每条完成并复解后写入 `audit/<动作号>.json`。使用 01 的每一帧都来自此前出版的左顾右盼待机。

## 输入

- `--source-catalog` 使用仓库里的 `benchmarks/sources/catalog-v1.json`，`--source-atlas` 指向与该目录文件摘要一致的发行图集根路径。
- `--idle`、`--historical17`、`--approved17` 分别为旧 01、旧 17 及已核验的 17 修订版。支持含 `rgba` 数组的 NPZ、NPY 或连续 RGBA 原始像素。每份必须有 120 帧，原始画布 640×360、8 位 RGBA。构建时按帧顺序计算全部像素的 SHA-256，并与 `contract-v2.json` 核对。
- 使用当前 H3 环境提供的 PyTorch、OpenCV、Pillow、NumPy、safetensors，`--comfy` 指向包含 `comfy_extras/frame_interpolation_models/ifnet.py` 的 ComfyUI 检出目录。指定 RIFE 4.26 模型文件及计算设备。

下面从仓库根目录运行。把示例中的源和输出路径换成实际路径。

```powershell
python benchmarks/dynamic_proportion/build_candidates.py `
  --source-catalog benchmarks/sources/catalog-v1.json --source-atlas D:/资产/旧版图集 `
  --idle D:/复跑输入/idle.npz --historical17 D:/复跑输入/historical17.npz `
  --approved17 D:/复跑输入/approved17.npz `
  --comfy D:/ComfyUI --weights D:/模型/rife_v4.26.safetensors `
  --device cuda --out D:/资产/活动待机版 --resume
```

`--ids 01 17 24` 单独生成指定动作。旧资产目录和新输出目录须独立。失败可在同一输出目录重试；`--resume` 复查输入、代码和模型摘要及输出页摘要后跳过已完成项。全库制作完成后，应使用全库验收程序检查最终目录中的每一条。

## 相位与保护区

1. 在原始画布上提取旧待机和动作近正脸的头宽、冠颏高及下颊宽。另取相同位置的低分辨率头身裁区用于比较姿势和手的位置，仅计算相似度。进入和退出分别选择。
2. 从旧待机左转、回到近正面和右转归位的活动区间选择实际相位。动作一端的连续 3 张使用待机真实帧。选择动作距离接点 14–18 帧的自然姿势接回原片，用 RIFE 配准颜色和透明度，过渡仅占该侧原有帧数，原画布位置、步速和中心段保留。`audit` 记录实际所选相位、每侧比对区域及有效观察数。待机帧眼睛关闭或转脸导致几何量缺失时，用可见姿势辅助匹配，独立基准仍须记录观察不足。
3. 经原速复核有更合适相位的动作，保存至 `production-overrides.json`；构建默认读取这份文件。另指定方案可用 `--phase-plan phases.json`。例如 `{"56":{"entry":60,"return":60,"entry_cut":18,"return_cut":20}}`。进入相位是动作 F0 对应的待机帧。恢复相位是动作末帧之后播放的待机帧。cut 是从相应端点起算、通向完整原动作的帧距。选相位时一起看手、头的运动方向以及道具最初和最后出现的时刻。
4. 17 采用此前独立核验的 120 帧母版。进入和恢复均为待机 F60；动作 F8–112 与历史 17 完全相同。通用动作中，`protected_core` 的两个区间包含首末帧，SHA-256 来自原始 640×360 RGBA 字节序列。完全落在保护区的图集页直接复制。
5. 所有新页用无损 WebP 保存，保留透明像素下的 RGB。重新读图、按播放坐标拼回整幅画布并与预期逐帧比较，以保护区间、自然相邻待机帧以及最终解码结果作为重新验收的输入。

### 实际制作中的返修

复核闭眼、吃东西和气泡遮挡段时，沿固定画布取“待机姿势、衔接中点、第一次真实动作”连续三个时段。头宽先收小再恢复会漏过只对照两端的测量。56、64、110、115 按实帧选取了经过原窄段之后的动作作为衔接终点。45 保留从 F14 起的自然弯身段，选择较接近的活动待机。74 保留冒泡时机。114 曾试用更宽待机接原 F20，但木马提前出现，最终选择旧待机 F33、接入无木马的原 F16，以保留 F17 起的原道具显现。

60 的果盘及 80 的陀螺另存 `entry_lower_cut` 或 `return_lower_cut` 与 `split_y`。当头部要跨过窄段、道具仍应按原节奏出现时，下身从无道具的真实相邻姿势接回原轨迹，分界过渡宽 12 像素。60 的 F9–115、自原画布 y=221 向下逐像素保留；80 的退场自 y=240 向下保持原轨迹至 F114。

### 导出成片

```powershell
python benchmarks/dynamic_proportion/export_videos.py --catalog D:/资产/活动待机版/catalog.json --out D:/资产/成片 --ffmpeg ffmpeg --workers 4
python benchmarks/dynamic_proportion/export_videos.py --catalog D:/资产/活动待机版/catalog.json --out D:/资产/成片 --index-only
python benchmarks/dynamic_proportion/verify_native_media.py --catalog D:/资产/活动待机版/catalog.json --index D:/资产/成片/media-index.json --out D:/资产/成片/原生四平面复核.json --ffmpeg ffmpeg
```

每个动作导出 MP4、透明 WebM 和 `encoding.json`。WebM 的原始 8 位 alpha 单独写入 YUVA420P，逐帧解码后的 alpha 字节序列必须和图集一致。MP4 检查每帧时间戳、人物区域的采样颜色及尺寸。编完后核对两个文件的大小及 SHA-256，`media-index.json` 按动作 ID 关联本次图集摘要和两个成片路径。替换图集后可用 `--ids` 单独导出受影响项，再用 `--index-only` 验证全库。`verify_native_media.py` 从实际图集独立重新计算标准 Y、U、V、alpha，再用 libvpx 解码实际文件比对四个平面的全序列。

## 从空目录复跑核验

首次制作或设计新动作时使用上面的 RIFE 生产命令。CUDA 半精度重新推理能选出相同的相位和原画保护区，生成的过渡像素可能有数值差异。发行时用 `freeze` 留下已核验的过渡图块；`restore` 用 CPU 从原版图集、原待机、核准的 17 和这些图块逐帧重建。图块只包含待机守卫和原动作之间的插值帧。命令要求新的空输出目录。恢复时重编码图集，并核对每页物理摘要和每条完整 RGBA 数据。

```powershell
python benchmarks/dynamic_proportion/recover_handoffs.py freeze `
  --catalog D:/资产/活动待机版/catalog.json --pack D:/复跑输入/approved-handoffs.zip
python benchmarks/dynamic_proportion/recover_handoffs.py restore `
  --source-catalog benchmarks/sources/catalog-v1.json --source-atlas D:/资产/旧版图集 `
  --references D:/复跑输入 --pack D:/复跑输入/approved-handoffs.zip `
  --out D:/资产/空目录重建版
python benchmarks/dynamic_proportion/verify_reproduction.py `
  --source-catalog benchmarks/sources/catalog-v1.json --source-atlas D:/资产/旧版图集 `
  --selected D:/资产/活动待机版/catalog.json `
  --reproduced D:/资产/空目录重建版/catalog.json --out D:/资产/制作复跑核验.json
```

`verify_reproduction.py` 对照两个目录的完整索引、每张图集的物理文件、逐动作整段 RGBA 摘要、原画保护区和进入与恢复的相位。它另从原版与选定版解码 60、80 的下部道具区域，统计整帧保护区以外仍逐像素一致的帧数。

单独量化新 GPU 推理与选定版的数值差异时，先将 `build_candidates.py` 输出到另一空目录，然后运行以下命令。它逐帧核对每段守卫和原画，并分别记录不同的插值帧数、人物可见区域平均色差及最坏单通道色差。

```powershell
python benchmarks/dynamic_proportion/measure_inference_variation.py `
  --selected D:/资产/活动待机版/catalog.json --trial D:/资产/重新推理版/catalog.json `
  --out D:/资产/CUDA裸推理复跑差异.json
```
