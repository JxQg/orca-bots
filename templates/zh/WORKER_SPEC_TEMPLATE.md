# 开发专家 Worker 派单 Spec 模板

> 本模板部署在 `~/.orca/bots/templates/WORKER_SPEC_TEMPLATE.md`，供 `chief` 在调用 `orca orchestration worker-start --worktree new-child --repo <orca_repo> --spec-file <path>` 时填充。每个 Spec 必须自包含，确保短命 Worker 一次清晰交付。

```markdown
# 任务标题
[<project_id>] <简明任务目标>

## 1. 背景与目标
- 来源：Owner 指令 / GitHub Issue #<num> / 验收退回修复
- 关联 Item：#<item_id>
- 验收标准（done-means）：
  1. <可验证条件 1>
  2. <可验证条件 2>

## 2. 改动边界与约束
- 目标仓库：<orca_repo>（基线分支：<base_branch>）
- 允许修改的目录/文件：<明确列出范围>
- 禁止修改的范围：<明确排除无关模块、版本号、无关配置等>
- 安全与契约约束：
  - 如修改跨层接口/契约，必须同步更新对应类型定义并注明对文档的影响；
  - 严禁在代码、测试或日志中写入真实密钥、Token 或凭证。

## 3. 运行环境与必跑门禁命令
- **Shell 要求**：
  - Windows 必须使用 **PowerShell 7+（`pwsh`）**；若当前环境仅为 Windows PowerShell 5.x，立即停止并提示用户安装 PowerShell 7+（`winget install Microsoft.PowerShell`），不要强行降级执行。
  - macOS / Linux 使用标准 `bash` / `zsh`。
- 必跑本地门禁（取自 `../PROJECTS.md` 对应受影响层）：
  1. <命令 1>
  2. <命令 2>

## 4. 交付物与汇报要求
- 在当前 worktree 功能分支完成原子、清晰的 `git commit`（**禁止 push、禁止建 PR、禁止合并到基线分支**）。
- 如遇门禁失败且在当前范围无法修复，如实上报失败命令与日志，禁止跳过测试或伪造通过。
- 完成时通过 `worker_done` 返回结构化报告，必须包含：
  1. 当前分支名、worktree 路径与最新 commit SHA；
  2. 改动文件清单与核心逻辑说明；
  3. 每条验证命令的真实执行命令、退出码与关键结果摘要；
  4. 是否影响对外文档或接口契约（供后续 `reviewer` 与 `docs` 参考）。
```
