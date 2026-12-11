<#
.SYNOPSIS
  Deploy Orca Multi-Project Bots shared files and SOUL.md templates to ~/.orca/bots/.
.DESCRIPTION
  Requires PowerShell 7+ (pwsh). Refuses to run on legacy Windows PowerShell 5.x.
  Safe incremental deployment:
    - Never overwrites an existing PROJECTS.md
    - Only updates bot folders that already exist under ~/.orca/bots/<name>/
    - Backs up existing SOUL.md to SOUL.md.bak before updating
.PARAMETER Lang
  Template language: zh (default) or en.
.PARAMETER BotsRoot
  Orca bots root directory. Defaults to ~/.orca/bots.
.PARAMETER DryRun
  Preview actions without modifying files.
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
$repoRoot = Split-Path -Parent $PSScriptRoot
$botsSrcRoot = Join-Path (Join-Path $repoRoot 'bots') $Lang
$templatesSrcRoot = Join-Path (Join-Path $repoRoot 'templates') $Lang
$precheckSrc = Join-Path $PSScriptRoot 'precheck-github-patrol.ps1'

$templatesDstDir = Join-Path $BotsRoot 'templates'
$scriptsDstDir = Join-Path $BotsRoot 'scripts'
$projectsDst = Join-Path $BotsRoot 'PROJECTS.md'
$projectsExampleSrc = Join-Path $templatesSrcRoot 'PROJECTS.example.md'
$workerSpecSrc = Join-Path $templatesSrcRoot 'WORKER_SPEC_TEMPLATE.md'
$workerSpecDst = Join-Path $templatesDstDir 'WORKER_SPEC_TEMPLATE.md'
$precheckDst = Join-Path $scriptsDstDir 'precheck-github-patrol.ps1'

function Ensure-Dir([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) {
        if ($DryRun) {
            Write-Output "[DRY-RUN] mkdir $Path"
        } else {
            New-Item -ItemType Directory -Force -Path $Path | Out-Null
            Write-Output "[CREATED] $Path"
        }
    }
}

function Copy-WithBackup([string]$Source, [string]$Destination, [switch]$Backup) {
    if (-not (Test-Path -LiteralPath $Source)) {
        throw "Source file not found: $Source"
    }
    if (Test-Path -LiteralPath $Destination) {
        $srcHash = (Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash
        $dstHash = (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash
        if ($srcHash -eq $dstHash) {
            Write-Output "[UNCHANGED] $Destination"
            return
        }
        if ($Backup) {
            $bakPath = "$Destination.bak"
            if ($DryRun) {
                Write-Output "[DRY-RUN] backup $Destination -> $bakPath"
            } else {
                Copy-Item -LiteralPath $Destination -Destination $bakPath -Force
                Write-Output "[BACKUP] $bakPath"
            }
        }
    }
    if ($DryRun) {
        Write-Output "[DRY-RUN] copy $Source -> $Destination"
    } else {
        Copy-Item -LiteralPath $Source -Destination $Destination -Force
        Write-Output "[DEPLOYED] $Destination"
    }
}

Write-Output "=== Orca Bots Install (Lang=$Lang, Target=$BotsRoot, DryRun=$DryRun) ==="

Ensure-Dir $BotsRoot
Ensure-Dir $templatesDstDir
Ensure-Dir $scriptsDstDir

# 1. PROJECTS.md: never overwrite existing user registry
if (Test-Path -LiteralPath $projectsDst) {
    Write-Output "[KEEP] Existing registry preserved: $projectsDst"
} else {
    if ($DryRun) {
        Write-Output "[DRY-RUN] init $projectsDst from $projectsExampleSrc"
    } else {
        Copy-Item -LiteralPath $projectsExampleSrc -Destination $projectsDst
        Write-Output "[INIT] Created $projectsDst (please edit it with your repos)"
    }
}

# 2. Shared worker spec template & patrol precheck script
Copy-WithBackup -Source $workerSpecSrc -Destination $workerSpecDst
Copy-WithBackup -Source $precheckSrc -Destination $precheckDst

# 3. Sync SOUL.md only for bots that already exist in ~/.orca/bots/
$botNames = @('chief', 'reviewer', 'docs', 'shipper', 'patrol')
$missingBots = @()
foreach ($bot in $botNames) {
    $botDir = Join-Path $BotsRoot $bot
    $soulSrc = Join-Path (Join-Path $botsSrcRoot $bot) 'SOUL.md'
    if (-not (Test-Path -LiteralPath $botDir)) {
        $missingBots += $bot
        Write-Output "[SKIP] Bot '$bot' not created in Orca yet ($botDir)"
        continue
    }
    $soulDst = Join-Path $botDir 'SOUL.md'
    Copy-WithBackup -Source $soulSrc -Destination $soulDst -Backup
}

if ($missingBots.Count -gt 0) {
    Write-Output ''
    Write-Output "[HINT] Create missing bots in Orca first ($($missingBots -join ', ')), then re-run this script to deploy their SOUL.md."
    Write-Output "       You can print bot offer prompts with: pwsh -File $(Join-Path $PSScriptRoot 'propose-bots.ps1') -Lang $Lang"
}

Write-Output 'Done.'
