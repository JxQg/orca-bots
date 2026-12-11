<#
.SYNOPSIS
  Zero-token GitHub patrol precheck script for Orca `patrol` automation.
.DESCRIPTION
  Requires PowerShell 7+ (pwsh). Refuses to run on legacy Windows PowerShell 5.x.
  Reads active GitHub projects with `patrol_github: enabled` directly from ~/.orca/bots/PROJECTS.md
  (or -ProjectsFile / explicit -Repos override).
  Exit 0 when an anomaly is detected (wakes `patrol` bot);
  Exit 1 when all monitored repos are healthy (Orca skips run, 0 tokens consumed).
#>
param(
    [string]$ProjectsFile = '',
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

if (-not $ProjectsFile) {
    $siblingProjects = Join-Path (Split-Path -Parent $PSScriptRoot) 'PROJECTS.md'
    $defaultProjects = Join-Path (Join-Path (Join-Path $HOME '.orca') 'bots') 'PROJECTS.md'
    if (Test-Path -LiteralPath $siblingProjects) {
        $ProjectsFile = $siblingProjects
    } else {
        $ProjectsFile = $defaultProjects
    }
}

$targets = @()
if ($Repos.Count -gt 0) {
    foreach ($item in $Repos) {
        foreach ($part in ($item -split ',')) {
            $trimmed = $part.Trim([char]39, [char]34, [char]32)
            if ($trimmed) {
                $targets += @{ repo = $trimmed; branch = 'main' }
            }
        }
    }
} else {
    $allProjects = Parse-ProjectsRegistry -Path $ProjectsFile
    foreach ($p in $allProjects) {
        if ($p['status'] -eq 'active' -and $p['host_platform'] -eq 'github' -and $p['patrol_github'] -eq 'enabled' -and $p['remote_repo']) {
            $branch = if ($p['base_branch']) { $p['base_branch'] } else { 'main' }
            $targets += @{ repo = $p['remote_repo']; branch = $branch }
        }
    }
}

if ($targets.Count -eq 0) {
    exit 1
}

foreach ($t in $targets) {
    $repo = $t.repo
    $branch = $t.branch

    $ciConclusion = & gh run list --repo $repo --branch $branch --limit 1 --json conclusion -q '.[0].conclusion' 2>$null
    if ($LASTEXITCODE -eq 0 -and ($ciConclusion | Out-String).Trim() -eq 'failure') {
        Write-Output "[PRECHECK_HIT] $repo ($branch) CI failed"
        exit 0
    }

    $conflictRaw = & gh pr list --repo $repo --state open --json mergeable -q '[.[] | select(.mergeable == "CONFLICTING")] | length' 2>$null
    $conflictCount = 0
    if ($LASTEXITCODE -eq 0 -and [int]::TryParse(($conflictRaw | Out-String).Trim(), [ref]$conflictCount) -and $conflictCount -gt 0) {
        Write-Output "[PRECHECK_HIT] $repo has $conflictCount conflicting PR(s)"
        exit 0
    }
}

exit 1
