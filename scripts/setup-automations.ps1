<#
.SYNOPSIS
  Idempotently create or update Orca automations from ~/.orca/bots/PROJECTS.md.
.DESCRIPTION
  Requires PowerShell 7+ (pwsh). Refuses to run on legacy Windows PowerShell 5.x.
  Reads active GitHub projects directly from ~/.orca/bots/PROJECTS.md.
  By default, all GitHub monitoring (new/updated issues, PR commits, PR merges, conflicts, CI failures)
  is driven by `patrol` via local `gh` CLI stateful zero-token prechecks—no Orca GitHub Connector
  or `@bot` mentions required. `patrol` then hands detected events off to `chief`.
  Matches existing automations by name: runs `edit` if present, `create` otherwise.
.PARAMETER Lang
  Prompt language for automations: zh (default) or en.
.PARAMETER BotsRoot
  Orca bots root directory. Defaults to ~/.orca/bots.
.PARAMETER PatrolCron
  Cron schedule for the zero-token patrol precheck. Defaults to '*/5 * * * *' (every 5 minutes).
.PARAMETER WithConnectorEvents
  Optional. Also register native GitHub Connector `--on github.security_alert` (requires Orca GitHub App).
.PARAMETER DryRun
  Preview commands without calling `orca automations create/edit`.
#>
param(
    [ValidateSet('zh', 'en')]
    [string]$Lang = 'zh',
    [string]$BotsRoot = (Join-Path (Join-Path $HOME '.orca') 'bots'),
    [string]$PatrolCron = '*/5 * * * *',
    [switch]$WithConnectorEvents,
    [switch]$DryRun
)

if ($PSVersionTable.PSVersion.Major -lt 7) {
    Write-Error @'
[ERROR] Legacy Windows PowerShell 5.x is not supported. / 不支持旧版 Windows PowerShell 5.x。
Please install PowerShell 7+ (pwsh) and re-run with `pwsh`: / 请先安装 PowerShell 7+ 并使用 `pwsh` 重新运行：
  winget install Microsoft.PowerShell
  https://aka.ms/powershell
'@
    exit 1
}

$ErrorActionPreference = 'Stop'

function Resolve-OrcaCli {
    if ($env:ORCA_CLI_COMMAND -and (Test-Path -LiteralPath $env:ORCA_CLI_COMMAND)) {
        return $env:ORCA_CLI_COMMAND
    }
    $cmd = Get-Command orca -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $winDefault = Join-Path $env:LOCALAPPDATA 'Programs\orca\resources\bin\orca.exe'
    if (Test-Path -LiteralPath $winDefault) { return $winDefault }
    throw 'Orca CLI not found. Set ORCA_CLI_COMMAND or ensure Orca Desktop is installed.'
}

function Parse-ProjectsRegistry([string]$Path) {
    $projects = @()
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "PROJECTS.md not found: $Path. Run install.ps1 first."
    }
    $inFence = $false
    $current = $null
    foreach ($rawLine in Get-Content -LiteralPath $Path) {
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
            $current[$Matches[1]] =$Matches[2].Trim()
        }
    }
    if ($null -ne $current) { $projects +=$current }
    return $projects
}

$orca = Resolve-OrcaCli
$projectsFile = Join-Path $BotsRoot 'PROJECTS.md'
$precheckScript = Join-Path (Join-Path $BotsRoot 'scripts') 'precheck-github-patrol.ps1'
$projects = Parse-ProjectsRegistry -Path $projectsFile

$githubActive = @($projects | Where-Object { $_['status'] -eq 'active' -and $_['host_platform'] -eq 'github' -and $_['remote_repo'] })
$patrolRepos = @($githubActive | Where-Object {$_['patrol_github'] -eq 'enabled' } | ForEach-Object { $_['remote_repo'] } | Select-Object -Unique)

$patrolSummary = if ($patrolRepos.Count -gt 0) {$patrolRepos -join ',' } else { '(none)' }
Write-Output "=== Parsed PROJECTS.md ($projectsFile) ==="
Write-Output "  Patrol GitHub repos : $patrolSummary"
Write-Output "  Patrol schedule     : $PatrolCron (zero-token local gh delta precheck)"
Write-Output "  Connector events    : $WithConnectorEvents"

# Query existing automations for idempotent upsert
$existingByName = @{}
$listRaw = & $orca automations list --json 2>$null
if ($LASTEXITCODE -eq 0 -and $listRaw) {
    try {
        $parsed =$listRaw | ConvertFrom-Json
        $items = @()
        if ($parsed.result.automations) { $items = @($parsed.result.automations) }
        elseif ($parsed.result.items) {$items = @($parsed.result.items) }
        foreach ($a in $items) {
            if ($a.name -and $a.id) {$existingByName[$a.name] =$a.id }
        }
    } catch {
        Write-Warning "Could not parse existing automations JSON; falling back to create mode."
    }
}

