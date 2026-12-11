#!/usr/bin/env bash
set -euo pipefail

# Idempotently create or update Orca automations from ~/.orca/bots/PROJECTS.md (macOS / Linux).
# Matches existing automations by name: runs `edit` if present, `create` otherwise.

LANG_CODE="zh"
BOTS_ROOT="${HOME}/.orca/bots"
DRY_RUN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --lang)
      LANG_CODE="${2:-}"
      shift 2
      ;;
    --bots-root)
      BOTS_ROOT="${2:-}"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--lang zh|en] [--bots-root <path>] [--dry-run]"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if [[ "$LANG_CODE" != "zh" && "$LANG_CODE" != "en" ]]; then
  echo "Invalid --lang '$LANG_CODE'. Expected 'zh' or 'en'." >&2
  exit 1
fi

resolve_orca_cli() {
  if [[ -n "${ORCA_CLI_COMMAND:-}" ]] && command -v "${ORCA_CLI_COMMAND}" >/dev/null 2>&1; then
    echo "${ORCA_CLI_COMMAND}"
    return
  fi
  if [[ "$(uname -s)" == "Linux" ]] && command -v orca-ide >/dev/null 2>&1; then
    echo "orca-ide"
    return
  fi
  if command -v orca >/dev/null 2>&1; then
    echo "orca"
    return
  fi
  if [[ -x "/Applications/Orca.app/Contents/Resources/bin/orca" ]]; then
    echo "/Applications/Orca.app/Contents/Resources/bin/orca"
    return
  fi
  echo "Orca CLI not found. Set ORCA_CLI_COMMAND or ensure Orca is installed." >&2
  exit 1
}

ORCA_BIN="$(resolve_orca_cli)"
PROJECTS_FILE="${BOTS_ROOT}/PROJECTS.md"
PRECHECK_SCRIPT="${BOTS_ROOT}/scripts/precheck-github-patrol.sh"

if [[ ! -f "$PROJECTS_FILE" ]]; then
  echo "PROJECTS.md not found: $PROJECTS_FILE. Run install.sh first." >&2
  exit 1
fi

