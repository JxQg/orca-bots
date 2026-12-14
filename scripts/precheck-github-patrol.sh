#!/usr/bin/env bash
set -uo pipefail

# Stateful zero-token GitHub patrol precheck script for Orca `patrol` automation (macOS / Linux).
# Reads active GitHub projects with `patrol_github: enabled` from ~/.orca/bots/PROJECTS.md.
# Tracks incremental snapshot in ~/.orca/bots/state/patrol-state.json and writes deltas to
# ~/.orca/bots/state/patrol-delta.json.
#
# Detected events (independent of GitHub Connector / @bot mentions):
#   issue_opened, issue_updated, pr_opened, pr_commits_updated, pr_updated,
#   pr_merged, pr_conflicted, ci_failed
#
# First run per repo records baseline and exits 1 (no historical flood).
# Exit 0 -> new events found (wake `patrol`); Exit 1 -> healthy / no delta (0 tokens).

PROJECTS_FILE=""
STATE_DIR=""
REPOS_ARG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --projects-file)
      PROJECTS_FILE="${2:-}"
      shift 2
      ;;
    --state-dir)
      STATE_DIR="${2:-}"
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

if [[ -z "$STATE_DIR" ]]; then
  STATE_DIR="$(cd "$(dirname "$PROJECTS_FILE")" && pwd)/state"
fi
mkdir -p "$STATE_DIR"

if ! command -v python3 >/dev/null 2>&1; then
  echo "[ERROR] python3 is required for stateful precheck on macOS/Linux." >&2
  exit 1
fi

GH_BIN="$(command -v gh 2>/dev/null || true)"
if [[ -z "$GH_BIN" ]]; then
  for cand in /opt/homebrew/bin/gh /usr/local/bin/gh /usr/bin/gh; do
    if [[ -x "$cand" ]]; then
      GH_BIN="$cand"
      break
    fi
  done
fi
if [[ -z "$GH_BIN" ]]; then
  echo "[ERROR] GitHub CLI (gh) not found. Install gh and sign in via 'gh auth login'." >&2
  exit 1
fi

python3 - "$PROJECTS_FILE" "$STATE_DIR" "$REPOS_ARG" "$GH_BIN" <<'PYEOF'
import datetime
import json
import os
import re
import subprocess
import sys

projects_file, state_dir, repos_arg, gh_bin = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
state_file = os.path.join(state_dir, "patrol-state.json")
delta_file = os.path.join(state_dir, "patrol-delta.json")

def parse_projects(path):
    projects = []
    if not os.path.isfile(path):
        return projects
    in_fence = False
    current = None
    with open(path, "r", encoding="utf-8") as f:
        for raw in f:
            line = raw.rstrip("\r\n")
            if re.match(r"^\s*```", line):
                in_fence = not in_fence
                continue
            if in_fence:
                continue
            m = re.match(r"^###\s+project:\s*([A-Za-z0-9._-]+)\s*$", line)
            if m:
                if current is not None:
                    projects.append(current)
                current = {"id": m.group(1)}
                continue
            if current is not None:
                kv = re.match(r"^\s*-\s*`([A-Za-z0-9_]+)`\s*:\s*`([^`]*)`", line)
                if kv:
                    current[kv.group(1)] = kv.group(2).strip()
    if current is not None:
        projects.append(current)
    return projects

def gh_json(args):
    try:
        res = subprocess.run([gh_bin] + args, capture_output=True, text=True, check=False)
        if res.returncode != 0 or not res.stdout.strip():
            return None
        return json.loads(res.stdout)
    except Exception:
        return None

targets = []
if repos_arg.strip():
    for part in repos_arg.split(","):
        r = part.strip(" '\"")
        if r:
            targets.append({"id": r, "repo": r, "branch": "main"})
else:
    for p in parse_projects(projects_file):
        if (
            p.get("status") == "active"
            and p.get("host_platform") == "github"
            and p.get("patrol_github") == "enabled"
            and p.get("remote_repo")
        ):
            targets.append({
                "id": p["id"],
                "repo": p["remote_repo"],
                "branch": p.get("base_branch") or "main",
            })

if not targets:
    sys.exit(1)

