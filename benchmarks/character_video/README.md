# 重跑人物视频基准

在仓库根目录使用 Python 3.11 或更新版本。单测包含发行版真实的失败帧和正常对照；CI 只需仓库内的文件。复测自己的完整图集时需要已经安装或解包的全库素材。[缺陷分类和制作防错](../../docs/人物动画缺陷与验收.md) · [完整素材安装说明](../../README.md#数字资产)

```sh
python -m pip install -r benchmarks/character_video/requirements.txt
python benchmarks/character_video/verify_freeze.py
python -m unittest discover -s benchmarks/character_video
```

### 复现动作 93 和全库的验收状态

把下列命令中的 `ASSETS` 换成 v1 完整素材或 v1 ZIP 的解包目录。示例输出写入 `out`。以下命令可以逐条运行。复现 v1 时，第二条和第四条命令返回 1 是已记录的基线结果。

```sh
python benchmarks/character_video/jaw93.py --catalog benchmarks/sources/catalog-v1.json --atlas-root ASSETS --report out/jaw93.json --evidence out/jaw93.png
python benchmarks/character_video/review_batch.py --catalog benchmarks/sources/catalog-v1.json --assets ASSETS --out out/windows --event 93:74-77 --event 93:105-115 --reviews benchmarks/character_video/baselines/full-review-summary.json
python benchmarks/character_video/temporal.py --catalog benchmarks/sources/catalog-v1.json --root ASSETS --out out/temporal.json
python benchmarks/character_video/assess.py --catalog benchmarks/sources/catalog-v1.json --review out/windows/report.json --temporal out/temporal.json --jaw93 out/jaw93.json --out out/gate.json
```

- `jaw93.py` 输出每帧的额部定位、左右轮廓列数、疑似和失跟区间。要比较成片 MP4，可另装 `av`，运行 `python benchmarks/character_video/jaw93.py --preview preview.mp4 --expected-frames 130 --report out/preview93.json`。参数 130 对应本版 93；重定时的作品要给出实际计划帧数。图集模式自动取目录中的长度。专项是为本角色这一构图校准的。
- `review_batch.py` 按图集页 SHA-256、画布裁框和播放器顺序解码。默认在固定脸框内显示两端共享八帧之后／之前各 24 帧，可用 `--roi full` 或自定义裁框，也可以增加 `--event 编号:起帧-末帧`。输出 `index.html` 和逐帧复核模板。裁框或输入媒体改变后旧观察结论失效。为复现旧版失败应保持上述事件和默认裁框。
- `temporal.py` 检查整段的每个三帧窗。峰值格为 16×16 px；和前后帧都相差至少 28 级、首尾相差至多 8 级、同格不少于 32 个像素时，记录中间帧。另找至少三帧可见像素完全相同的区间。阈值按 8 位显示亮度定义。本版脉冲筛查提示较多，正常运动、眨眼、特效都可能出现。[筛查阈值](temporal-spec.json)
- `assess.py` 按 `failure-modes.json` 汇总 12 类。状态包含 `confirmed_defect`（确认缺陷）、`pending_review`（证据不完整）、`covered`（本版各适用类别均有覆盖）、`input_error`（输入异常）。文件指纹错误会拒绝放行。退出码 **0** 对应全部覆盖，**1** 对应确认缺陷或覆盖未完成，**2** 对应输入错误。某个局部窗口已经复核通过，只能证明这个窗口。
- 本次已冻结的 115 项逐项报告、所有亮度脉冲的帧号／坐标和最终类别判定见 [JSON 报告压缩包](baselines/reports-v1.zip)。[历史判定的复跑测试](test_published_gate.py) 直接读取压缩包，用当前程序重算判定。

### 录入人工覆盖

全片复核可向 `assess.py` 增加 `--annotations observations.json`。顶层字段为 `version: 1`、`rubric_version`、`catalog_sha256_lf`、`temporal_spec_sha256` 与 `items`。文件指纹取本次运行的报告。`items` 以动作编号为键，每项含 `atlas_digest` 和以类别 ID 为键的 `families`。每个类别填 `decision`、`reviewer`、`reason`、零基闭区间列表 `frames_inclusive`、`spatial_scope`、`evidence: {file, sha256}`，有候选时用 `candidate_dispositions` 记录实际复看的候选 ID 和理由。证据文件使用相对于 observations.json 所在目录的路径。

`fail` 只需一帧并指认证据。`pass` 须在 `full_canvas` 范围覆盖整片，同时逐项解释候选；`not_applicable` 只可用于明确有适用条件的类目，例如该动作从头到尾没有手持道具。看不清或跟踪失效，应调出对应原帧人工确认；还看不清就保持待审。历史裁图不可用作全片所有类别的证据。[可执行的标注格式例子](test_assess.py) · [类别定义与正常对照](failure-modes.json)

动作 93 的面部复核另需在标注顶层填写 `jaw93_spec_sha256_lf`，取专项报告的 `spec_sha256_lf`。下颌规则更改后须重新裁决对应候选。

### 在制作端拦截修补越界

对同一时刻、同一画布的“局部修补前”和“修补后、编码前”导出无损 RGB 或 RGBA PNG。每帧提供一张黑白二值遮罩，白色是本次明确要求保持原样的可见区域。三个目录的帧文件名对应，例如 `104.png`。遮罩可以随帧移动。命令逐帧返回改变的保护区像素数和原坐标。改手、袖时保护脸；修脸时重新指定应保持的区域。正常相邻动画帧和有损编码帧要使用上面的时序／成片检查。

```sh
python benchmarks/character_video/protected_edit.py --before before --after after --masks masks --first 104 --last 104
```

E104 的历史素材在明确保护的 224 个下脸像素里改动了 82 个，返回 1；只恢复保护区并保留区域外修袖时返回 0。缺帧、不匹配的画布、无效遮罩返回 2。要在干净的仓库复现，进入 `benchmarks/character_video/fixtures/protected93`，将上面命令的脚本路径改为 `../../protected_edit.py`，用 `--after control` 可跑正常对照。[真实 PNG 输入与对照](fixtures/protected93) · [实际测量与上游复验方式](baselines/protected-edit-93.json)

### 基准版本与样本署名

`frozen-v1.json` 固定程序、阈值、标注、真实像素及本次运行摘要。文本以 LF 规范化，二进制按原字节计算 SHA-256。更改规则应另存版本，保留旧样本和旧判定供复跑。也可以用 `verify_freeze.py --legacy-contract 路径` 校验发行包原来的 `基准/contract.json`。角色、服装改编和衍生裁图沿用项目的署名及非商业相同方式共享条款。[素材署名](../../ASSET-LICENSE.md)
