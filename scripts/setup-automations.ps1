<#
.SYNOPSIS
  Idempotently create or update Orca automations from ~/.orca/bots/PROJECTS.md.
.DESCRIPTION
  Requires PowerShell 7+ (pwsh). Refuses to run on legacy Windows PowerShell 5.x.
  Reads active GitHub projects and feature flags directly from ~/.orca/bots/PROJECTS.md.
  Matches existing automations by name: runs `edit` if present, `create` otherwise.
.PARAMETER Lang
  Prompt language for automations: zh (default) or en.
.PARAMETER BotsRoot
  Orca bots root directory. Defaults to ~/.orca/bots.
.PARAMETER DryRun
  Preview commands without calling `orca automations create/edit`.
#>
param(
    [ValidateSet('zh', 'en')]
    [string]$Lang = 'zh',
    [string]$BotsRoot = (Join-Path (Join-Path $HOME '.orca') 'bots'),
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
            $current[$Matches[1]] = $Matches[2].Trim()
        }
    }
    if ($null -ne $current) { $projects += $current }
    return $projects
}

$orca = Resolve-OrcaCli
$projectsFile = Join-Path $BotsRoot 'PROJECTS.md'
$precheckScript = Join-Path (Join-Path $BotsRoot 'scripts') 'precheck-github-patrol.ps1'
$projects = Parse-ProjectsRegistry -Path $projectsFile

$githubActive = @($projects | Where-Object { $_['status'] -eq 'active' -and $_['host_platform'] -eq 'github' -and $_['remote_repo'] })
$issueRepos = @($githubActive | Where-Object { $_['dev_review_pr'] -eq 'enabled' } | ForEach-Object { $_['remote_repo'] } | Select-Object -Unique)
$patrolRepos = @($githubActive | Where-Object { $_['patrol_github'] -eq 'enabled' } | ForEach-Object { $_['remote_repo'] } | Select-Object -Unique)
$docsRepos = @($githubActive | Where-Object { $_['docs_auto_check'] -eq 'enabled' } | ForEach-Object { $_['remote_repo'] } | Select-Object -Unique)

$issueSummary = if ($issueRepos.Count -gt 0) { $issueRepos -join ',' } else { '(none)' }
$patrolSummary = if ($patrolRepos.Count -gt 0) { $patrolRepos -join ',' } else { '(none)' }
$docsSummary = if ($docsRepos.Count -gt 0) { $docsRepos -join ',' } else { '(none)' }
Write-Output "=== Parsed PROJECTS.md ($projectsFile) ==="
Write-Output "  Issue triage repos : $issueSummary"
Write-Output "  Patrol repos       : $patrolSummary"
Write-Output "  Docs auto-check    : $docsSummary"