state = {"version": 1, "repos": {}}
if os.path.isfile(state_file):
    try:
        with open(state_file, "r", encoding="utf-8") as f:
            loaded = json.load(f)
        if isinstance(loaded, dict) and isinstance(loaded.get("repos"), dict):
            state = loaded
    except Exception:
        pass

events = []
state_changed = False
now_iso = datetime.datetime.now(datetime.timezone.utc).isoformat()

for t in targets:
    pid, repo, branch = t["id"], t["repo"], t["branch"]
    open_issues_raw = gh_json(["issue", "list", "--repo", repo, "--state", "open", "--limit", "50", "--json", "number,title,updatedAt,comments,url,author"])
    open_prs_raw = gh_json(["pr", "list", "--repo", repo, "--state", "open", "--limit", "50", "--json", "number,title,updatedAt,headRefName,headRefOid,mergeable,comments,reviews,url,author"])
    merged_prs_raw = gh_json(["pr", "list", "--repo", repo, "--state", "merged", "--limit", "20", "--json", "number,title,mergedAt,baseRefName,headRefName,url,author"])
    ci_runs_raw = gh_json(["run", "list", "--repo", repo, "--branch", branch, "--limit", "1", "--json", "databaseId,workflowName,status,conclusion,url,createdAt"])

    if open_issues_raw is None and open_prs_raw is None and merged_prs_raw is None:
        continue

    cur_issues = {}
    for iss in (open_issues_raw or []):
        if not iss or not iss.get("number"):
            continue
        k = str(iss["number"])
        cur_issues[k] = {
            "title": str(iss.get("title") or ""),
            "updatedAt": str(iss.get("updatedAt") or ""),
            "commentCount": len(iss.get("comments") or []),
            "url": str(iss.get("url") or ""),
            "author": str((iss.get("author") or {}).get("login") or ""),
        }

    cur_open_prs = {}
    for pr in (open_prs_raw or []):
        if not pr or not pr.get("number"):
            continue
        k = str(pr["number"])
        cur_open_prs[k] = {
            "title": str(pr.get("title") or ""),
            "updatedAt": str(pr.get("updatedAt") or ""),
            "headRefName": str(pr.get("headRefName") or ""),
            "headRefOid": str(pr.get("headRefOid") or ""),
            "mergeable": str(pr.get("mergeable") or ""),
            "commentCount": len(pr.get("comments") or []),
            "reviewCount": len(pr.get("reviews") or []),
            "url": str(pr.get("url") or ""),
            "author": str((pr.get("author") or {}).get("login") or ""),
        }

    cur_merged_prs = {}
    for mpr in (merged_prs_raw or []):
        if not mpr or not mpr.get("number"):
            continue
        k = str(mpr["number"])
        cur_merged_prs[k] = {
            "title": str(mpr.get("title") or ""),
            "mergedAt": str(mpr.get("mergedAt") or ""),
            "baseRefName": str(mpr.get("baseRefName") or ""),
            "headRefName": str(mpr.get("headRefName") or ""),
            "url": str(mpr.get("url") or ""),
            "author": str((mpr.get("author") or {}).get("login") or ""),
        }

    latest_run = (ci_runs_raw or [None])[0]
    latest_run_id = str(latest_run.get("databaseId") or "") if latest_run else ""
    latest_conclusion = str(latest_run.get("conclusion") or "") if latest_run else ""
    latest_run_url = str(latest_run.get("url") or "") if latest_run else ""
    latest_workflow = str(latest_run.get("workflowName") or "") if latest_run else ""

    prev = state["repos"].get(repo)
    last_failed_id = str((prev or {}).get("lastReportedFailedRunId") or "")

    if prev is None:
        if latest_conclusion == "failure":
            last_failed_id = latest_run_id
        state["repos"][repo] = {
            "updatedAt": now_iso,
            "baseBranch": branch,
            "openIssues": cur_issues,
            "openPrs": cur_open_prs,
            "mergedPrs": cur_merged_prs,
            "lastReportedFailedRunId": last_failed_id,
        }
        state_changed = True
        print(f"[PRECHECK_INIT] Baseline recorded for {repo} ({len(cur_issues)} open issues, {len(cur_open_prs)} open PRs, {len(cur_merged_prs)} recent merged PRs)")
        continue

    prev_issues = prev.get("openIssues") or {}
    prev_open_prs = prev.get("openPrs") or {}
    prev_merged_prs = prev.get("mergedPrs") or {}

    for num, cur in cur_issues.items():
        if num not in prev_issues:
            events.append({
                "project": pid, "repo": repo, "type": "issue_opened", "number": int(num),
                "title": cur["title"], "url": cur["url"],
                "detail": f"New issue #{num} opened (comments: {cur['commentCount']})",
            })
        else:
            old = prev_issues[num]
            if cur["updatedAt"] != old.get("updatedAt") or cur["commentCount"] > int(old.get("commentCount") or 0):
                dc = cur["commentCount"] - int(old.get("commentCount") or 0)
                events.append({
                    "project": pid, "repo": repo, "type": "issue_updated", "number": int(num),
                    "title": cur["title"], "url": cur["url"],
                    "detail": f"Issue #{num} updated (new comments: {dc}, updatedAt: {cur['updatedAt']})",
                })

    for num, cur in cur_open_prs.items():
        if num not in prev_open_prs:
            events.append({
                "project": pid, "repo": repo, "type": "pr_opened", "number": int(num),
                "title": cur["title"], "url": cur["url"],
                "detail": f"New PR #{num} opened (branch: {cur['headRefName']}, head: {cur['headRefOid']})",
            })
            if cur["mergeable"] == "CONFLICTING":
                events.append({
                    "project": pid, "repo": repo, "type": "pr_conflicted", "number": int(num),
                    "title": cur["title"], "url": cur["url"],
                    "detail": f"PR #{num} has merge conflicts",
                })
        else:
            old = prev_open_prs[num]
            if cur["headRefOid"] != old.get("headRefOid"):
                events.append({
                    "project": pid, "repo": repo, "type": "pr_commits_updated", "number": int(num),
                    "title": cur["title"], "url": cur["url"],
                    "detail": f"PR #{num} pushed new commits ({old.get('headRefOid')} -> {cur['headRefOid']})",
                })
            elif cur["commentCount"] > int(old.get("commentCount") or 0) or cur["reviewCount"] > int(old.get("reviewCount") or 0):
                events.append({
                    "project": pid, "repo": repo, "type": "pr_updated", "number": int(num),
                    "title": cur["title"], "url": cur["url"],
                    "detail": f"PR #{num} has new comments/reviews (comments: {old.get('commentCount')}->{cur['commentCount']}, reviews: {old.get('reviewCount')}->{cur['reviewCount']})",
                })
            if cur["mergeable"] == "CONFLICTING" and old.get("mergeable") != "CONFLICTING":
                events.append({
                    "project": pid, "repo": repo, "type": "pr_conflicted", "number": int(num),
                    "title": cur["title"], "url": cur["url"],
                    "detail": f"PR #{num} became CONFLICTING with base branch",
                })

    for num, cur in cur_merged_prs.items():
        if num not in prev_merged_prs:
            events.append({
                "project": pid, "repo": repo, "type": "pr_merged", "number": int(num),
                "title": cur["title"], "url": cur["url"],
                "detail": f"PR #{num} merged into {cur['baseRefName']} at {cur['mergedAt']}",
            })

    if latest_conclusion == "failure" and latest_run_id and latest_run_id != last_failed_id:
        last_failed_id = latest_run_id
        events.append({
            "project": pid, "repo": repo, "type": "ci_failed", "number": 0,
            "title": latest_workflow, "url": latest_run_url,
            "detail": f"Base branch '{branch}' CI failed (run {latest_run_id}: {latest_workflow})",
        })

    state["repos"][repo] = {
        "updatedAt": now_iso,
        "baseBranch": branch,
        "openIssues": cur_issues,
        "openPrs": cur_open_prs,
        "mergedPrs": cur_merged_prs,
        "lastReportedFailedRunId": last_failed_id,
    }
    state_changed = True

if state_changed:
    with open(state_file, "w", encoding="utf-8") as f:
        json.dump(state, f, ensure_ascii=False, indent=2)

if events:
    delta = {"detectedAt": now_iso, "eventCount": len(events), "events": events}
    with open(delta_file, "w", encoding="utf-8") as f:
        json.dump(delta, f, ensure_ascii=False, indent=2)
    for ev in events:
        print(f"[PRECHECK_HIT] [{ev['project']}] {ev['type']}: {ev['detail']}")
    sys.exit(0)

sys.exit(1)
PYEOF
