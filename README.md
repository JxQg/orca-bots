# Orca Multi-Project Bots

[English](./README.md) | [简体中文](./README.zh-CN.md)

A portable, multi-project **Orca Bot** suite (**5 resident bots + 1 ephemeral dev worker template**) with strict permission isolation, cross-model verification, human approval gates, and zero-token GitHub patrol prechecks.

All shared files are deployed directly into your Orca bots root (`~/.orca/bots/`), so every bot references `../PROJECTS.md` via relative paths with **zero hardcoded paths or machine-specific assumptions** on both Windows (`pwsh 7+`) and macOS/Linux.

---

## Architecture

### Role Topology

| Role | Scope | Core Responsibility & Hard Boundaries | Recommended Engine Strategy (Pick on Card) |
| :--- | :--- | :--- | :--- |
| `chief` | Cross-project | Coordinator & ticket triage: manages `bot item`, breaks down tasks, dispatches dev workers; **never writes application code directly** | Strong planning / reasoning model |
| Dev Worker | Ephemeral (per-task) | Spawned by `chief` in an isolated `git worktree` (`--worktree new-child`), implements changes, runs local gates, commits branch, then terminates | Strong coding model (e.g., Codex high effort) |
| `reviewer` | Cross-project | Independent read-only verifier: reviews `git diff` and verification output, returns `PASS` or `CHANGES_REQUESTED`; **never edits tracked files or commits** | **Must differ from the Dev Worker model** |
| `docs` | Cross-project | Post-merge documentation & knowledge sync: checks doc impact, opens doc-only PRs, optionally syncs major decisions to OpenViking (`openviking-memory`) | Strong technical writing / summarization model |
| `shipper` | PRs: all projects<br>Release: GitHub allowlist | Delivery & release gatekeeper: opens structured PRs/MRs, runs `watch-pr`, and executes two-stage GitHub releases for allowlisted repos; **never auto-merges or tags without approval** | Disciplined execution model |
| `patrol` | GitHub allowlist only | Lightweight read-only incremental GitHub monitor via local `gh` zero-token precheck (new/updated issues, PR commits/reviews, merged PRs, conflicts, CI failures—no `@bot` mentions required); **zero writes, never touches servers or databases** | Lightweight / low-cost model |

### Three Human Approval Gates

```text
GitHub activity (Issue updates / PR commits / PR merges / CI failures)
      │
      ▼ (every 5 min local gh zero-token delta precheck, no @bot needed)
  [patrol read-only inspect] ──► handoff ──► [chief triage/route] ─► [Gate #1: Owner approves new Issue plan]
                                               ▲
Owner direct request ──────────────────────────┘
                                               │
                                               ▼
                         Spawn ephemeral [Dev Worker] (isolated git worktree)
                                               │
                                               ▼
                             [reviewer cross-model read-only review]
                              ├─ CHANGES_REQUESTED ─► send back to same Dev Worker
                              ▼ PASS
                        [shipper opens PR + attaches watch-pr]
                                               │
                                               ▼
                         [Gate #2: CI green, Owner approves & merges PR]
                                               │ merged to base branch
                     ┌─────────────────────────┴─────────────────────────┐
                     ▼                                                   ▼
          [docs checks doc impact]                            Owner requests release
          └─ doc PR / optional OpenViking sync                           │
                                                                         ▼
                                                       [shipper drafts Release Approval]
                                                                         │
                                                                         ▼
                                                   [Gate #3: Owner confirms release tag]
                                                                         │
                                                                         ▼
                                              Push v* tag ─► Release Workflow ─► Verify assets
```

---

## Prerequisites

- **Orca Desktop** installed and running (`orca` CLI available).
- **GitHub CLI (`gh`)** signed in (`gh auth status`) for GitHub projects; **GitLab CLI (`glab`)** if you add GitLab repos.
- **Windows**: **PowerShell 7+ (`pwsh`)** is required. Legacy Windows PowerShell 5.x is explicitly rejected by all `.ps1` scripts.
  - Install via winget: `winget install Microsoft.PowerShell`
  - Or download from: https://aka.ms/powershell
- **macOS / Linux**: Standard `bash` (3.2+) and `python3` or `jq` (used only if present; scripts include pure-shell fallbacks where applicable).
- **External Knowledge Base**: Defaults to **OpenViking (`openviking-memory`)** only when enabled per project. Any other knowledge base requires manual customization in `PROJECTS.md` / `docs/SOUL.md`.

---

## Repository Layout

