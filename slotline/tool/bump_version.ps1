<#
.SYNOPSIS
    轻刻（SlotLine）版本号一键同步递增脚本（兼容 Windows PowerShell 5.1）。

.DESCRIPTION
    以 slotline/pubspec.yaml 为唯一版本真源，同步更新：
      1) slotline/pubspec.yaml (`version: X.Y.Z+N`)
      2) slotline/lib/core/constants/app_version.dart (`versionName` / `buildNumber`)
      3) 可选在仓库根目录 CHANGELOG.md 顶部插入新版本模板段（加 -UpdateChangelog）

    本脚本绝不自动执行 git commit / git tag / git push，仅在最后给出建议命令供人工确认。

.EXAMPLE
    .\slotline\tool\bump_version.ps1 patch
    .\slotline\tool\bump_version.ps1 minor -UpdateChangelog
    .\slotline\tool\bump_version.ps1 build
    .\slotline\tool\bump_version.ps1 -Version 0.3.0 -DryRun
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('patch', 'minor', 'major', 'build', '')]
    [string]$Bump = '',

    [Parameter()]
    [string]$Version = '',

    [Parameter()]
    [switch]$UpdateChangelog,

    [Parameter()]
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($Bump) -and [string]::IsNullOrWhiteSpace($Version)) {
    Write-Host '用法:' -ForegroundColor Cyan
    Write-Host '  .\slotline\tool\bump_version.ps1 patch            # 修订号 +1，构建号 +1 (如 0.2.0+2 -> 0.2.1+3)'
    Write-Host '  .\slotline\tool\bump_version.ps1 minor            # 次版本 +1，修订号归零，构建号 +1 (如 0.2.1+3 -> 0.3.0+4)'
    Write-Host '  .\slotline\tool\bump_version.ps1 major            # 主版本 +1，次/修订归零，构建号 +1 (如 0.3.0+4 -> 1.0.0+5)'
    Write-Host '  .\slotline\tool\bump_version.ps1 build            # 仅构建号 +1（同版本重打热修包）'
    Write-Host '  .\slotline\tool\bump_version.ps1 -Version 0.3.0   # 指定目标版本，构建号自动 +1'
    Write-Host '可选参数: -UpdateChangelog  -DryRun'
    exit 1
}

$slotlineDir = Split-Path -Parent $PSScriptRoot
$repoRoot = Split-Path -Parent $slotlineDir
$pubspecPath = Join-Path $slotlineDir 'pubspec.yaml'
$appVersionPath = Join-Path $slotlineDir 'lib\core\constants\app_version.dart'
$changelogPath = Join-Path $repoRoot 'CHANGELOG.md'

