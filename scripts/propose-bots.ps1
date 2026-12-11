<#
.SYNOPSIS
  Print `orca bot create --offer` prompts for the remaining 4 bots to paste into `chief`'s chat.
.DESCRIPTION
  Requires PowerShell 7+ (pwsh). Refuses to run on legacy Windows PowerShell 5.x.
#>
param(
    [ValidateSet('zh', 'en')]
    [string]$Lang = 'zh'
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

if ($Lang -eq 'en') {
$text = @'
Please propose creating the following 4 bots using `orca bot create --offer` (leave model/effort unset so I can pick them on each card):

1. patrol
   orca bot create --offer --name "patrol" --purpose "Lightweight read-only GitHub repository monitor reading ../PROJECTS.md allowlist (Issues, PRs, CI, security alerts). Zero writes; never touches servers or databases." --watches "Allowlisted GitHub repos in ../PROJECTS.md with patrol_github: enabled" --does "Run read-only checks for CI failures, conflicting/stale PRs, open issues, and security alerts; escalate P0/P1 to chief" --reports "Silent when healthy; escalate anomalies to chief"

2. reviewer
   orca bot create --offer --name "reviewer" --purpose "Cross-project independent read-only verification specialist enforcing cross-model review against ../PROJECTS.md gates." --watches "Verification handoffs from chief" --does "Audit git diff, contract alignment, and local gate outputs read-only; return PASS or CHANGES_REQUESTED" --reports "Reply to chief and log verdict on the linked item"

3. docs
   orca bot create --offer --name "docs" --purpose "Cross-project documentation and knowledge curation specialist syncing repo docs via doc-only PRs and optionally OpenViking." --watches "Merged PR events and documentation handoffs from chief" --does "Check merged diffs against ../PROJECTS.md doc mappings; open doc-only PRs when needed and optionally sync major decisions to openviking-memory" --reports "Silent when no doc impact; hand off doc PRs to chief"

4. shipper
   orca bot create --offer --name "shipper" --purpose "Delivery and release gatekeeper: cross-project PR/MR publishing & CI watching, plus two-stage GitHub releases for allowlisted projects." --watches "PR and release handoffs from chief, plus PR/Release workflow events" --does "Open structured PRs/MRs with watch-pr; prepare pre-release briefs and push v* tags only after explicit Owner confirmation" --reports "Report ready PRs, CI blockers, pre-release briefs, and release reports to chief and Owner"
'@
} else {
    $text = @'
请依次向我提案创建以下 4 个 Bot（使用 `orca bot create --offer`，不要指定固定引擎或模型，留给我在创建卡片中手动选择）：

1. patrol
   orca bot create --offer --name "patrol" --purpose "跨项目 GitHub 仓库轻量只读巡检员，仅扫描 ../PROJECTS.md 白名单仓库的 Issue、PR、CI 与安全告警，零写操作且绝不碰服务器与数据库。" --watches "../PROJECTS.md 中开启 patrol_github 的 GitHub 仓库异常" --does "只读核验 CI 失败、PR 冲突/滞留、新 Issue 与安全告警，按 P0/P1 分级上报 chief" --reports "全绿静默，有异常汇报给 chief"

2. reviewer
   orca bot create --offer --name "reviewer" --purpose "跨项目独立只读验收专家，对照 ../PROJECTS.md 规范与门禁做跨模型质量复核。" --watches "来自 chief 的验收 handoff" --does "只读审查 git diff、契约一致性与门禁测试证据，输出 PASS 或 CHANGES_REQUESTED" --reports "将验收结论回复给 chief 并记录到对应 Item"

3. docs
   orca bot create --offer --name "docs" --purpose "跨项目文档整理与知识沉淀专员，PR 合并后核查文档影响、走文档 PR 并按项目开关可选同步 OpenViking。" --watches "GitHub PR 合并事件或 chief 文档委托" --does "对照 ../PROJECTS.md 文档映射核验变更，仅改文档并走文档 PR，重大决策按开关同步 openviking-memory" --reports "无影响静默记录，有更新交 chief 走文档 PR"

4. shipper
   orca bot create --offer --name "shipper" --purpose "交付发布官：PR/MR 发布与 CI 盯盘全项目通用，GitHub 自动发版严格按 ../PROJECTS.md 白名单执行两段式人工审批。" --watches "来自 chief 的 PR/发版指令以及 PR/Release 事件" --does "创建规范 PR/MR 并挂载 watch-pr 盯盘；白名单项目生成预发布审批单并在 Owner 明确放行后打 v* Tag 与验收产物" --reports "CI 就绪、阻塞日志、预发布审批单与发版报告发往 chief 与 Owner"
'@
}

Write-Output $text
