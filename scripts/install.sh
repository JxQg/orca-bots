#!/usr/bin/env bash
set -euo pipefail

# Deploy Orca Multi-Project Bots shared files and SOUL.md templates to ~/.orca/bots/
# Safe incremental deployment:
#   - Never overwrites an existing PROJECTS.md
#   - Only updates bot directories that already exist under ~/.orca/bots/<name>/
#   - Backs up existing SOUL.md to SOUL.md.bak before updating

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

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BOTS_SRC_ROOT="${REPO_ROOT}/bots/${LANG_CODE}"
TEMPLATES_SRC_ROOT="${REPO_ROOT}/templates/${LANG_CODE}"
PRECHECK_SRC="${SCRIPT_DIR}/precheck-github-patrol.sh"

TEMPLATES_DST_DIR="${BOTS_ROOT}/templates"
SCRIPTS_DST_DIR="${BOTS_ROOT}/scripts"
PROJECTS_DST="${BOTS_ROOT}/PROJECTS.md"
PROJECTS_EXAMPLE_SRC="${TEMPLATES_SRC_ROOT}/PROJECTS.example.md"
WORKER_SPEC_SRC="${TEMPLATES_SRC_ROOT}/WORKER_SPEC_TEMPLATE.md"
WORKER_SPEC_DST="${TEMPLATES_DST_DIR}/WORKER_SPEC_TEMPLATE.md"
PRECHECK_DST="${SCRIPTS_DST_DIR}/precheck-github-patrol.sh"

ensure_dir() {
  local dir="$1"
  if [[ ! -d "$dir" ]]; then
    if [[ $DRY_RUN -eq 1 ]]; then
      echo "[DRY-RUN] mkdir -p $dir"
    else
      mkdir -p "$dir"
      echo "[CREATED] $dir"
    fi
  fi
}

copy_with_backup() {
  local src="$1"
  local dst="$2"
  local do_backup="$3"
  local make_exec="$4"

  if [[ ! -f "$src" ]]; then
    echo "Source file not found: $src" >&2
    exit 1
  fi

  if [[ -f "$dst" ]] && cmp -s "$src" "$dst"; then
    echo "[UNCHANGED] $dst"
    return
  fi

  if [[ -f "$dst" && "$do_backup" == "1" ]]; then
    local bak="${dst}.bak"
    if [[ $DRY_RUN -eq 1 ]]; then
      echo "[DRY-RUN] backup $dst -> $bak"
    else
      cp -f "$dst" "$bak"
      echo "[BACKUP] $bak"
    fi
  fi

  if [[ $DRY_RUN -eq 1 ]]; then
    echo "[DRY-RUN] copy $src -> $dst"
  else
    cp -f "$src" "$dst"
    if [[ "$make_exec" == "1" ]]; then
      chmod +x "$dst"
    fi
    echo "[DEPLOYED] $dst"
  fi
}

echo "=== Orca Bots Install (Lang=${LANG_CODE}, Target=${BOTS_ROOT}, DryRun=${DRY_RUN}) ==="

ensure_dir "$BOTS_ROOT"
ensure_dir "$TEMPLATES_DST_DIR"
ensure_dir "$SCRIPTS_DST_DIR"

if [[ -f "$PROJECTS_DST" ]]; then
  echo "[KEEP] Existing registry preserved: $PROJECTS_DST"
else
  if [[ $DRY_RUN -eq 1 ]]; then
    echo "[DRY-RUN] init $PROJECTS_DST from $PROJECTS_EXAMPLE_SRC"
  else
    cp "$PROJECTS_EXAMPLE_SRC" "$PROJECTS_DST"
    echo "[INIT] Created $PROJECTS_DST (please edit it with your repos)"
  fi
fi

copy_with_backup "$WORKER_SPEC_SRC" "$WORKER_SPEC_DST" 0 0
copy_with_backup "$PRECHECK_SRC" "$PRECHECK_DST" 0 1

MISSING_BOTS=()
for bot in chief reviewer docs shipper patrol; do
  bot_dir="${BOTS_ROOT}/${bot}"
  soul_src="${BOTS_SRC_ROOT}/${bot}/SOUL.md"
  if [[ ! -d "$bot_dir" ]]; then
    MISSING_BOTS+=("$bot")
    echo "[SKIP] Bot '${bot}' not created in Orca yet (${bot_dir})"
    continue
  fi
  copy_with_backup "$soul_src" "${bot_dir}/SOUL.md" 1 0
done

if [[ ${#MISSING_BOTS[@]} -gt 0 ]]; then
  echo ""
  echo "[HINT] Create missing bots in Orca first (${MISSING_BOTS[*]}), then re-run this script to deploy their SOUL.md."
  echo "       Print bot offer prompts with: bash ${SCRIPT_DIR}/propose-bots.sh --lang ${LANG_CODE}"
fi

echo "Done."