$precheckCmd = "pwsh -NoProfile -File `"$precheckScript`""

$specs = @()
if ($Lang -eq 'en') {
$specs += @{
        Bot = 'chief'
        Name = 'Multi-Project Weekday Brief'
        CommonArgs = @('--trigger', 'weekdays', '--time', '09:00', '--runs-in', 'new', '--results-to', 'chat', '--prompt', 'Read ../PROJECTS.md and summarize open bot items across active projects, stalled workers, and pending approvals (Gate #1 plans, Gate #2 ready PRs, Gate #3 release briefs). If clear, reply with a single concise all-clear line.')
    }
    if ($patrolRepos.Count -gt 0) {
$specs += @{
            Bot = 'patrol'
            Name = 'GitHub Read-Only Patrol'
            CommonArgs = @('--trigger', $PatrolCron, '--precheck',$precheckCmd, '--runs-in', 'new', '--results-to', 'chat', '--prompt', 'The stateful zero-token precheck detected new GitHub activity (new/updated issues, PR commits/reviews, merged PRs, conflicts, or CI failures). Read ../PROJECTS.md and ../state/patrol-delta.json, inspect live details read-only via gh per SOUL.md, and send a single structured handoff to chief.')
        }
        if ($WithConnectorEvents) {
$specs += @{
                Bot = 'patrol'
                Name = 'GitHub Security Alert Watch'
                CommonArgs = @('--on', "github.security_alert in=$($patrolRepos -join ',')", '--runs-in', 'new', '--results-to', 'chat', '--prompt', 'Read ../PROJECTS.md and inspect this security alert read-only: identify affected packages/files, severity, and patched versions, then escalate to chief per severity rules (zero writes).')
            }
        }
    }
} else {
    $specs += @{
        Bot = 'chief'
        Name = 'Multi-Project 工作日早报'
        CommonArgs = @('--trigger', 'weekdays', '--time', '09:00', '--runs-in', 'new', '--results-to', 'chat', '--prompt', '读取 ../PROJECTS.md，汇总全部活跃项目未关闭的 bot item、卡住的 Worker，以及待 Owner 拍板的门禁事项（门禁#1新Issue方案、门禁#2待合并PR、门禁#3待批复发版单）；若全部清空则一行报平安。')
    }
    if ($patrolRepos.Count -gt 0) {
$specs += @{
            Bot = 'patrol'
            Name = 'GitHub 仓库只读巡检'
            CommonArgs = @('--trigger', $PatrolCron, '--precheck',$precheckCmd, '--runs-in', 'new', '--results-to', 'chat', '--prompt', '增量预检脚本已检测到白名单 GitHub 仓库有新动态（Issue 新增或新评论、PR 新提交/新评论、PR 新合并、冲突或 CI 失败）。请立即读取 ../PROJECTS.md 与 ../state/patrol-delta.json，按 SOUL.md 用 gh 只读拉取完整详情，合并整理后 handoff 发给 chief 处理。')
        }
        if ($WithConnectorEvents) {
$specs += @{
                Bot = 'patrol'
                Name = 'GitHub 安全告警监听'
                CommonArgs = @('--on', "github.security_alert in=$($patrolRepos -join ',')", '--runs-in', 'new', '--results-to', 'chat', '--prompt', '读取 ../PROJECTS.md，只读核验该安全告警影响的模块、严重级别与官方修复建议，按分级规则上报 chief（严禁执行任何写操作）。')
            }
        }
    }
}

foreach ($spec in $specs) {
    $botDir = Join-Path $BotsRoot $spec.Bot
    if (-not (Test-Path -LiteralPath $botDir)) {
        Write-Output "[SKIP] Bot '$($spec.Bot)' does not exist yet ($botDir); skipped automation '$($spec.Name)'."
        continue
    }

    $existingId = $existingByName[$spec.Name]
    if ($existingId) {
$cmdArgs = @('automations', 'edit', $existingId, '--name',$spec.Name) + $spec.CommonArgs
$action = "UPDATE ($existingId)"
    } else {
        $cmdArgs = @('automations', 'create', '--bot', $spec.Bot, '--name',$spec.Name) + $spec.CommonArgs
$action = 'CREATE'
    }

    Write-Output "=== [$action] $($spec.Bot) :: $($spec.Name) ==="
    if ($DryRun) {
$pretty = $cmdArgs | ForEach-Object { if ($_ -match '\s|"') { "'$_'" } else { $_ } }
        Write-Output "& `"$orca`" $($pretty -join ' ')"
    } else {
        & $orca @cmdArgs
        if ($LASTEXITCODE -ne 0) {
            throw "Failed ($LASTEXITCODE): $($spec.Name)"
        }
    }
}

Write-Output 'Done.'
