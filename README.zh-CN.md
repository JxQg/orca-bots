# Orca 多项目通用 Bot 套件

[English](./README.md) | [简体中文](./README.zh-CN.md)

一套面向 **Orca 客户端**的可移植、多项目通用 Bot 自动化闭环方案（**5 个常驻 Bot + 1 套短命开发 Worker 模板**），内置严格权限隔离、跨模型验收、三道人工门禁以及零 Token GitHub 巡检预检机制。

所有共享配置与脚本由安装脚本统一部署至 Orca Bot 根目录（`~/.orca/bots/`），每个 Bot 均通过相对路径 `../PROJECTS.md` 读取共享项目表，**零硬编码路径、零私有项目耦合**，开箱兼容 **Windows（PowerShell 7+）** 与 **macOS / Linux**。

---

## 一、角色架构与三道人工门禁

### 角色拓扑

| 角色标识 | 作用范围 | 核心职责与权限边界 | 引擎/模型建议（创建卡片自选） |
| :--- | :--- | :--- | :--- |
| `chief` | 跨项目通用 | 总控统筹 + 工单分诊：维护 `bot item`、拆解任务、派发开发 Worker；**严禁直接修改业务代码** | 强规划 / 综合推理模型 |
| 开发 Worker | 短命按需拉起 | 由 `chief` 在独立 `git worktree`（`--worktree new-child`）拉起，改代码、跑本地门禁并提交分支，干完销毁 | 强编码模型（如 Codex 高 effort） |
| `reviewer` | 跨项目通用 | 独立只读验收专家：审查 `git diff` 与门禁验证证据，输出 `PASS` / `CHANGES_REQUESTED`；**严禁改代码或提交** | **必须与开发 Worker 跨模型** |
| `docs` | 跨项目通用 | PR 合并后自动核查文档影响；仅改文档并走文档 PR；重大决策按项目开关可选同步 OpenViking（`openviking-memory`） | 强长文总结与技术写作模型 |
| `shipper` | PR 全项目通用<br>发版按白名单 | 交付发布官：提规范 PR/MR + `watch-pr` 盯 CI；白名单 GitHub 项目支持两段式发版；**严禁擅自 Merge 或未批打 Tag** | 严谨执行型模型 |
| `patrol` | 仅 GitHub 白名单 | 轻量只读仓库增量巡检（通过本机 `gh` 零 Token 预检捕获 Issue 新增/新评论、PR 新提交/新评论/新合并/冲突与 CI 失败，不依赖 `@bot` 提及）；**绝对只读，绝不碰服务器与数据库** | 轻量省 Token 模型 |

### 三道人工门禁闭环

```text
GitHub 变更（Issue 新内容/PR 新提交/PR 合并/CI 失败）
      │
      ▼（每 5 分钟本机 gh 零 Token 增量预检，无需 @bot）
  [patrol 只读核实] ──► handoff ──► [chief 分诊/路由] ─► [门禁 #1: 新 Issue 方案待 Owner 确认]
                                               ▲
Owner 对话直接提需求 ──────────────────────────┘
                                               │
                                               ▼
                         拉起短命 [开发 Worker]（独立 git worktree）
                                               │
                                               ▼
                             [reviewer 跨模型只读验收]
                              ├─ CHANGES_REQUESTED ─► 退回原开发 Worker 修复
                              ▼ PASS
                       [shipper 创建 PR + 挂载 watch-pr]
                                               │
                                               ▼
                        [门禁 #2: CI 全绿，等待 Owner 审批合并]
                                               │ Owner 合并入基线分支
                     ┌─────────────────────────┴─────────────────────────┐
                     ▼                                                   ▼
          [docs 核查文档影响]                                  Owner 发起发版指令
          └─ 必要时提文档 PR / 可选同步 OpenViking                       │
                                                                         ▼
                                                           [shipper 生成预发布审批单]
                                                                         │
                                                                         ▼
                                                       [门禁 #3: Owner 明确回复确认]
                                                                         │
                                                                         ▼
                                              推送 v* Tag ─► Release Workflow ─► 核验产物
```

---

## 二、环境前提

- 已安装并运行 **Orca 客户端**（具备 `orca` CLI）。
- GitHub 项目需已登录 **GitHub CLI（`gh`）**；若接入内网 GitLab 项目需具备 **`glab`**。
- **Windows 强制要求 PowerShell 7+（`pwsh`）**：本套件拒绝在旧版 Windows PowerShell 5.x 下运行，如检测到 PS 5 会直接中止并提示安装 `pwsh 7+`。
  - 推荐安装：`winget install Microsoft.PowerShell`
  - 官方下载：https://aka.ms/powershell
- **macOS / Linux**：系统自带 `bash` 即可运行（无需额外安装 PowerShell）。
- **外部知识库说明**：默认仅原生支持 **OpenViking（`openviking-memory`）**（按项目开关启用）；如需联动其他知识库或文档平台，请按需手动扩展 `PROJECTS.md` 与 `docs/SOUL.md`。

---

## 三、目录结构

```text
.
├── README.md                              # 英文说明
├── README.zh-CN.md                        # 简体中文说明（本文件）
├── LICENSE                                # MIT 开源协议
├── bots/
│   ├── zh/{chief,reviewer,docs,shipper,patrol}/SOUL.md
│   └── en/{chief,reviewer,docs,shipper,patrol}/SOUL.md
├── templates/
│   ├── zh/
│   │   ├── PROJECTS.example.md            # 人机两读项目登记表模板
│   │   └── WORKER_SPEC_TEMPLATE.md        # 开发 Worker 派单 Spec 模板
│   └── en/
│       ├── PROJECTS.example.md
│       └── WORKER_SPEC_TEMPLATE.md
└── scripts/
    ├── install.ps1 / install.sh           # 安全增量部署到 ~/.orca/bots/
    ├── propose-bots.ps1 / propose-bots.sh # 输出发给 chief 的 Bot 创建提案命令
    ├── precheck-github-patrol.ps1 / .sh   # 零 Token 预检脚本（自动读 ../PROJECTS.md）
    └── setup-automations.ps1 / .sh        # 幂等 upsert 自动化规则（自动读 PROJECTS.md）
```

