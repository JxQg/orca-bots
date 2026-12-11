#!/usr/bin/env bash
set -uo pipefail

# Zero-token GitHub patrol precheck script for Orca `patrol` automation (macOS / Linux).
# Reads active GitHub projects with `patrol_github: enabled` from ~/.orca/bots/PROJECTS.md.
# Exit 0 -> anomaly detected (wake `patrol`); Exit 1 -> healthy (skip run, 0 tokens).

PROJECTS_FILE=""
REPOS_ARG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --projects-file)
      PROJECTS_FILE="${2:-}"
      shift 2
      ;;
    --repos)
      REPOS_ARG="${2:-}"
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "$PROJECTS_FILE" ]]; then
  if [[ -f "${SCRIPT_DIR}/../PROJECTS.md" ]]; then
    PROJECTS_FILE="${SCRIPT_DIR}/../PROJECTS.md"
  else
    PROJECTS_FILE="${HOME}/.orca/bots/PROJECTS.md"
  fi
fi

parse_patrol_targets() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  awk '
    function flush() {
      if (id != "" && status == "active" && host == "github" && patrol == "enabled" && remote != "") {
        if (branch == "") branch = "main"
        print remote "\t" branch
      }
    }
    BEGIN { fence = 0; id = "" }
    /^[[:space:]]*```/ { fence = !fence; next }
    fence { next }
    /^###[[:space:]]+project:[[:space:]]*/ {
      flush()
      line = $0
      sub(/^###[[:space:]]+project:[[:space:]]*/, "", line)
      gsub(/[[:space:]]+$/, "", line)
      id = line; status = ""; host = ""; patrol = ""; remote = ""; branch = ""
      next
    }
    id != "" && /^[[:space:]]*-[[:space:]]*`[A-Za-z0-9_]+`[[:space:]]*:[[:space:]]*`[^`]*`/ {
      split($0, parts, "`")
      k = parts[2]; v = parts[4]
      if (k == "status") status = v
      else if (k == "host_platform") host = v
      else if (k == "patrol_github") patrol = v
      else if (k == "remote_repo") remote = v
      else if (k == "base_branch") branch = v
    }
    END { flush() }
  ' "$file"
}

TARGETS=()
if [[ -n "$REPOS_ARG" ]]; then
  IFS=',' read -r -a raw_repos <<< "$REPOS_ARG"
  for r in "${raw_repos[@]}"; do
    r="${r# }"
    r="${r% }"
    [[ -n "$r" ]] && TARGETS+=("${r}"$'\t'"main")
  done
else
  while IFS= read -r entry; do
    [[ -n "$entry" ]] && TARGETS+=("$entry")
  done < <(parse_patrol_targets "$PROJECTS_FILE")
fi

if [[ ${#TARGETS[@]} -eq 0 ]]; then
  exit 1
fi

for entry in "${TARGETS[@]}"; do
  repo="${entry%%$'\t'*}"
  branch="${entry#*$'\t'}"

  ci_conclusion="$(gh run list --repo "$repo" --branch "$branch" --limit 1 --json conclusion -q '.[0].conclusion' 2>/dev/null || true)"
  if [[ "$ci_conclusion" == "failure" ]]; then
    echo "[PRECHECK_HIT] ${repo} (${branch}) CI failed"
    exit 0
  fi

  conflict_count="$(gh pr list --repo "$repo" --state open --json mergeable -q '[.[] | select(.mergeable == "CONFLICTING")] | length' 2>/dev/null || echo 0)"
  if [[ "$conflict_count" =~ ^[0-9]+$ ]] && [[ "$conflict_count" -gt 0 ]]; then
    echo "[PRECHECK_HIT] ${repo} has ${conflict_count} conflicting PR(s)"
    exit 0
  fi
done

exit 1