```text
.
├── README.md                              # English guide
├── README.zh-CN.md                        # Simplified Chinese guide
├── LICENSE                                # MIT License
├── bots/
│   ├── en/{chief,reviewer,docs,shipper,patrol}/SOUL.md
│   └── zh/{chief,reviewer,docs,shipper,patrol}/SOUL.md
├── templates/
│   ├── en/
│   │   ├── PROJECTS.example.md            # Human + machine-readable registry template
│   │   └── WORKER_SPEC_TEMPLATE.md        # Dev worker task spec template
│   └── zh/
│       ├── PROJECTS.example.md
│       └── WORKER_SPEC_TEMPLATE.md
└── scripts/
    ├── install.ps1 / install.sh           # Deploy shared files & SOUL.md to ~/.orca/bots/
    ├── propose-bots.ps1 / propose-bots.sh # Print bot creation offers for chief
    ├── precheck-github-patrol.ps1 / .sh   # Zero-token patrol precheck reading ../PROJECTS.md
    └── setup-automations.ps1 / .sh        # Idempotent upsert of Orca automations from PROJECTS.md
```

---

## Quick Start

### 1. Create the 5 Bots in Orca
1. Create your first bot in Orca named **`chief`**, choosing your preferred agent/model on the card.
2. Connect GitHub in `chief`'s chat (`orca bot connectors --offer github`).
3. Create the remaining 4 bots (`patrol`, `reviewer`, `docs`, `shipper`) either directly in Orca UI or by printing the offer prompts and pasting them to `chief`:
   - **Windows (`pwsh 7+`)**: `pwsh -File ./scripts/propose-bots.ps1 -Lang en`
   - **macOS / Linux**: `bash ./scripts/propose-bots.sh --lang en`
4. Grant least-privilege connectors/tools:
   - **Local `gh` auth (required)**: Incremental GitHub detection and actions run via local signed-in `gh` CLI—**no `@bot` mentions required** and no mandatory Orca GitHub Connector dependency.
   - **GitHub Connector (optional)**: Connect only if you also want native `watch-pr` events, `github.security_alert` (`--with-connector-events`), or direct `@bot` replies in GitHub threads.
   - `docs`: optionally allow `openviking-memory` if you use OpenViking.
   - `patrol`: keep strictly read-only—do **not** attach database or SSH/server tools.

### 2. Deploy Shared Files & `SOUL.md` to `~/.orca/bots/`

- **Windows (`pwsh 7+`)**:
  ```powershell
  pwsh -File ./scripts/install.ps1 -Lang en -DryRun
  pwsh -File ./scripts/install.ps1 -Lang en
  ```
- **macOS / Linux**:
  ```bash
  bash ./scripts/install.sh --lang en --dry-run
  bash ./scripts/install.sh --lang en
  ```

Safety guarantees of `install`:
- Copies `PROJECTS.example.md` to `~/.orca/bots/PROJECTS.md` **only if it does not exist** (never overwrites your registry).
- Only updates bot directories that already exist under `~/.orca/bots/<name>/` and backs up any modified `SOUL.md` to `SOUL.md.bak`.
- Installs `WORKER_SPEC_TEMPLATE.md` and the platform precheck script into `~/.orca/bots/templates/` and `~/.orca/bots/scripts/`.

### 3. Register Your Projects in `~/.orca/bots/PROJECTS.md`
Edit `~/.orca/bots/PROJECTS.md` to fill in your default dev worker engine and model (`<DEV_AGENT>` / `<DEV_MODEL>` / `<DEV_EFFORT>`; individual project blocks can override them with `dev_agent` / `dev_model` / `dev_effort`) and add your active project block(s).

Because `PROJECTS.md` uses a structured **human + machine-readable** key-value header per project, both the bots and the automation/precheck scripts read from this single source of truth.

### 4. Register (or Update) Automations
Preview first, then apply (idempotent upsert by automation name). By default this registers `chief`'s weekday brief and `patrol`'s 5-minute zero-token delta precheck (0 tokens when idle; wakes `patrol` on new/updated issues, PR pushes, PR merges, conflicts, or CI failures and hands off to `chief`). Customize cadence with `-PatrolCron` / `--patrol-cron`, or opt into Connector security alerts with `-WithConnectorEvents` / `--with-connector-events`:

- **Windows (`pwsh 7+`)**:
  ```powershell
  pwsh -File ./scripts/setup-automations.ps1 -Lang en -DryRun
  pwsh -File ./scripts/setup-automations.ps1 -Lang en
  ```
- **macOS / Linux**:
  ```bash
  bash ./scripts/setup-automations.sh --lang en --dry-run
  bash ./scripts/setup-automations.sh --lang en
  ```

### 5. Run a Minimal End-to-End Dry Run
In **`chief`**'s chat, send a small, safe task:

> "Run a minimal loop drill on `<project_id>`: verify whether the version and build commands in `README.md` match the actual config files. If there is a mismatch, follow the standard SOP (create Item -> dispatch Dev Worker in an isolated worktree -> `reviewer` cross-model review -> `shipper` opens PR with `watch-pr`), and stop at Gate #2 for my merge approval."

---

## Adding New Projects Later

1. Add the repository to Orca (`orca repo list` to confirm `orca_repo`).
2. Append a new project block to `~/.orca/bots/PROJECTS.md` with its gates and feature toggles (`patrol_github`, `github_release`, `docs_auto_check`).
3. Re-run `setup-automations.ps1` / `setup-automations.sh` to refresh GitHub event listeners in place.

No `SOUL.md` edits required.
