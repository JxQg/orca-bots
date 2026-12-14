<#
.SYNOPSIS
  Stateful zero-token GitHub patrol precheck script for Orca `patrol` automation.
.DESCRIPTION
  Requires PowerShell 7+ (pwsh). Refuses to run on legacy Windows PowerShell 5.x.
  Reads active GitHub projects with `patrol_github: enabled` from ~/.orca/bots/PROJECTS.md.
  Maintains a lightweight local snapshot in ~/.orca/bots/state/patrol-state.json and writes
  newly detected events to ~/.orca/bots/state/patrol-delta.json.

  Detected incremental events (including owner's own actions, independent of GitHub Connector):
    - issue_opened        : New open issue
    - issue_updated       : Open issue edited or received new comment(s)
    - pr_opened           : New open pull request
    - pr_commits_updated  : Open pull request received new commit(s) (headRefOid changed)
    - pr_updated          : Open pull request received new comment(s) or review(s)
    - pr_merged           : Pull request newly merged
    - pr_conflicted       : Open pull request transitioned to CONFLICTING
    - ci_failed           : Base branch latest CI workflow failed (deduped by run ID)

  First run per repo records a clean baseline and exits 1 (no historical flood).
  Exit 0 -> new events found (wakes `patrol` bot to inspect & hand off to `chief`).
  Exit 1 -> no new events (Orca skips run, 0 tokens consumed).
#>
param(
    [string]$ProjectsFile = '',
    [string]$StateDir = '',
    [string[]]$Repos = @()
)

if ($PSVersionTable.PSVersion.Major -lt 7) {
    Write-Error @'
[ERROR] Legacy Windows PowerShell 5.x is not supported. / 不支持旧版 Windows PowerShell 5.x。
Please install PowerShell 7+ (pwsh): winget install Microsoft.PowerShell (https://aka.ms/powershell)
'@
    exit 1
}

$ErrorActionPreference = 'SilentlyContinue'

function Parse-ProjectsRegistry {
    param([string]$Path)
    $projects = @()
    if (-not (Test-Path -LiteralPath $Path)) { return $projects }
    $inFence = $false
    $current = $null
    foreach ($rawLine in (Get-Content -LiteralPath $Path)) {
        $line = $rawLine.TrimEnd()
        if ($line -match '^\s*```') {
            $inFence = -not $inFence
            continue
        }
        if ($inFence) { continue }
        if ($line -match '^###\s+project:\s*([A-Za-z0-9._-]+)\s*$') {
            if ($null -ne $current) { $projects += $current }
            $current = [ordered]@{ id = $Matches[1] }
            continue
        }
        if ($null -ne $current -and $line -match '^\s*-\s*`([a-zA-Z0-9_]+)`\s*:\s*`([^`]*)`') {
            $current[$Matches[1]] = $Matches[2].Trim()
        }
    }
    if ($null -ne $current) { $projects += $current }
    return $projects
}

function Resolve-GhCli {
    $cmd = Get-Command gh -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidates = @(
        (Join-Path $env:ProgramFiles 'GitHub CLI\gh.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'GitHub CLI\gh.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\GitHub CLI\gh.exe')
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    return $null
}

$script:GhBin = Resolve-GhCli
if (-not $script:GhBin) {
    Write-Error '[ERROR] GitHub CLI (gh) not found. Install gh and sign in via `gh auth login`.'
    exit 1
}

function Invoke-GhJson {
    param([string[]]$GhArgs)
    $raw = & $script:GhBin @GhArgs 2>$null
    if ($LASTEXITCODE -ne 0 -or $null -eq $raw) { return $null }
    $text = ($raw | Out-String).Trim()
    if (-not $text) { return $null }
    try {
        $parsed = $text | ConvertFrom-Json -AsHashtable
        if ($null -eq $parsed) { return ,@() }
        return ,$parsed
    } catch {
        return $null
    }
}

if (-not $ProjectsFile) {
    $siblingProjects = Join-Path (Split-Path -Parent $PSScriptRoot) 'PROJECTS.md'
$defaultProjects = Join-Path (Join-Path (Join-Path $HOME '.orca') 'bots') 'PROJECTS.md'
    if (Test-Path -LiteralPath $siblingProjects) {
        $ProjectsFile =$siblingProjects
    } else {
        $ProjectsFile =$defaultProjects
    }
}

if (-not $StateDir) {
$StateDir = Join-Path (Split-Path -Parent $ProjectsFile) 'state'
}
if (-not (Test-Path -LiteralPath $StateDir)) {
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
}

$stateFile = Join-Path $StateDir 'patrol-state.json'
$deltaFile = Join-Path $StateDir 'patrol-delta.json'

$targets = @()
if ($Repos.Count -gt 0) {
    foreach ($item in $Repos) {
        foreach ($part in ($item -split ',')) {
$trimmed = $part.Trim([char]39, [char]34, [char]32)
            if ($trimmed) {
                $targets += @{ id =$trimmed; repo = $trimmed; branch = 'main' }
            }
        }
    }
} else {
$allProjects = Parse-ProjectsRegistry -Path $ProjectsFile
    foreach ($p in $allProjects) {
        if ($p['status'] -eq 'active' -and $p['host_platform'] -eq 'github' -and $p['patrol_github'] -eq 'enabled' -and $p['remote_repo']) {
$branch = if ($p['base_branch']) {$p['base_branch'] } else { 'main' }
            $targets += @{ id =$p['id']; repo = $p['remote_repo']; branch =$branch }
        }
    }
}

if ($targets.Count -eq 0) {
    exit 1
}

$state = @{ version = 1; repos = @{} }
if (Test-Path -LiteralPath $stateFile) {
    try {
$loaded = (Get-Content -LiteralPath $stateFile -Raw) | ConvertFrom-Json -AsHashtable
        if ($loaded -and $loaded.ContainsKey('repos') -and $loaded['repos'] -is [hashtable]) {
            $state =$loaded
        }
    } catch {
        $state = @{ version = 1; repos = @{} }
    }
}

$events = @()
$stateChanged =$false
$nowIso = (Get-Date).ToUniversalTime().ToString('o')

foreach ($t in $targets) {
$projectId = $t.id
$repo = $t.repo
$branch = $t.branch

$openIssuesRaw = Invoke-GhJson @('issue', 'list', '--repo', $repo, '--state', 'open', '--limit', '50', '--json', 'number,title,updatedAt,comments,url,author')
$openPrsRaw = Invoke-GhJson @('pr', 'list', '--repo', $repo, '--state', 'open', '--limit', '50', '--json', 'number,title,updatedAt,headRefName,headRefOid,mergeable,comments,reviews,url,author')
$mergedPrsRaw = Invoke-GhJson @('pr', 'list', '--repo', $repo, '--state', 'merged', '--limit', '20', '--json', 'number,title,mergedAt,baseRefName,headRefName,url,author')
$ciRunsRaw = Invoke-GhJson @('run', 'list', '--repo', $repo, '--branch',$branch, '--limit', '1', '--json', 'databaseId,workflowName,status,conclusion,url,createdAt')

    if ($null -eq $openIssuesRaw -and $null -eq $openPrsRaw -and $null -eq $mergedPrsRaw) {
        continue
    }

    $curOpenIssues = @{}
    foreach ($iss in @($openIssuesRaw)) {
        if ($null -eq $iss -or -not $iss['number']) { continue }
$key = [string]$iss['number']
$commentCount = if ($iss['comments']) { @($iss['comments']).Count } else { 0 }
        $authorLogin = if ($iss['author'] -and $iss['author']['login']) { [string]$iss['author']['login'] } else { '' }
        $curOpenIssues[$key] = @{
            title        = [string]$iss['title']
            updatedAt    = [string]$iss['updatedAt']
            commentCount = $commentCount
            url          = [string]$iss['url']
            author       = $authorLogin
        }
    }

$curOpenPrs = @{}
    foreach ($pr in @($openPrsRaw)) {
        if ($null -eq $pr -or -not $pr['number']) { continue }
$key = [string]$pr['number']
$commentCount = if ($pr['comments']) { @($pr['comments']).Count } else { 0 }
        $reviewCount = if ($pr['reviews']) { @($pr['reviews']).Count } else { 0 }
$authorLogin = if ($pr['author'] -and $pr['author']['login']) { [string]$pr['author']['login'] } else { '' }
$curOpenPrs[$key] = @{
            title        = [string]$pr['title']
            updatedAt    = [string]$pr['updatedAt']
            headRefName  = [string]$pr['headRefName']
            headRefOid   = [string]$pr['headRefOid']
            mergeable    = [string]$pr['mergeable']
            commentCount = $commentCount
            reviewCount  =$reviewCount
            url          = [string]$pr['url']
            author       =$authorLogin
        }
    }

    $curMergedPrs = @{}
    foreach ($mpr in @($mergedPrsRaw)) {
        if ($null -eq $mpr -or -not $mpr['number']) { continue }
$key = [string]$mpr['number']
$authorLogin = if ($mpr['author'] -and $mpr['author']['login']) { [string]$mpr['author']['login'] } else { '' }
$curMergedPrs[$key] = @{
            title       = [string]$mpr['title']
            mergedAt    = [string]$mpr['mergedAt']
            baseRefName = [string]$mpr['baseRefName']
            headRefName = [string]$mpr['headRefName']
            url         = [string]$mpr['url']
            author      = $authorLogin
        }
    }

$latestRun = if ($ciRunsRaw -and @($ciRunsRaw).Count -gt 0) { @($ciRunsRaw)[0] } else {$null }
    $latestRunId = if ($latestRun -and $latestRun['databaseId']) { [string]$latestRun['databaseId'] } else { '' }
    $latestConclusion = if ($latestRun -and $latestRun['conclusion']) { [string]$latestRun['conclusion'] } else { '' }
    $latestRunUrl = if ($latestRun -and $latestRun['url']) { [string]$latestRun['url'] } else { '' }
    $latestWorkflow = if ($latestRun -and $latestRun['workflowName']) { [string]$latestRun['workflowName'] } else { '' }

    $prev = if ($state['repos'].ContainsKey($repo)) {$state['repos'][$repo] } else {$null }
    $lastReportedFailedRunId = if ($prev -and $prev.ContainsKey('lastReportedFailedRunId')) { [string]$prev['lastReportedFailedRunId'] } else { '' }

    if ($null -eq $prev) {
        # Cold start: establish baseline without emitting historical items
        if ($latestConclusion -eq 'failure') {
            $lastReportedFailedRunId =$latestRunId
        }
        $state['repos'][$repo] = @{
            updatedAt               = $nowIso
            baseBranch              =$branch
            openIssues              = $curOpenIssues
            openPrs                 =$curOpenPrs
            mergedPrs               = $curMergedPrs
            lastReportedFailedRunId =$lastReportedFailedRunId
        }
        $stateChanged =$true
        Write-Output "[PRECHECK_INIT] Baseline recorded for $repo ($($curOpenIssues.Count) open issues, $($curOpenPrs.Count) open PRs, $($curMergedPrs.Count) recent merged PRs)"
        continue
    }

    $prevIssues = if ($prev['openIssues'] -is [hashtable]) {$prev['openIssues'] } else { @{} }
    $prevOpenPrs = if ($prev['openPrs'] -is [hashtable]) { $prev['openPrs'] } else { @{} }
$prevMergedPrs = if ($prev['mergedPrs'] -is [hashtable]) {$prev['mergedPrs'] } else { @{} }

    # 1. Detect new or updated issues
    foreach ($num in $curOpenIssues.Keys) {
$cur = $curOpenIssues[$num]
        if (-not $prevIssues.ContainsKey($num)) {
            $events += @{
                project =$projectId
                repo    = $repo
                type    = 'issue_opened'
                number  = [int]$num
                title   = $cur['title']
                url     =$cur['url']
                detail  = "New issue #$num opened (comments: $($cur['commentCount']))"
            }
        } else {
            $old =$prevIssues[$num]
            if ($cur['updatedAt'] -ne $old['updatedAt'] -or $cur['commentCount'] -gt [int]$old['commentCount']) {
$deltaComments = [int]$cur['commentCount'] - [int]$old['commentCount']
                $events += @{
                    project =$projectId
                    repo    = $repo
                    type    = 'issue_updated'
                    number  = [int]$num
                    title   = $cur['title']
                    url     =$cur['url']
                    detail  = "Issue #$num updated (new comments:$deltaComments, updatedAt: $($cur['updatedAt']))"
                }
            }
        }
    }

    # 2. Detect new PRs, commit pushes, comments/reviews, and new conflicts
    foreach ($num in $curOpenPrs.Keys) {
$cur = $curOpenPrs[$num]
        if (-not $prevOpenPrs.ContainsKey($num)) {
            $events += @{
                project =$projectId
                repo    = $repo
                type    = 'pr_opened'
                number  = [int]$num
                title   = $cur['title']
                url     =$cur['url']
                detail  = "New PR #$num opened (branch:$($cur['headRefName']), head:$($cur['headRefOid']))"
            }
            if ($cur['mergeable'] -eq 'CONFLICTING') {
                $events += @{
                    project =$projectId
                    repo    = $repo
                    type    = 'pr_conflicted'
                    number  = [int]$num
                    title   = $cur['title']
                    url     =$cur['url']
                    detail  = "PR #$num has merge conflicts"
                }
            }
        } else {
            $old = $prevOpenPrs[$num]
            if ($cur['headRefOid'] -ne $old['headRefOid']) {
                $events += @{
                    project =$projectId
                    repo    = $repo
                    type    = 'pr_commits_updated'
                    number  = [int]$num
                    title   = $cur['title']
                    url     =$cur['url']
                    detail  = "PR #$num pushed new commits ($($old['headRefOid']) -> $($cur['headRefOid']))"
                }
            } elseif ([int]$cur['commentCount'] -gt [int]$old['commentCount'] -or [int]$cur['reviewCount'] -gt [int]$old['reviewCount']) {
                $events += @{
                    project =$projectId
                    repo    = $repo
                    type    = 'pr_updated'
                    number  = [int]$num
                    title   = $cur['title']
                    url     =$cur['url']
                    detail  = "PR #$num has new comments/reviews (comments: $($old['commentCount'])->$($cur['commentCount']), reviews: $($old['reviewCount'])->$($cur['reviewCount']))"
                }
            }
            if ($cur['mergeable'] -eq 'CONFLICTING' -and $old['mergeable'] -ne 'CONFLICTING') {
                $events += @{
                    project =$projectId
                    repo    = $repo
                    type    = 'pr_conflicted'
                    number  = [int]$num
                    title   = $cur['title']
                    url     =$cur['url']
                    detail  = "PR #$num became CONFLICTING with base branch"
                }
            }
        }
    }

    # 3. Detect newly merged PRs
    foreach ($num in $curMergedPrs.Keys) {
        if (-not $prevMergedPrs.ContainsKey($num)) {
$cur = $curMergedPrs[$num]
            $events += @{
                project =$projectId
                repo    = $repo
                type    = 'pr_merged'
                number  = [int]$num
                title   = $cur['title']
                url     =$cur['url']
                detail  = "PR #$num merged into $($cur['baseRefName']) at $($cur['mergedAt'])"
            }
        }
    }

    # 4. Detect newly failed base-branch CI
    if ($latestConclusion -eq 'failure' -and $latestRunId -and $latestRunId -ne $lastReportedFailedRunId) {
$lastReportedFailedRunId = $latestRunId
$events += @{
            project = $projectId
            repo    =$repo
            type    = 'ci_failed'
            number  = 0
            title   = $latestWorkflow
            url     =$latestRunUrl
            detail  = "Base branch '$branch' CI failed (run ${latestRunId}: $latestWorkflow)"
        }
    }

    $state['repos'][$repo] = @{
        updatedAt               = $nowIso
        baseBranch              =$branch
        openIssues              = $curOpenIssues
        openPrs                 =$curOpenPrs
        mergedPrs               = $curMergedPrs
        lastReportedFailedRunId =$lastReportedFailedRunId
    }
    $stateChanged =$true
}

if ($stateChanged) {
$state | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $stateFile -Encoding utf8
}

if ($events.Count -gt 0) {
    $delta = [ordered]@{
        detectedAt =$nowIso
        eventCount = $events.Count
        events     =$events
    }
    $delta | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $deltaFile -Encoding utf8
    foreach ($ev in $events) {
        Write-Output "[PRECHECK_HIT] [$($ev['project'])] $($ev['type']): $($ev['detail'])"
    }
    exit 0
}

exit 1