parse_repos_by_flag() {
  local flag_key="$1"
  awk -v target_key="$flag_key" '
    function flush() {
      if (id != "" && status == "active" && host == "github" && remote != "" && flag_val == "enabled") {
        if (!seen[remote]++) {
          out = (out == "" ? remote : out "," remote)
        }
      }
    }
    BEGIN { fence = 0; id = ""; out = "" }
    /^[[:space:]]*```/ { fence = !fence; next }
    fence { next }
    /^###[[:space:]]+project:[[:space:]]*/ {
      flush()
      line = $0
      sub(/^###[[:space:]]+project:[[:space:]]*/, "", line)
      gsub(/[[:space:]]+$/, "", line)
      id = line; status = ""; host = ""; remote = ""; flag_val = ""
      next
    }
    id != "" && /^[[:space:]]*-[[:space:]]*`[A-Za-z0-9_]+`[[:space:]]*:[[:space:]]*`[^`]*`/ {
      split($0, parts, "`")
      k = parts[2]; v = parts[4]
      if (k == "status") status = v
      else if (k == "host_platform") host = v
      else if (k == "remote_repo") remote = v
      else if (k == target_key) flag_val = v
    }
    END { flush(); print out }
  ' "$PROJECTS_FILE"
}

ISSUE_REPOS="$(parse_repos_by_flag dev_review_pr)"
PATROL_REPOS="$(parse_repos_by_flag patrol_github)"
DOCS_REPOS="$(parse_repos_by_flag docs_auto_check)"

echo "=== Parsed PROJECTS.md (${PROJECTS_FILE}) ==="
echo "  Issue triage repos : ${ISSUE_REPOS:-(none)}"
echo "  Patrol repos       : ${PATROL_REPOS:-(none)}"
echo "  Docs auto-check    : ${DOCS_REPOS:-(none)}"

EXISTING_MAP=""
if list_json="$("${ORCA_BIN}" automations list --json 2>/dev/null || true)"; then
  if [[ -n "$list_json" ]] && command -v python3 >/dev/null 2>&1; then
    EXISTING_MAP="$(python3 -c 'import json,sys
try:
  data=json.loads(sys.stdin.read())
  res=data.get("result",{})
  items=res.get("automations") or res.get("items") or []
  for a in items:
    if a.get("name") and a.get("id"):
      print(f"{a[\x27id\x27]}\t{a[\x27name\x27]}")
except Exception:
  pass' <<< "$list_json")"
  elif [[ -n "$list_json" ]] && command -v jq >/dev/null 2>&1; then
    EXISTING_MAP="$(jq -r '(.result.automations // .result.items // [])[] | select(.id and .name) | "\(.id)\t\(.name)"' <<< "$list_json" 2>/dev/null || true)"
  fi
fi

lookup_automation_id() {
  local target_name="$1"
  while IFS=$'\t' read -r aid aname; do
    if [[ "$aname" == "$target_name" ]]; then
      echo "$aid"
      return
    fi
  done <<< "$EXISTING_MAP"
}

upsert_automation() {
  local bot="$1"
  local name="$2"
  shift 2
  local bot_dir="${BOTS_ROOT}/${bot}"
  if [[ ! -d "$bot_dir" ]]; then
    echo "[SKIP] Bot '${bot}' does not exist yet (${bot_dir}); skipped automation '${name}'."
    return
  fi

  local existing_id
  existing_id="$(lookup_automation_id "$name")"
  local cmd=()
  local action="CREATE"
  if [[ -n "$existing_id" ]]; then
    action="UPDATE (${existing_id})"
    cmd=("${ORCA_BIN}" automations edit "$existing_id" --name "$name" "$@")
  else
    cmd=("${ORCA_BIN}" automations create --bot "$bot" --name "$name" "$@")
  fi

  echo "=== [${action}] ${bot} :: ${name} ==="
  if [[ $DRY_RUN -eq 1 ]]; then
    printf '%q ' "${cmd[@]}"
    echo ""
  else
    "${cmd[@]}"
  fi
}

PRECHECK_CMD="bash \"${PRECHECK_SCRIPT}\""

if [[ "$LANG_CODE" == "en" ]]; then
  upsert_automation "chief" "Multi-Project Weekday Brief" \
    --trigger weekdays --time 09:00 --runs-in new --results-to chat \
    --prompt "Read ../PROJECTS.md and summarize open bot items across active projects, stalled workers, and pending approvals (Gate #1 plans, Gate #2 ready PRs, Gate #3 release briefs). If clear, reply with a single concise all-clear line."

  if [[ -n "$ISSUE_REPOS" ]]; then
    upsert_automation "chief" "GitHub Issue Auto-Triage" \
      --on "github.issue_opened in=${ISSUE_REPOS}" --runs-in new --results-to chat \
      --prompt "Read ../PROJECTS.md to match the project and triage the new GitHub Issue read-only: inspect code, assess impact, create a prefixed bot item, and present a triage & plan summary to the Owner. Enforce Gate #1: never dispatch a Dev Worker without Owner confirmation."
  fi

  if [[ -n "$PATROL_REPOS" ]]; then
    upsert_automation "patrol" "GitHub Read-Only Patrol" \
      --trigger "0 */2 * * *" --precheck "$PRECHECK_CMD" --runs-in new --results-to chat \
      --prompt "The precheck detected a base-branch CI failure or conflicting PR on an allowlisted GitHub repository. Read ../PROJECTS.md and run the read-only checklist in SOUL.md, then report by severity and escalate P0/P1 to chief."

    upsert_automation "patrol" "GitHub Security Alert Watch" \
      --on "github.security_alert in=${PATROL_REPOS}" --runs-in new --results-to chat \
      --prompt "Read ../PROJECTS.md and inspect this security alert read-only: identify affected packages/files, severity, and patched versions, then escalate to chief per severity rules (zero writes)."
  fi

  if [[ -n "$DOCS_REPOS" ]]; then
    upsert_automation "docs" "Post-Merge Documentation Check" \
      --on "github.pr_merged in=${DOCS_REPOS}" --runs-in new --results-to chat \
      --prompt "Read ../PROJECTS.md doc mappings for this repository and inspect the merged PR files: open a doc-only update branch via chief only if architecture, contracts, security, or user-facing behavior changed; sync to openviking-memory only if docs_external_kb is openviking and the change is major. Otherwise log a one-line skip."
  fi
else
  upsert_automation "chief" "Multi-Project 工作日早报" \
    --trigger weekdays --time 09:00 --runs-in new --results-to chat \
    --prompt "读取 ../PROJECTS.md，汇总全部活跃项目未关闭的 bot item、卡住的 Worker，以及待 Owner 拍板的门禁事项（门禁#1新Issue方案、门禁#2待合并PR、门禁#3待批复发版单）；若全部清空则一行报平安。"

  if [[ -n "$ISSUE_REPOS" ]]; then
    upsert_automation "chief" "GitHub Issue 自动分诊" \
      --on "github.issue_opened in=${ISSUE_REPOS}" --runs-in new --results-to chat \
      --prompt "先读取 ../PROJECTS.md 匹配对应项目，对新开 GitHub Issue 做只读初筛：核查相关代码、评估影响范围与可行方案，建立带项目前缀的 bot item 并向 Owner 汇报分诊与建议方案；严格遵守门禁 #1，未经 Owner 确认绝不派发开发 Worker。"
  fi

  if [[ -n "$PATROL_REPOS" ]]; then
    upsert_automation "patrol" "GitHub 仓库只读巡检" \
      --trigger "0 */2 * * *" --precheck "$PRECHECK_CMD" --runs-in new --results-to chat \
      --prompt "precheck 已检测到白名单 GitHub 仓库存在默认分支 CI 失败或 PR 合并冲突。请读取 ../PROJECTS.md，严格按 SOUL.md 只读巡检清单核验详情与日志，分级汇报并按规则上报 chief。"

    upsert_automation "patrol" "GitHub 安全告警监听" \
      --on "github.security_alert in=${PATROL_REPOS}" --runs-in new --results-to chat \
      --prompt "读取 ../PROJECTS.md，只读核验该安全告警影响的模块、严重级别与官方修复建议，按分级规则上报 chief（严禁执行任何写操作）。"
  fi

  if [[ -n "$DOCS_REPOS" ]]; then
    upsert_automation "docs" "PR 合并后文档核查" \
      --on "github.pr_merged in=${DOCS_REPOS}" --runs-in new --results-to chat \
      --prompt "读取 ../PROJECTS.md 对应项目的文档映射表，检查刚合并 PR 的改动文件：仅当涉及架构、契约、安全策略或用户可见功能变化时创建 docs 分支更新文档并交 chief 提纯文档 PR；仅当 docs_external_kb 为 openviking 且属重大决策时同步 openviking-memory；无文档影响则一行记录结束。"
  fi
fi

echo "Done."
