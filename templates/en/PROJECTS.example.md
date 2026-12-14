# Orca Multi-Project Registry (PROJECTS.md)

> **Global Convention**: This file lives in the Orca bots root (`~/.orca/bots/PROJECTS.md`). Every bot (`chief`, `reviewer`, `docs`, `shipper`, `patrol`) reads it via the relative path `../PROJECTS.md`, and the automation/precheck scripts parse its structured headers directly.
>
> **Human + Machine-Readable Format**: Each project begins with `### project: <project_id>`, followed by `- \`key\`: \`value\`` metadata lines (examples inside fenced code blocks are ignored by scripts). Never act on unregistered or non-`active` projects without Owner confirmation.

---

## 1. Global Defaults

- `worker_spec_template`: `../templates/WORKER_SPEC_TEMPLATE.md`
- `default_dev_agent`: `<DEV_AGENT>`
- `default_dev_model`: `<DEV_MODEL>` (Orca requires `--model` whenever `--effort` is passed; omitting `--model` falls back to the agent's default model/effort)
- `default_dev_effort`: `<DEV_EFFORT>`
- `windows_shell`: `pwsh` (PowerShell 7+ required; legacy Windows PowerShell 5.x is rejected—stop and ask the user to install PowerShell 7+)
- `unix_shell`: `bash` / `zsh` (macOS / Linux)
- `command_chaining`: `&&` (portable across `pwsh 7+` and `bash`/`zsh`)
- `cross_model_review`: `required` (`reviewer` must use a different model/engine than the Dev Worker)
- `default_external_kb`: `openviking` (only `openviking-memory` is supported by default; any other knowledge base requires manual customization)

---

## 2. Registered Projects

### project: example-oss-app

- `status`: `active`
- `security_domain`: `oss-github`
- `orca_repo`: `example-oss-app`
- `local_path`: `~/workspace/example-oss-app`
- `host_platform`: `github`
- `remote_repo`: `owner/example-oss-app`
- `cli`: `gh`
- `base_branch`: `main`
- `dev_agent`: `<DEV_AGENT>` (optional project override; inherits `default_dev_agent` if omitted)
- `dev_model`: `<DEV_MODEL>` (optional project override; inherits `default_dev_model` if omitted)
- `dev_effort`: `<DEV_EFFORT>` (optional project override; inherits `default_dev_effort` if omitted)
- `dev_review_pr`: `enabled`
- `docs_auto_check`: `enabled`
- `docs_external_kb`: `openviking`
- `patrol_github`: `enabled`
- `github_release`: `enabled`

**Tech Stack & Layers**
- Backend: `backend/` (e.g., Go / Rust / Node.js)
- Frontend: `frontend/` (e.g., React / TypeScript / pnpm)

**Local Gate Commands (`pwsh 7+` / `bash`)**
- Backend: `cd backend && go vet ./... && go test -race ./...`
- Frontend: `cd frontend && pnpm run typecheck && pnpm run build`

**Review Focus (for `reviewer`)**
- Check error handling, race conditions, resource leaks, and ensure no real tokens/secrets enter code or logs;
- Verify cross-layer contract and type alignment.

**Documentation Mapping (for `docs`)**
- Architecture / layout changes -> `docs/architecture.md`
- API / IPC contract or config changes -> `docs/api-contract.md`
- User-facing features, install, or build commands -> `README.md` (and localized READMEs)
- External KB sync: when `docs_external_kb` is `openviking`, sync only major architectural decisions, contract updates, and release milestones to `openviking-memory`.

**GitHub Release Specification (for `shipper`, active only when `github_release: enabled`)**
- CI Workflow: `.github/workflows/ci.yml` (latest run on `base_branch` must be green)
- Release Workflow: `.github/workflows/release.yml` (triggered by pushing a `v*` tag)
- Version files that must stay in sync:
  1. `package.json` (`"version"`)
- Required Release assets:
  - Platform installers/archives and `SHA256SUMS.txt`

---

## 3. Template: Private / Intranet Repository (Move Out of Code Fence to Enable)

> Keeps `patrol_github` and `github_release` disabled by default so private repos never trigger public GitHub automation.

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

**Local Gate Commands**
- Build & Test: `mvn test-compile && mvn test`

**Review Focus**
- Never touch production configs, database writes, or unauthorized deployment scripts;
- Verify DTO boundaries, transaction safety, and null checks.

**Documentation Mapping**
- Repository docs: `README.md`, `docs/**`
- Non-OpenViking external doc platforms require manual tool & rule configuration.
```
