# Orca 多项目共享登记表（PROJECTS.md）

> **全局约定**：本文件部署在 Orca Bot 根目录（`~/.orca/bots/PROJECTS.md`）。所有 Bot（`chief`、`reviewer`、`docs`、`shipper`、`patrol`）通过相对路径 `../PROJECTS.md` 读取，自动化与巡检脚本也会直接解析本文件的项目区块与键值开关。
>
> **人机两读格式约定**：每个项目以 `### project: <project_id>` 开头，其后采用 `- \`key\`: \`value\`` 单行键值声明（代码块内的示例会被脚本忽略）。未登记或 `status` 非 `active` 的项目，严禁越权执行。

---

## 一、全局默认参数

- `worker_spec_template`: `../templates/WORKER_SPEC_TEMPLATE.md`
- `default_dev_agent`: `<DEV_AGENT>`
- `default_dev_model`: `<DEV_MODEL>`（Orca 要求传入 `--effort` 时必须同时指定 `--model`，留空会导致 `--effort` 失效并回退到 Agent 默认模型）
- `default_dev_effort`: `<DEV_EFFORT>`
- `windows_shell`: `pwsh` (要求 PowerShell 7+，拒绝 Windows PowerShell 5.x；如本机仅装有 PS 5，必须停止并提示用户安装 PowerShell 7+)
- `unix_shell`: `bash` / `zsh` (macOS / Linux)
- `command_chaining`: `&&`（在 `pwsh 7+` 与 `bash`/`zsh` 下均可通用）
- `cross_model_review`: `required`（`reviewer` 必须与执行开发的 Worker 使用不同模型/引擎）
- `default_external_kb`: `openviking`（仅默认支持 `openviking-memory`；如需联动其他知识库或文档平台，请手动补充工具与规则）

---

## 二、项目登记清单

### project: example-oss-app

- `status`: `active`
- `security_domain`: `oss-github`
- `orca_repo`: `example-oss-app`
- `local_path`: `~/workspace/example-oss-app`
- `host_platform`: `github`
- `remote_repo`: `owner/example-oss-app`
- `cli`: `gh`
- `base_branch`: `main`
- `dev_agent`: `<DEV_AGENT>`（可选，项目级覆盖；未填时继承全局 `default_dev_agent`）
- `dev_model`: `<DEV_MODEL>`（可选，项目级覆盖；未填时继承全局 `default_dev_model`）
- `dev_effort`: `<DEV_EFFORT>`（可选，项目级覆盖；未填时继承全局 `default_dev_effort`）
- `dev_review_pr`: `enabled`
- `docs_auto_check`: `enabled`
- `docs_external_kb`: `openviking`
- `patrol_github`: `enabled`
- `github_release`: `enabled`

**技术栈与分层**
- Backend：`backend/`（示例：Go / Rust / Node.js）
- Frontend：`frontend/`（示例：React / TypeScript / pnpm）

**本地门禁命令（`pwsh 7+` / `bash` 通用）**
- Backend：`cd backend && go vet ./... && go test -race ./...`
- Frontend：`cd frontend && pnpm run typecheck && pnpm run build`

**审查重点（供 `reviewer` 核查）**
- 核查错误传播、并发竞态、资源释放，以及严禁将真实 Token / Secret 写入代码或日志；
- 核查前后端接口类型定义与契约文档一致性。

**文档映射表（供 `docs` 核查）**
- 架构或目录结构变化 → `docs/architecture.md`
- 接口协议或配置项变化 → `docs/api-contract.md`
- 用户可见功能、安装或构建命令变化 → `README.md`（及对应多语言 README）
- 外部知识库联动：当 `docs_external_kb` 为 `openviking` 时，仅将重大架构决策、核心契约变更与版本里程碑沉淀到 `openviking-memory`。

**GitHub 发版规范（供 `shipper` 核查，仅 `github_release: enabled` 时生效）**
- CI Workflow：`.github/workflows/ci.yml`（默认分支最新 CI 必须全绿）
- Release Workflow：`.github/workflows/release.yml`（推送 `v*` Tag 触发）
- 必须保持一致的版本号文件：
  1. `package.json`（`"version"`）
- Release 验收必备资产：
  - 各目标平台安装包与 `SHA256SUMS.txt`

---

## 三、预留模板：内网 / 私有仓库项目（接入时移出代码块并补全）

> 以下示例默认关闭 `patrol_github` 与 `github_release`，确保私有/内网项目不会触发公网 GitHub 巡检或自动打 Tag 发版。

```markdown
### project: example-private-service

- `status`: `disabled`
- `security_domain`: `private-intranet`
- `orca_repo`: `example-private-service`
- `local_path`: `~/workspace/example-private-service`
- `host_platform`: `gitlab`
- `remote_repo`: `group/example-private-service`
- `cli`: `glab`
- `base_branch`: `main`
- `dev_agent`: `<DEV_AGENT>`
- `dev_model`: `<DEV_MODEL>`
- `dev_effort`: `<DEV_EFFORT>`
- `dev_review_pr`: `enabled`
- `docs_auto_check`: `manual`
- `docs_external_kb`: `none`
- `patrol_github`: `disabled`
- `github_release`: `disabled`

**本地门禁命令**
- Build & Test：`mvn test-compile && mvn test`

**审查重点**
- 严禁触碰生产环境配置、数据库写操作或未经授权的部署脚本；
- 严格检查接口 DTO 边界、事务一致性与空值防护。

**文档映射表**
- 仓库文档：`README.md`、`docs/**`
- 其他文档平台（非 OpenViking）：需由用户手动配置对应工具与同步规则。
```