# Query existing automations for idempotent upsert
$existingByName = @{}
$listRaw = & $orca automations list --json 2>$null
if ($LASTEXITCODE -eq 0 -and $listRaw) {
    try {
        $parsed = $listRaw | ConvertFrom-Json
        $items = @()
        if ($parsed.result.automations) { $items = @($parsed.result.automations) }
        elseif ($parsed.result.items) { $items = @($parsed.result.items) }
        foreach ($a in $items) {
            if ($a.name -and $a.id) { $existingByName[$a.name] = $a.id }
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
    if ($issueRepos.Count -gt 0) {
        $specs += @{
            Bot = 'chief'
            Name = 'GitHub Issue Auto-Triage'
            CommonArgs = @('--on', "github.issue_opened in=$($issueRepos -join ',')", '--runs-in', 'new', '--results-to', 'chat', '--prompt', 'Read ../PROJECTS.md to match the project and triage the new GitHub Issue read-only: inspect code, assess impact, create a prefixed bot item, and present a triage & plan summary to the Owner. Enforce Gate #1: never dispatch a Dev Worker without Owner confirmation.')
        }
    }
    if ($patrolRepos.Count -gt 0) {
        $specs += @{
            Bot = 'patrol'
            Name = 'GitHub Read-Only Patrol'
            CommonArgs = @('--trigger', '0 */2 * * *', '--precheck', $precheckCmd, '--runs-in', 'new', '--results-to', 'chat', '--prompt', 'The precheck detected a base-branch CI failure or conflicting PR on an allowlisted GitHub repository. Read ../PROJECTS.md and run the read-only checklist in SOUL.md, then report by severity and escalate P0/P1 to chief.')
        }
        $specs += @{
            Bot = 'patrol'
            Name = 'GitHub Security Alert Watch'
            CommonArgs = @('--on', "github.security_alert in=$($patrolRepos -join ',')", '--runs-in', 'new', '--results-to', 'chat', '--prompt', 'Read ../PROJECTS.md and inspect this security alert read-only: identify affected packages/files, severity, and patched versions, then escalate to chief per severity rules (zero writes).')
        }
    }
    if ($docsRepos.Count -gt 0) {
        $specs += @{
            Bot = 'docs'
            Name = 'Post-Merge Documentation Check'
            CommonArgs = @('--on', "github.pr_merged in=$($docsRepos -join ',')", '--runs-in', 'new', '--results-to', 'chat', '--prompt', 'Read ../PROJECTS.md doc mappings for this repository and inspect the merged PR files: open a doc-only update branch via chief only if architecture, contracts, security, or user-facing behavior changed; sync to openviking-memory only if docs_external_kb is openviking and the change is major. Otherwise log a one-line skip.')
        }
    }
} else {
    $specs += @{
        Bot = 'chief'
        Name = 'Multi-Project 工作日早报'
        CommonArgs = @('--trigger', 'weekdays', '--time', '09:00', '--runs-in', 'new', '--results-to', 'chat', '--prompt', '读取 ../PROJECTS.md，汇总全部活跃项目未关闭的 bot item、卡住的 Worker，以及待 Owner 拍板的门禁事项（门禁#1新Issue方案、门禁#2待合并PR、门禁#3待批复发版单）；若全部清空则一行报平安。')
    }
    if ($issueRepos.Count -gt 0) {
        $specs += @{
            Bot = 'chief'
            Name = 'GitHub Issue 自动分诊'
            CommonArgs = @('--on', "github.issue_opened in=$($issueRepos -join ',')", '--runs-in', 'new', '--results-to', 'chat', '--prompt', '先读取 ../PROJECTS.md 匹配对应项目，对新开 GitHub Issue 做只读初筛：核查相关代码、评估影响范围与可行方案，建立带项目前缀的 bot item 并向 Owner 汇报分诊与建议方案；严格遵守门禁 #1，未经 Owner 确认绝不派发开发 Worker。')
        }
    }
    if ($patrolRepos.Count -gt 0) {
        $specs += @{
            Bot = 'patrol'
            Name = 'GitHub 仓库只读巡检'
            CommonArgs = @('--trigger', '0 */2 * * *', '--precheck', $precheckCmd, '--runs-in', 'new', '--results-to', 'chat', '--prompt', 'precheck 已检测到白名单 GitHub 仓库存在默认分支 CI 失败或 PR 合并冲突。请读取 ../PROJECTS.md，严格按 SOUL.md 只读巡检清单核验详情与日志，分级汇报并按规则上报 chief。')
        }
        $specs += @{
            Bot = 'patrol'
            Name = 'GitHub 安全告警监听'
            CommonArgs = @('--on', "github.security_alert in=$($patrolRepos -join ',')", '--runs-in', 'new', '--results-to', 'chat', '--prompt', '读取 ../PROJECTS.md，只读核验该安全告警影响的模块、严重级别与官方修复建议，按分级规则上报 chief（严禁执行任何写操作）。')
        }
    }
    if ($docsRepos.Count -gt 0) {
        $specs += @{
            Bot = 'docs'
            Name = 'PR 合并后文档核查'
            CommonArgs = @('--on', "github.pr_merged in=$($docsRepos -join ',')", '--runs-in', 'new', '--results-to', 'chat', '--prompt', '读取 ../PROJECTS.md 对应项目的文档映射表，检查刚合并 PR 的改动文件：仅当涉及架构、契约、安全策略或用户可见功能变化时创建 docs 分支更新文档并交 chief 提纯文档 PR；仅当 docs_external_kb 为 openviking 且属重大决策时同步 openviking-memory；无文档影响则一行记录结束。')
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
        $cmdArgs = @('automations', 'edit', $existingId, '--name', $spec.Name) + $spec.CommonArgs
        $action = "UPDATE ($existingId)"
    } else {
        $cmdArgs = @('automations', 'create', '--bot', $spec.Bot, '--name', $spec.Name) + $spec.CommonArgs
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
