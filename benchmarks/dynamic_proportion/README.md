# 用活动待机验收人物比例

本流程对应 DPSK 道士装 01「待机呼吸休闲」及其余 114 个动作。参照源是 11 月 30 日发布、会向左右看再转回正面的旧 01。03「东张西望」本身也作为待检动作。统一筛查相位、修复实际选择的相位、人工接受过的动作是三种不同的证据。

## 筛查与验收顺序

1. **复原原版。** 按 640 × 360、24 fps 的实际播放顺序校验并解码透明图集。在一套固定坐标中比较“旧 01 F59 → 待机 F60 所在接点 → 动作 → 待机 F60”。首先看直接接入旧成片时的变化，再看动作内段相对待机的变化。另存按原目录 F0 接入时的结果。
2. **固定量法。** 在近正脸上测头部横宽、发冠到下巴的高度和下颊横宽。沿实际时间顺序找至少 4 个连续可用帧上同时出现的变化，比较倍率及头宽/头高。宽袖、针线、张嘴和转身都能改变单个轮廓读数。原始筛查的内段窗口为距两端 16–35 帧，修复验收则从每个接点一直测到距接点 35 帧，包含刚开始的过渡。闭眼、遮脸不得自动记为正常。
3. **按动作接回正在播放的旧 01。** 旧 01 F60/F59 是所有动作的共同诊断参照。实际制作逐侧寻找头脸、手势及运动方向接近的活动相位。每个动作独立登记 `entry` 和 `resume`。播放器在前者进入动作，从后者续播待机。图集两端至少各两帧逐像素等于该处连续待机。动作中段的原始像素和时间轴另行核对。
4. **追查接缝内部。** 三时点检查独立比较首段、中段和内段，双向捕捉持续伸缩及“先变窄再撑开”。超过阈值时保存连续窗口、原生帧和图集指纹。再用固定画布逐条回看入场和退场，特别看闭眼、动作起势及道具出现前后的变化。真有额外伸缩时，改变活动相位或让短桥直接接向真实起势，复查下蹲、抬臂、前倾和道具出现的原始帧。规则、阈值和八个真实版本的回归记录见 [三时点体型复核](screening/README.md#三时点体型复核)。
5. **重新验证实际交付。** 重新打开图集，验证原生守卫、保护段、17 已核验母片、全部动作身份与时间。导出后逐条解码 MP4 和 WebM，核对帧率、帧数、透明度与画面。目视结论绑定具体动作 SHA-256，重导改变像素后必须用对应的新证据复核。历史记录中 21 的影子、36 的动作速度以及 93 的下颌属于其他审核维度。

固定的首轮阈值、原库指纹、17 及既有可接受对照在 `contract-v2.json`、`golden-controls.json`、`frozen-v2.json` 中。它们在批量重建之前入库。新增项目可用 `--new-population` 复用同一套尺度测试，保留其独立来源。[量法和全帧初筛](screening/README.md) · [重建算法及参考条件](PRODUCTION.md)

## 本机复跑

从仓库根目录运行。使用原 ComfyUI Python 环境，准备 FFmpeg（libvpx 和 libx264）、PyAV、NumPy、Pillow、OpenCV、PyTorch 与 safetensors。参考输入目录包含 `idle.npz`、`historical17.npz`、`approved17.npz`，每个文件的键为 `rgba`。程序按解压后的原始像素校验；模型与环境记录在输出的 `候选资产/production-environment.json`。

```powershell
$python = 'D:/guoxueapp/H3-runtime/venv/Scripts/python.exe'
$out = 'D:/guoxueapp/outputs/动态比例复筛与修复'
$sourceAtlas = 'D:/guoxueapp/大肥鱼道长/H3余下全部'
$comfy = 'D:/guoxueapp/H3-runtime/ComfyUI'
$weights = 'D:/guoxueapp/H3-runtime/temp/zero-seam/rife_v4.26.safetensors'
$ffmpeg = 'C:/Users/lin/AppData/Local/Temp/dpsk-taoist-preview/ffmpeg.exe'
& $python benchmarks/dynamic_proportion/workflow.py screen --source-atlas $sourceAtlas --out $out
& $python benchmarks/dynamic_proportion/workflow.py build --source-atlas $sourceAtlas --out $out --comfy $comfy --weights $weights
& $python benchmarks/dynamic_proportion/workflow.py check --source-atlas $sourceAtlas --out $out --font C:/Windows/Fonts/msyh.ttc
& $python benchmarks/dynamic_proportion/workflow.py release --source-atlas $sourceAtlas --out $out --font C:/Windows/Fonts/msyh.ttc --ffmpeg $ffmpeg
```

要精确恢复本次已验收的画面，可在全新的输出目录运行以下命令。它从原图集取出动作本体，从原始旧 01 取回相邻活动帧，再补上已核验的无损接缝。每页与每条动作都有校验。重新用 GPU 推理适合生成新的接法，半精度插帧重复运行时像素可能变化，新图集仍须接受完整复核。

```powershell
& $python benchmarks/dynamic_proportion/workflow.py restore --source-atlas $sourceAtlas --references "$out/复跑输入" --out D:/资产/精确恢复
```

全流程命令 `all` 可加 `--handoff-pack "$out/复跑输入/approved-handoffs.zip"` 和相应的 `--references`，以已核验接缝复现本版再验收、导出、打包。已发行资产、趋势记录、验收报告和接缝还原包的校验值见 [本轮发行指纹](release-v2.json)。

`check` 输出固定裁切证据、三时点趋势和机器复核。首次制作的新版本由审核者把实际观察存入输出根目录的 `逐项目视判定.json`，按动作号记录 `candidate_sha256`、`decision`、`finding`、`evidence`。三时点有信号的动作还必须附有 `trajectory_finding`，注明哪一帧的什么动作解释了这次读数。发行逐项验证指纹、证据文件及判定。可用 `--decisions` 指定文件。本版本的 114 条目视结论保存在 [reviewed-v2.json](reviewed-v2.json)，仅用于图集指纹完全一致的旧版复跑。相同已核验输入可以用 `all` 按顺序复跑。重做个别动作时，通过 `build_candidates.py --ids` 和 `production-overrides.json` 定位。

每版交付有逐条前后对照表、带动作索引的图集、MP4、透明 WebM，以及按文件真实散列打包的本地 ZIP。原基准、两轮用户反馈、旧发行文件各自保留。复核网页可同步播放统一 F60 对照及采用实际新相位的版本。[启动逐动作比对](../../tools/proportion_review/README.md)

## 这轮筛查抓到了什么

在固定的旧 01 活动相位 F60 上，头宽约 136 像素。把原发行的 114 条成片直接接在这里，都会先回到约 121 像素宽的旧接点。这个约 11% 的落差解释了换用活动待机时看到的第一下收缩。单独看旧成片内部，三时点规则在 29 条中检出值得查看的变化。相位、伸手、转身及真实道具都会影响投影，命中需要结合帧序裁决。

| 动作 | 观察到的关键证据 | 修复及复判 |
| --- | --- | --- |
| 17 穿针乞巧 | 原发行进场 F2、14、19 的头宽为 120、140、142 像素，同期冠颏高为 111、122、125 像素。 | 使用旧待机 F60 作为进入和恢复相位，保留经独立核验的 17 母片。进退两侧均通过三时点复筛。 |
| 64 吃饭·碗饭 | 第一版接法中 F0、14、19 的头宽为 136、118、133 像素。只看首帧和进入动作后的姿态会遗漏短暂收窄。 | 将短桥接到原片 F19。相同三帧的头宽为 136、134、133 像素。 |
| 110 被鼠标拖拽悬空反馈 | 第一版接法中 F0、15、21 的头宽为 137、127、139 像素。 | 修后为 137、138、139 像素，原动作的腾空、衣袖展开得以保留。 |
| 66、70 | 最终仅这两条仍被三时点规则标出，信号均在退场。 | 66 转肩俯身取食，70 张嘴张臂腾空。两条均已对照真实帧给出逐项裁决，保留原表演。 |

最终 114 条均有本轮逐项目视记录。31 条在三时点检查中至少有一侧因遮挡、侧头或窗口不稳定而无法取得完整测量。可查看输出目录的 `接缝趋势复筛/trajectory.csv`、`目视复核/index.html` 与 `114动作-修复前后对照.csv`，区分自动数值与目视观察。
