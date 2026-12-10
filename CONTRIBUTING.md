# 贡献指南

这是 Rhine-Music-Database/Rhine-Music-Database-Flutter 的贡献指南文件。如果你想要提 issues 或 pull requests，请先阅读本指南。

## issue

issues 是用于报告 bug、请求新功能、分享经验等的渠道。请在提交 issues 之前先搜索已有的 issues，以避免重复提交。

目前本仓库不推荐使用 discussion 作为分享与讨论通道。

### bug

- 如果这是可通过固定操作稳定复现的问题，请详细描述复现路径，必要时附上图片或视频。
- 如果这是随机出现的问题，请描述数次问题出现时的情况（如概率、时间间隔等）并详细描述问题影响。
- 确保复现设备的网络通畅，避免遥测无法上传。

> "Troubleshooting any problem without the error log is like driving with your eyes closed."
> “在没有错误日志的情况下诊断任何问题无异于闭眼开车。”
> -- [Apache Official Docs](https://httpd.apache.org/docs/2.4/zh-cn/getting-started.html#logs)

### feat

- 你可以提出新功能的建议，但请确认是否有相同请求被否定的 issue 或 pull request 。
- 推荐详细描述新功能的实现，包括使用的技术栈、实现逻辑和参考项目等。

### request

- 详细描述请求，描述过于简单可能无法明确请求内容。

### other

- 做你认为正确的事。

## pull request

通常情况下应该直接向 mainline 分支提交 pull request ，并在 pull request 中详细描述修改内容，建议在每项修改后添加相关提交的 hash。
建议只 fork 主分支，克隆时稀疏检出且深度为 1。拉取后先运行一次完整构建。

# AI

- 允许使用任意形式的 AI 工具，但在此之前请确定你的算力来源可信并且模型能力可靠。
- 不允许使用 `豆包`、`豆包工作` 等由字节跳动提供的 AI 模型或工具。
- 建议使用独立会话或子代理审查修改结果，如果能人工审查是最好的。

## skill

- 本项目根目录有 `AGENTS.md`，确保在操作时该文件被正确引用，必要时可以更新该文件。
- 项目内置了一些 skills，如果你认为它们过时了可以提交 issue。

## agent

以下工具目录被准许进入本仓库：
- /.mnemon
- Codex
- Claude Code
- Pi

以下工具目录被禁止进入本仓库：
- WorkBuddy
- CodeBuddy
- Trae
- Zcode
- Cursor
- /.vscode
- /.dsh-progress

其他未声明的工具可以提 issue，特殊情况请在提交 pull request 时说明。