if (-not (Test-Path $pubspecPath)) {
    throw "未找到 pubspec.yaml: $pubspecPath"
}
if (-not (Test-Path $appVersionPath)) {
    throw "未找到 app_version.dart: $appVersionPath"
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$pubspecText = [System.IO.File]::ReadAllText($pubspecPath, [System.Text.Encoding]::UTF8)

$verMatch = [regex]::Match($pubspecText, '(?m)^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$')
if (-not $verMatch.Success) {
    throw '无法在 pubspec.yaml 中解析标准 version: MAJOR.MINOR.PATCH+BUILD 行'
}

$curMajor = [int]$verMatch.Groups[1].Value
$curMinor = [int]$verMatch.Groups[2].Value
$curPatch = [int]$verMatch.Groups[3].Value
$curBuild = [int]$verMatch.Groups[4].Value
$curFull = "$curMajor.$curMinor.$curPatch+$curBuild"

$nextMajor = $curMajor
$nextMinor = $curMinor
$nextPatch = $curPatch
$nextBuild = $curBuild + 1

if (-not [string]::IsNullOrWhiteSpace($Version)) {
    $customMatch = [regex]::Match($Version.Trim(), '^v?(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$')
    if (-not $customMatch.Success) {
        throw "指定版本号格式无效: $Version（期望如 0.3.0 或 0.3.0+5）"
    }
    $nextMajor = [int]$customMatch.Groups[1].Value
    $nextMinor = [int]$customMatch.Groups[2].Value
    $nextPatch = [int]$customMatch.Groups[3].Value
    if ($customMatch.Groups[4].Success) {
        $specifiedBuild = [int]$customMatch.Groups[4].Value
        if ($specifiedBuild -le $curBuild) {
            throw "构建号必须严格递增：当前 +$curBuild，指定 +$specifiedBuild"
        }
        $nextBuild = $specifiedBuild
    }
} else {
    switch ($Bump) {
        'patch' { $nextPatch += 1 }
        'minor' { $nextMinor += 1; $nextPatch = 0 }
        'major' { $nextMajor += 1; $nextMinor = 0; $nextPatch = 0 }
        'build' { }
    }
}

$nextName = "$nextMajor.$nextMinor.$nextPatch"
$nextFull = "$nextName+$nextBuild"

Write-Host "版本变更: $curFull -> $nextFull" -ForegroundColor Green

$newPubspec = [regex]::Replace(
    $pubspecText,
    '(?m)^version:\s*\d+\.\d+\.\d+\+\d+\s*$',
    "version: $nextFull",
    1
)

$appVersionText = [System.IO.File]::ReadAllText($appVersionPath, [System.Text.Encoding]::UTF8)
$newAppVersion = [regex]::Replace(
    $appVersionText,
    "static const String versionName = '[^']+';",
    "static const String versionName = '$nextName';",
    1
)
$newAppVersion = [regex]::Replace(
    $newAppVersion,
    'static const int buildNumber = \d+;',
    "static const int buildNumber = $nextBuild;",
    1
)
$newAppVersion = [regex]::Replace(
    $newAppVersion,
    'version: \d+\.\d+\.\d+\+\d+',
    "version: $nextFull",
    1
)

if ($DryRun) {
    Write-Host '[DryRun] 未写入任何文件。计划同步:' -ForegroundColor Yellow
    Write-Host "  - $pubspecPath -> version: $nextFull"
    Write-Host "  - $appVersionPath -> versionName='$nextName', buildNumber=$nextBuild"
    if ($UpdateChangelog) {
        Write-Host "  - $changelogPath -> 插入 [$nextName] 模板段"
    }
    exit 0
}

[System.IO.File]::WriteAllText($pubspecPath, $newPubspec, $utf8NoBom)
[System.IO.File]::WriteAllText($appVersionPath, $newAppVersion, $utf8NoBom)
Write-Host "已同步更新: pubspec.yaml & app_version.dart ($nextFull)" -ForegroundColor Cyan

if ($UpdateChangelog -and (Test-Path $changelogPath)) {
    $clText = [System.IO.File]::ReadAllText($changelogPath, [System.Text.Encoding]::UTF8)
    $sectionHeader = "## [$nextName]"
    if ($clText -notmatch [regex]::Escape($sectionHeader)) {
        $today = (Get-Date).ToString('yyyy-MM-dd')
        $snippet = @"
## [$nextName] - $today (build $nextBuild)

### 新增
- 待补充

### 优化
- 待补充

### 修复
- 待补充

"@
        $unreleasedPattern = '(?m)^## \[Unreleased\]\s*\r?\n'
        if ($clText -match $unreleasedPattern) {
            $newCl = [regex]::Replace(
                $clText,
                '(?ms)(^## \[Unreleased\]\r?\n.*?)(\r?\n## \[)',
                "`$1`r`n`r`n$snippet`r`n## [",
                1
            )
            [System.IO.File]::WriteAllText($changelogPath, $newCl, $utf8NoBom)
            Write-Host "已在 CHANGELOG.md 中插入 [$nextName] 模板段" -ForegroundColor Cyan
        }
    } else {
        Write-Host "CHANGELOG.md 已包含 [$nextName] 段落，跳过插入" -ForegroundColor Yellow
    }
}

Write-Host ''
Write-Host '建议发版步骤（请核对 CHANGELOG.md 后手动执行）:' -ForegroundColor Yellow
Write-Host "  1. 完善 CHANGELOG.md 中的 [$nextName] 变更摘要"
Write-Host "  2. 构建并归档安装包: bash slotline/tool/phone_build.sh"
Write-Host "  3. 提交并打标签:"
Write-Host "     git add slotline/pubspec.yaml slotline/lib/core/constants/app_version.dart CHANGELOG.md"
Write-Host "     git commit -m `"chore(release): bump version to v$nextFull`""
Write-Host "     git tag -a v$nextName -m `"v$nextName (build $nextBuild)`""
