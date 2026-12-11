# Ephemeral Dev Worker Spec Template

> Deployed to `~/.orca/bots/templates/WORKER_SPEC_TEMPLATE.md`. `chief` fills this template when invoking `orca orchestration worker-start --worktree new-child --repo <orca_repo> --spec-file <path>`. Each spec must be self-contained.

```markdown
# Task Title
[<project_id>] <Concise task goal>

## 1. Context & Goal
- Source: Owner request / GitHub Issue #<num> / Review rework
- Linked Item: #<item_id>
- Done-means (verifiable acceptance criteria):
  1. <Verifiable condition 1>
  2. <Verifiable condition 2>

## 2. Edit Boundaries & Constraints
- Target repo: <orca_repo> (base branch: <base_branch>)
- Allowed paths: <Explicit directories/files>
- Forbidden paths: <Unrelated modules, version bumps, unrelated configs>
- Security & contract constraints:
  - If cross-layer contracts/interfaces change, update matching type definitions and note doc impact.
  - Never commit or log real secrets, tokens, or credentials.

## 3. Shell & Required Local Gate Commands
- **Shell requirement**:
  - On Windows, **PowerShell 7+ (`pwsh`)** is mandatory. If only legacy Windows PowerShell 5.x is available, stop immediately and instruct the user to install PowerShell 7+ (`winget install Microsoft.PowerShell`).
  - On macOS / Linux, use standard `bash` / `zsh`.
- Required local gates (from `../PROJECTS.md` for affected layers):
  1. <Command 1>
  2. <Command 2>

## 4. Deliverables & Reporting
- Make clean, atomic `git commit`(s) on the current worktree branch (**never push, never open a PR, never merge into the base branch**).
- If a gate fails and cannot be resolved within scope, report the exact command and failure output—never skip checks or fabricate passes.
- Return a structured `worker_done` report containing:
  1. Branch name, worktree path, and HEAD commit SHA;
  2. Changed file list and concise summary of changes;
  3. Exact verification commands run, exit codes, and key output;
  4. Whether docs or contracts are affected (for `reviewer` and `docs`).
```
