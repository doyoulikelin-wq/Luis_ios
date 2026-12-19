# 癸癸仓库维护

每次提交都在根 README.md 的「更改日志」最上方新增一条 `- YYYY-MM-DD · 内容`，写清改了什么和验证结果。一次提交用一条独立记录，保留旧记录。每次更新都推送 GitHub，核对当前分支远端提交与本地 HEAD 相同，不能以仅本地提交结束。

首次使用本工作区运行 `git config --local core.hooksPath .githooks`。本机需要 Python 3、Git、已登录的 GitHub CLI。普通 `git commit` 会检查日志并自动推送。主分支先将同一个提交推到临时检查分支，GitHub Actions 逐项检查通过后再快进 main。失败时本地提交仍保留，修复原因后用 `python3 .githooks/publish.py` 重试。不要强推或绕过检查。其他电脑也要启用钩子。

GitHub 的 main 已要求通过 `README changelog` 检查。本地发布钩子等待同一提交的 `README changelog`、`Guigui contracts` 和 `Guigui Swift` 全部成功。分支后续推送会重新检查相对 main 的全部提交。网站或未装钩子的客户端可提交到独立分支，待检查通过后合入 main。

癸癸前端在 [Guigui/](Guigui/README.md)。同仓库的 [问道](ios/README.md) 独立保留。调整共同历法、形状或对话协议时同步核对 [Luis_alg](https://github.com/doyoulikelin-wq/Luis_alg)。按前端说明运行相应测试。禁止提交后台、账户、签名私钥、安装包、验收截图或用户数据。提交代码与安装、分发和审核分开执行。
