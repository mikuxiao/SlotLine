param(
  [switch]$AddPath,
  [switch]$SkipExtensions
)

$ErrorActionPreference = 'Stop'

$FlutterSdk = 'E:\Tools\dev\flutter-sdk'
$FlutterBin = Join-Path $FlutterSdk 'bin'
$FlutterBat = Join-Path $FlutterBin 'flutter.bat'
$AdbDir = 'E:\Tools\dev\android-sdk\platform-tools'
$AdbExe = Join-Path $AdbDir 'adb.exe'
$EmuExe = 'F:\application\Android\Sdk\emulator\emulator.exe'
$JavaHome = 'E:\Java\jdk-17.0.21.1'
$PubCache = 'E:\Tools\cache\pub'
$GradleHome = 'E:\Tools\cache\gradle'

Write-Host '=== 1. Verifying local toolchain paths ==='
$Checks = @(
  @{ Name = 'Flutter'; Path = $FlutterBat },
  @{ Name = 'ADB'; Path = $AdbExe },
  @{ Name = 'Emulator'; Path = $EmuExe }
)
$Missing = $false
foreach ($item in $Checks) {
  if (Test-Path -LiteralPath $item.Path) {
    Write-Host "[OK] $($item.Name): $($item.Path)"
  } else {
    Write-Host "[MISSING] $($item.Name): $($item.Path)"
    $Missing = $true
  }
}
if ($Missing) {
  throw 'One or more required toolchain paths are missing.'
}

if (-not $SkipExtensions) {
  Write-Host ''
  Write-Host '=== 2. Installing VS Code Dart & Flutter extensions ==='
  $CodeCmd = ''
  $FoundCode = Get-Command code.cmd -ErrorAction SilentlyContinue
  if ($FoundCode) {
    $CodeCmd = $FoundCode.Source
  } else {
    $Candidates = @(
      'E:\application\Microsoft VS Code\bin\code.cmd',
      'C:\Users\123\AppData\Local\Programs\Microsoft VS Code\bin\code.cmd'
    )
    foreach ($candidate in $Candidates) {
      if (Test-Path -LiteralPath $candidate) {
        $CodeCmd = $candidate
        break
      }
    }
  }
  if ($CodeCmd) {
    & $CodeCmd --install-extension Dart-Code.dart-code
    & $CodeCmd --install-extension Dart-Code.flutter
  } else {
    Write-Warning 'code.cmd not found. Skipping VS Code extension installation.'
  }
}

if ($AddPath) {
  Write-Host ''
  Write-Host '=== 3. Updating User PATH (deduplicated) ==='
  $CurrentUserPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  if (-not $CurrentUserPath) { $CurrentUserPath = '' }
  $Entries = @($CurrentUserPath -split ';' | Where-Object { $_ -and $_.Trim() -ne '' })
  $Changed = $false
  foreach ($dir in @($FlutterBin, $AdbDir)) {
    $Exists = $Entries | Where-Object { $_.TrimEnd('\').ToLowerInvariant() -eq $dir.TrimEnd('\').ToLowerInvariant() }
    if (-not $Exists) {
      $Entries += $dir
      $Changed = $true
      Write-Host "[ADDED] $dir"
    } else {
      Write-Host "[EXISTS] $dir"
    }
  }
  if ($Changed) {
    [Environment]::SetEnvironmentVariable('Path', ($Entries -join ';'), 'User')
    Write-Host 'User PATH updated. Please restart terminals and VS Code to reload.'
  } else {
    Write-Host 'User PATH already contains required entries.'
  }
} else {
  Write-Host ''
  Write-Host '=== 3. User PATH unchanged (pass -AddPath to add flutter and adb) ==='
}

$env:JAVA_HOME = $JavaHome
$env:ANDROID_HOME = 'E:\Tools\dev\android-sdk'
$env:ANDROID_SDK_ROOT = 'E:\Tools\dev\android-sdk'
$env:ANDROID_AVD_HOME = 'F:\application\Android\.android\avd'
$env:PUB_CACHE = $PubCache
$env:GRADLE_USER_HOME = $GradleHome
$env:PATH = "$FlutterBin;$AdbDir;" + $env:PATH

Write-Host ''
Write-Host '=== 4. Quick environment self-check ==='
Write-Host '--- flutter --version ---'
& $FlutterBat --version
Write-Host ''
Write-Host '--- adb version ---'
& $AdbExe version
Write-Host ''
Write-Host '--- emulator -list-avds ---'
& $EmuExe -list-avds

if (-not $SkipExtensions) {
  Write-Host ''
  Write-Host '--- Installed Dart-Code extensions ---'
  $FoundCode2 = Get-Command code.cmd -ErrorAction SilentlyContinue
  $CodeCheck = ''
  if ($FoundCode2) {
    $CodeCheck = $FoundCode2.Source
  } else {
    $Candidates = @(
      'E:\application\Microsoft VS Code\bin\code.cmd',
      'C:\Users\123\AppData\Local\Programs\Microsoft VS Code\bin\code.cmd'
    )
    foreach ($candidate in $Candidates) {
      if (Test-Path -LiteralPath $candidate) {
        $CodeCheck = $candidate
        break
      }
    }
  }
  if ($CodeCheck -and (Test-Path -LiteralPath $CodeCheck)) {
    & $CodeCheck --list-extensions --show-versions | Select-String -Pattern '^Dart-Code\.'
  }
}

Write-Host ''
Write-Host 'Setup check complete.'