---

## 四、快速上手

### 第 1 步：在 Orca 客户端创建 5 个 Bot
1. 在 Orca UI 新建第一个 Bot 命名为 **`chief`**，并在创建卡片上自行选择引擎和模型。
2. 在 `chief` 聊天中连接 GitHub Connector（触发 `orca bot connectors --offer github`）。
3. 用 UI 手动新建其余 4 个 Bot（`patrol`、`reviewer`、`docs`、`shipper`），或运行提案打印脚本把命令贴给 `chief` 弹卡片创建（引擎/模型留空，创建卡片上手动选择）：
   - **Windows (`pwsh 7+`)**：`pwsh -File ./scripts/propose-bots.ps1 -Lang zh`
   - **macOS / Linux**：`bash ./scripts/propose-bots.sh --lang zh`
4. 按最小权限配置连接器与工具：
   - **本机 `gh` 认证（必选）**：`patrol`、`chief`、`docs`、`shipper` 的 GitHub 增量监测与操作均基于本机已登录的 `gh` CLI，**不需要在 GitHub 评论里 `@bot`**，也无需强制绑定 Orca GitHub Connector。
   - **GitHub Connector（可选）**：仅当你希望使用 `watch-pr` 原生事件推送、安全告警推送（`--with-connector-events`）或在 GitHub 评论中直接 `@bot` 时按需连接。
   - `docs`：如需知识沉淀，保留 `openviking-memory` 工具权限。
   - `patrol`：严格只读，**不要**挂载数据库或服务器 SSH 工具。

### 第 2 步：一键安全部署到 `~/.orca/bots/`

- **Windows (`pwsh 7+`)**：
  ```powershell
  pwsh -File ./scripts/install.ps1 -Lang zh -DryRun
  pwsh -File ./scripts/install.ps1 -Lang zh
  ```
- **macOS / Linux**：
  ```bash
  bash ./scripts/install.sh --lang zh --dry-run
  bash ./scripts/install.sh --lang zh
  ```

安全增量部署策略：
- 仅当 `~/.orca/bots/PROJECTS.md` 不存在时才从模板初始化，**永不覆盖你已维护的项目登记表**。
- 仅同步已创建的 Bot 目录（未创建的仅提示跳过）；更新已有 `SOUL.md` 前自动备份为 `SOUL.md.bak`。
- 自动把 `WORKER_SPEC_TEMPLATE.md` 和对应平台的零 Token 预检脚本部署到 `~/.orca/bots/templates/` 与 `~/.orca/bots/scripts/`。

### 第 3 步：编辑 `~/.orca/bots/PROJECTS.md`
打开 `~/.orca/bots/PROJECTS.md`，填入你的默认开发 Worker 引擎与模型（`<DEV_AGENT>` / `<DEV_MODEL>` / `<DEV_EFFORT>`；支持在每个项目区块用 `dev_agent` / `dev_model` / `dev_effort` 覆盖全局默认）以及你的真实项目段落。

`PROJECTS.md` 采用**人机两读**的标准键值格式——Bot 和脚本均自动读取同一份文件，改一处全队生效。

### 第 4 步：注册/同步配套自动化规则（幂等 upsert）
先预览再执行；默认注册 `chief` 工作日早报与 `patrol` 每 5 分钟零 Token 增量预检（无变化消耗 0 Token，有 Issue 新内容、PR 新提交、PR 合并、冲突或 CI 失败时立即唤醒 `patrol` 核查并转发 `chief`）。如需自定义间隔可传 `-PatrolCron` / `--patrol-cron`，如需额外监听 Connector 安全告警可加 `-WithConnectorEvents` / `--with-connector-events`：

- **Windows (`pwsh 7+`)**：
  ```powershell
  pwsh -File ./scripts/setup-automations.ps1 -Lang zh -DryRun
  pwsh -File ./scripts/setup-automations.ps1 -Lang zh
  ```
- **macOS / Linux**：
  ```bash
  bash ./scripts/setup-automations.sh --lang zh --dry-run
  bash ./scripts/setup-automations.sh --lang zh
  ```

### 第 5 步：跑一次最小闭环演练
在 **`chief`** 对话框中发送：

> 「对 `<project_id>` 做一次最小闭环演练：检查 `README.md` 与配置文件里的版本号和构建命令是否一致。如有出入，按标准 SOP 走完建 Item → 派开发 Worker 在独立 worktree 修改 → 交 `reviewer` 跨模型验收 → 交 `shipper` 提 PR 并挂 `watch-pr`，PR 就绪后停在门禁 #2 等我审批合并。」

---

## 五、后续新增项目

1. 在 Orca 中添加目标仓库（用 `orca repo list` 确认 `orca_repo` 名称）。
2. 在 `~/.orca/bots/PROJECTS.md` 追加一段标准项目卡片，并按需设置 `patrol_github`、`github_release`、`docs_auto_check` 开关。
3. 重跑 `setup-automations.ps1` / `setup-automations.sh` 刷新白名单监听即可，**无需改动任何 `SOUL.md`**。
