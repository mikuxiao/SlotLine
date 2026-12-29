param(
  [Parameter(Position = 0)]
  [ValidateSet('run', 'web', 'emu', 'preview', 'dock', 'pin', 'unpin', 'devices', 'help')]
  [string]$Command = 'help',
  [string]$Avd = 'test36',
  [string]$Device = '',
  [string]$Target = 'lib/main.dart',
  [int]$Port = 8765,
  [switch]$NoWatch,
  [switch]$NoPin,
  [switch]$Rebuild,
  [switch]$Dock,
  [switch]$WebServer,
  [int]$X = -1,
  [int]$Y = -1
)

$ErrorActionPreference = 'Stop'

$FlutterSdk = 'E:\Tools\dev\flutter-sdk'
$AndroidSdk = 'E:\Tools\dev\android-sdk'
$EmuSdk = 'F:\application\Android\Sdk'
$AvdHome = 'F:\application\Android\.android\avd'
$Jdk21Home = 'F:\dev\jdk21'
$FallbackJavaHome = 'E:\Java\jdk-17.0.21.1'
$PubCache = 'E:\Tools\cache\pub'
$GradleHome = 'E:\Tools\cache\gradle'
$AppPackage = 'com.mikuxiao.slotline'
$AppActivity = 'com.mikuxiao.slotline/.MainActivity'

$FlutterBat = Join-Path $FlutterSdk 'bin\flutter.bat'
$DartExe = Join-Path $FlutterSdk 'bin\cache\dart-sdk\bin\dart.exe'
if (-not (Test-Path -LiteralPath $DartExe)) {
  $DartExe = Join-Path $FlutterSdk 'bin\dart.bat'
}
$AdbExe = Join-Path $AndroidSdk 'platform-tools\adb.exe'
$EmuExe = Join-Path $EmuSdk 'emulator\emulator.exe'
$MoveScript = 'F:\application\Android\move_emu_window.ps1'
$SlotlineDir = Split-Path -Parent $PSScriptRoot
$HotRunScript = Join-Path $SlotlineDir 'tool\hot_run.dart'

# 优先与 flutter config jdk-dir (F:\dev\jdk21) 保持同一 JDK，确保复用常驻 Gradle Daemon，
# 避免每次跨 JDK 启动新 Daemon 浪费 10~15 秒与额外内存。
if (Test-Path -LiteralPath (Join-Path $Jdk21Home 'bin\java.exe')) {
  $env:JAVA_HOME = $Jdk21Home
} elseif (-not $env:JAVA_HOME) {
  $env:JAVA_HOME = $FallbackJavaHome
}
if (-not $env:ANDROID_HOME) { $env:ANDROID_HOME = $AndroidSdk }
if (-not $env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT = $AndroidSdk }
if (-not $env:ANDROID_AVD_HOME) { $env:ANDROID_AVD_HOME = $AvdHome }
if (-not $env:PUB_CACHE) { $env:PUB_CACHE = $PubCache }
if (-not $env:GRADLE_USER_HOME) { $env:GRADLE_USER_HOME = $GradleHome }
if (-not $env:PUB_HOSTED_URL) { $env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn' }
if (-not $env:FLUTTER_STORAGE_BASE_URL) { $env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn' }

$PrefixPaths = @(
  (Join-Path $FlutterSdk 'bin'),
  (Join-Path $AndroidSdk 'platform-tools'),
  (Join-Path $EmuSdk 'emulator')
)
$env:PATH = ($PrefixPaths -join ';') + ';' + $env:PATH

function Get-OnlineAdbDevices {
  $prevPref = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $lines = & $AdbExe devices 2>&1
  } finally {
    $ErrorActionPreference = $prevPref
  }
  $result = @()
  foreach ($line in $lines) {
    $text = "$line"
    if ($text -match '^(\S+)\s+device$') {
      $result += $Matches[1]
    }
  }
  return $result
}

function Invoke-DockEmulator {
  param(
    [string]$TitleMatch,
    [int]$PosX,
    [int]$PosY
  )
  if (-not (Test-Path -LiteralPath $MoveScript)) {
    Write-Warning "Window dock script not found: $MoveScript"
    return
  }
  if ($PosX -lt 0 -or $PosY -lt 0) {
    $workWidth = 1920
    try {
      Add-Type -AssemblyName System.Windows.Forms | Out-Null
      $workWidth = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea.Width
    } catch {
      $workWidth = 1920
    }
    $PosX = [Math]::Max(0, $workWidth - 460)
    $PosY = 40
  }
  Write-Host "[dev] Docking emulator window '$TitleMatch' to ($PosX, $PosY)..."
  & powershell -NoProfile -ExecutionPolicy Bypass -File $MoveScript -TitleMatch $TitleMatch -X $PosX -Y $PosY | Out-Host
}

function Invoke-EmulatorPinOnce {
  param(
    [string]$TitleMatch = '',
    [string]$DeviceSerial = '',
    [bool]$TopMost
  )
  $pinArgs = @(
    $HotRunScript,
    $(if ($TopMost) { '--pin-only' } else { '--unpin-only' })
  )
  if ($DeviceSerial) { $pinArgs += "--pin-serial=$DeviceSerial" }
  if ($TitleMatch) { $pinArgs += "--pin-title=$TitleMatch" }
  & $DartExe @pinArgs | Out-Host
}

function Start-SlotlineEmulator {
  param(
    [string]$AvdName,
    [switch]$ShouldDock,
    [int]$PosX,
    [int]$PosY
  )
  if (-not (Test-Path -LiteralPath $EmuExe)) {
    throw "Android emulator executable not found: $EmuExe"
  }
  $online = @(Get-OnlineAdbDevices | Where-Object { $_ -like 'emulator-*' })
  if ($online.Count -gt 0) {
    Write-Host "[dev] Emulator already online: $($online -join ', ')"
    if ($ShouldDock) {
      Invoke-DockEmulator -TitleMatch $AvdName -PosX $PosX -PosY $PosY
    }
    return $online[0]
  }

  Write-Host "[dev] Starting emulator AVD '$AvdName'..."
  $prevAndroidHome = $env:ANDROID_HOME
  $prevAndroidSdkRoot = $env:ANDROID_SDK_ROOT
  $env:ANDROID_HOME = $EmuSdk
  $env:ANDROID_SDK_ROOT = $EmuSdk
  try {
    Start-Process -FilePath $EmuExe -ArgumentList @('-avd', $AvdName, '-gpu', 'auto', '-no-boot-anim') | Out-Null
  } finally {
    $env:ANDROID_HOME = $prevAndroidHome
    $env:ANDROID_SDK_ROOT = $prevAndroidSdkRoot
  }

  $deadline = (Get-Date).AddSeconds(120)
  $emuSerial = ''
  $pollCount = 0
  while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 500
    $pollCount++
    $emuList = @(Get-OnlineAdbDevices | Where-Object { $_ -like 'emulator-*' })
    if ($emuList.Count -gt 0) {
      $emuSerial = $emuList[0]
      $prevPref = $ErrorActionPreference
      $ErrorActionPreference = 'Continue'
      try {
        $bootDone = (& $AdbExe -s $emuSerial shell getprop sys.boot_completed 2>$null | Out-String).Trim()
      } finally {
        $ErrorActionPreference = $prevPref
      }
      if ($bootDone -eq '1') {
        Write-Host "[dev] Emulator ready: $emuSerial"
        break
      }
      if ($pollCount % 4 -eq 0) {
        Write-Host "[dev] Waiting for Android boot completion ($emuSerial)..."
      }
    } elseif ($pollCount % 4 -eq 0) {
      Write-Host '[dev] Waiting for emulator to register with adb...'
    }
  }

  if (-not $emuSerial) {
    throw 'Timed out waiting for Android emulator to appear in adb devices (120s).'
  }
  $prevPref = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $finalBoot = (& $AdbExe -s $emuSerial shell getprop sys.boot_completed 2>$null | Out-String).Trim()
  } finally {
    $ErrorActionPreference = $prevPref
  }
  if ($finalBoot -ne '1') {
    Write-Warning "Emulator $emuSerial appeared but sys.boot_completed='$finalBoot'."
  }
  if ($ShouldDock) {
    Start-Sleep -Milliseconds 400
    Invoke-DockEmulator -TitleMatch $AvdName -PosX $PosX -PosY $PosY
  }
  if (-not $NoPin) {
    Invoke-EmulatorPinOnce -TitleMatch $AvdName -DeviceSerial $emuSerial -TopMost $true
  }
  return $emuSerial
}

function Ensure-PubGet {
  $pkgConfig = Join-Path $SlotlineDir '.dart_tool\package_config.json'
  $pubspecYaml = Join-Path $SlotlineDir 'pubspec.yaml'
  $pubspecLock = Join-Path $SlotlineDir 'pubspec.lock'
  $needPubGet = -not (Test-Path -LiteralPath $pkgConfig)
  if (-not $needPubGet) {
    $pkgMtime = (Get-Item -LiteralPath $pkgConfig).LastWriteTimeUtc
    if ((Test-Path -LiteralPath $pubspecYaml) -and ((Get-Item -LiteralPath $pubspecYaml).LastWriteTimeUtc -gt $pkgMtime)) {
      $needPubGet = $true
    } elseif ((Test-Path -LiteralPath $pubspecLock) -and ((Get-Item -LiteralPath $pubspecLock).LastWriteTimeUtc -gt $pkgMtime)) {
      $needPubGet = $true
    }
  }
  if ($needPubGet) {
    Write-Host '[dev] Running flutter pub get...'
    & $FlutterBat pub get
    if ($LASTEXITCODE -ne 0) {
      throw "flutter pub get failed with exit code $LASTEXITCODE"
    }
  }
}

# 计算原生 Android 与依赖清单指纹（仅扫描文件元信息，约 15ms）。
# 只要原生层与 pubspec 未变化，就无需重跑 Gradle（省 ~22s）与重装 95MB Debug APK（省 ~3s）。
function Get-NativeBuildFingerprint {
  $entries = New-Object 'System.Collections.Generic.List[string]'
  foreach ($rel in @('pubspec.yaml', 'pubspec.lock')) {
    $full = Join-Path $SlotlineDir $rel
    if (Test-Path -LiteralPath $full) {
      $item = Get-Item -LiteralPath $full
      [void]$entries.Add("$rel|$($item.Length)|$($item.LastWriteTimeUtc.Ticks)")
    }
  }
  $androidDir = Join-Path $SlotlineDir 'android'
  if (Test-Path -LiteralPath $androidDir) {
    $skipDirs = @('.gradle', '.kotlin', 'build', '.cxx')
    $queue = New-Object 'System.Collections.Generic.Queue[System.IO.DirectoryInfo]'
    $queue.Enqueue([System.IO.DirectoryInfo]::new($androidDir))
    $rootPrefixLen = $SlotlineDir.Length + 1
    while ($queue.Count -gt 0) {
      $dir = $queue.Dequeue()
      foreach ($sub in $dir.EnumerateDirectories()) {
        if ($skipDirs -contains $sub.Name) { continue }
        $queue.Enqueue($sub)
      }
      foreach ($f in $dir.EnumerateFiles()) {
        if ($f.Name -eq 'local.properties') { continue }
        $relPath = $f.FullName.Substring($rootPrefixLen).Replace('\', '/')
        [void]$entries.Add("$relPath|$($f.Length)|$($f.LastWriteTimeUtc.Ticks)")
      }
    }
  }
  $entries.Sort([System.StringComparer]::Ordinal)
  $joined = [string]::Join("`n", $entries)
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($joined)
    $hashBytes = $sha.ComputeHash($bytes)
    return ([System.BitConverter]::ToString($hashBytes)).Replace('-', '').ToLowerInvariant()
  } finally {
    $sha.Dispose()
  }
}

function Get-LatestDartEditUtcMs {
  $libDir = Join-Path $SlotlineDir 'lib'
  if (-not (Test-Path -LiteralPath $libDir)) { return [int64]0 }
  $maxTicks = [int64]0
  foreach ($f in [System.IO.DirectoryInfo]::new($libDir).EnumerateFiles('*.dart', [System.IO.SearchOption]::AllDirectories)) {
    $ticks = $f.LastWriteTimeUtc.Ticks
    if ($ticks -gt $maxTicks) { $maxTicks = $ticks }
  }
  if ($maxTicks -eq 0) { return [int64]0 }
  return [DateTimeOffset]::new($maxTicks, [TimeSpan]::Zero).ToUnixTimeMilliseconds()
}

function Get-DeviceAppStatus {
  param([string]$Serial)
  $prevPref = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $shellCmd = "dumpsys package $AppPackage | grep -E 'lastUpdateTime=|flags=\[' ; P=`$(pidof $AppPackage) ; echo '---PID---' ; echo `"`$P`" ; echo '---VM---' ; if [ -n `"`$P`" ]; then logcat -d --pid=`"`$P`" -s flutter 2>/dev/null | grep 'The Dart VM service is listening' | tail -n 1; fi"
    $raw = (& $AdbExe -s $Serial shell $shellCmd 2>$null | Out-String)
  } finally {
    $ErrorActionPreference = $prevPref
  }
  $isDebug = $raw -match 'DEBUGGABLE'
  $lastUpdate = ''
  if ($raw -match 'lastUpdateTime=([^\r\n]+)') {
    $lastUpdate = $Matches[1].Trim()
  }
  $pidStr = ''
  if ($raw -match '---PID---\r?\n([^\r\n-]*)\r?\n---VM---') {
    $pidStr = $Matches[1].Trim()
  }
  $vmLine = ''
  if ($raw -match '---VM---\r?\n([\s\S]*)$') {
    $vmLine = $Matches[1].Trim()
  }
  return [pscustomobject]@{
    IsDebuggable   = $isDebug
    LastUpdateTime = $lastUpdate
    RunningPid     = $pidStr
    HasVmLog       = ($vmLine -like '*Dart VM service is listening*')
  }
}

function Get-StateFilePath {
  param([string]$Serial)
  $safe = ($Serial -replace '[^a-zA-Z0-9._-]', '_')
  return (Join-Path $SlotlineDir ".dart_tool\slotline_dev_state_$safe.json")
}

function Show-Help {
  Write-Host 'SlotLine Flutter Hot Reload & Live Preview CLI'
  Write-Host ''
  Write-Host 'Usage: .\slotline\tool\dev.cmd <command> [options]'
  Write-Host ''
  Write-Host 'Commands:'
  Write-Host '  web       Serve full app for VS Code Simple Browser with auto reload'
  Write-Host '            Options: -Port <8765> -Target <file> -NoWatch'
  Write-Host '  run       Start fast Hot Reload session (auto-attaches when native layer unchanged)'
  Write-Host '            Keeps emulator pinned on top by default (pass -NoPin to disable).'
  Write-Host '            Options: -Avd <test36|test37> -Device <id> -Target <file> -Rebuild -NoWatch -NoPin'
  Write-Host '  emu       Start Android emulator and wait until boot completes'
  Write-Host '            Options: -Avd <test36|test37> -Dock -NoPin -X <int> -Y <int>'
  Write-Host '  preview   Start Flutter Widget Preview (live UI component preview)'
  Write-Host '            Options: -WebServer'
  Write-Host '  dock      Move emulator window to right side of screen'
  Write-Host '            Options: -Avd <title> -X <int> -Y <int>'
  Write-Host '  pin       Keep emulator window (and toolbar) always on top'
  Write-Host '            Options: -Avd <title>'
  Write-Host '  unpin     Disable always-on-top for emulator window'
  Write-Host '            Options: -Avd <title>'
  Write-Host '  devices   List adb devices, AVDs, and Flutter devices'
  Write-Host '  help      Show this help message'
}

switch ($Command) {
  'help' {
    Show-Help
  }
  'devices' {
    Write-Host '=== adb devices ==='
    & $AdbExe devices
    Write-Host ''
    Write-Host '=== AVDs ==='
    & $EmuExe -list-avds
    Write-Host ''
    Write-Host '=== flutter devices ==='
    & $FlutterBat devices
  }
  'dock' {
    Invoke-DockEmulator -TitleMatch $Avd -PosX $X -PosY $Y
  }
  'pin' {
    $pinMatch = if ($PSBoundParameters.ContainsKey('Avd')) { $Avd } else { '' }
    Invoke-EmulatorPinOnce -TitleMatch $pinMatch -DeviceSerial $Device -TopMost $true
  }
  'unpin' {
    $pinMatch = if ($PSBoundParameters.ContainsKey('Avd')) { $Avd } else { '' }
    Invoke-EmulatorPinOnce -TitleMatch $pinMatch -DeviceSerial $Device -TopMost $false
  }
  'emu' {
    [void](Start-SlotlineEmulator -AvdName $Avd -ShouldDock:$Dock -PosX $X -PosY $Y)
  }
  'run' {
    Set-Location -LiteralPath $SlotlineDir
    Ensure-PubGet
    $online = @(Get-OnlineAdbDevices)
    $targetDevice = $Device
    if (-not $targetDevice) {
      if ($online.Count -gt 0) {
        $targetDevice = $online[0]
        Write-Host "[dev] Using online device: $targetDevice"
      } else {
        $targetDevice = Start-SlotlineEmulator -AvdName $Avd -ShouldDock -PosX $X -PosY $Y
        $online = @($targetDevice)
      }
    }

    $isAndroidAdbDevice = ($online -contains $targetDevice)
    $normalizedTarget = $Target.Replace('\', '/')
    $stateFile = Get-StateFilePath -Serial $targetDevice
    $nativeHash = ''
    $useFastAttach = $false
    $autoRestartOnReady = $false

    if ($isAndroidAdbDevice -and (-not $Rebuild) -and ($normalizedTarget -eq 'lib/main.dart')) {
      $nativeHash = Get-NativeBuildFingerprint
      if (Test-Path -LiteralPath $stateFile) {
        $devStatus = $null
        $cachedState = $null
        try {
          $cachedState = Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json
          $devStatus = Get-DeviceAppStatus -Serial $targetDevice
        } catch {
          $cachedState = $null
          $devStatus = $null
        }
        if ($null -ne $cachedState -and
            $null -ne $devStatus -and
            $devStatus.IsDebuggable -and
            $devStatus.LastUpdateTime -and
            ($cachedState.nativeHash -eq $nativeHash) -and
            ($cachedState.lastUpdateTime -eq $devStatus.LastUpdateTime)) {
          $useFastAttach = $true
          $latestDartMs = Get-LatestDartEditUtcMs
          $builtAtMs = [int64]$cachedState.builtAtUtcMs
          if ($latestDartMs -gt $builtAtMs) {
            $autoRestartOnReady = $true
          }
          $prevPref = $ErrorActionPreference
          $ErrorActionPreference = 'Continue'
          try {
            if ($devStatus.RunningPid) {
              if (-not $devStatus.HasVmLog) {
                # 进程在线但 logcat 环形缓冲已冲掉 VM Service 日志，温和重启以确保秒连。
                Write-Host '[dev] Fast-Attach: refreshing app process for clean VM Service log...'
                & $AdbExe -s $targetDevice shell am force-stop $AppPackage 2>&1 | Out-Null
                & $AdbExe -s $targetDevice shell am start -n $AppActivity 2>&1 | Out-Null
              } else {
                Write-Host "[dev] Fast-Attach: reusing installed Debug APK & running process (PID=$($devStatus.RunningPid))..."
                & $AdbExe -s $targetDevice shell am start -n $AppActivity 2>&1 | Out-Null
              }
            } else {
              Write-Host '[dev] Fast-Attach: native layer unchanged -> skipping Gradle & APK reinstall, launching app in parallel...'
              & $AdbExe -s $targetDevice shell am start -n $AppActivity 2>&1 | Out-Null
            }
          } finally {
            $ErrorActionPreference = $prevPref
          }
        }
      }
    } elseif ($isAndroidAdbDevice -and ($normalizedTarget -eq 'lib/main.dart')) {
      $nativeHash = Get-NativeBuildFingerprint
    }

    $pinArgs = @()
    if (($targetDevice -like 'emulator-*') -and (-not $NoPin)) {
      $pinMatch = if ($PSBoundParameters.ContainsKey('Avd')) { $Avd } else { '' }
      $pinArgs += "--pin-serial=$targetDevice"
      if ($pinMatch) { $pinArgs += "--pin-title=$pinMatch" }
    }

    if ($useFastAttach) {
      $attachArgs = @(
        'tool\hot_run.dart',
        '--flutter-cmd=attach',
        "--flutter-bin=$FlutterBat"
      ) + $pinArgs
      if ($autoRestartOnReady) {
        $attachArgs += '--auto-restart-on-ready'
      }
      if ($NoWatch) {
        $attachArgs += '--no-watch'
      }
      $attachArgs += @(
        '-d', $targetDevice,
        '-t', $Target,
        '--suppress-analytics'
      )
      & $DartExe @attachArgs
      exit $LASTEXITCODE
    }

    if ($Rebuild) {
      Write-Host '[dev] -Rebuild specified -> running full Gradle build & install...'
    } else {
      Write-Host '[dev] Native layer/state changed (or first run) -> building & installing Debug APK (subsequent runs will use Fast-Attach)...'
    }

    $dartArgs = @(
      'tool\hot_run.dart',
      '--flutter-cmd=run',
      "--flutter-bin=$FlutterBat"
    ) + $pinArgs
    if ($nativeHash) {
      $dartArgs += @(
        "--state-file=$stateFile",
        "--native-hash=$nativeHash",
        "--adb-bin=$AdbExe",
        "--device-serial=$targetDevice"
      )
    }
    if ($NoWatch) {
      $dartArgs += '--no-watch'
    }
    $dartArgs += @(
      '-d', $targetDevice,
      '-t', $Target,
      '--no-pub',
      '--suppress-analytics'
    )
    & $DartExe @dartArgs
    exit $LASTEXITCODE
  }
  'web' {
    Set-Location -LiteralPath $SlotlineDir
    Ensure-PubGet
    $dartArgs = @(
      'tool\hot_run.dart',
      "--flutter-bin=$FlutterBat",
      '-d', 'web-server',
      '--web-hostname=127.0.0.1',
      "--web-port=$Port",
      '-t', $Target,
      '--no-pub',
      '--suppress-analytics'
    )
    if ($NoWatch) {
      $dartArgs += '--no-watch'
    }
    Write-Host "[dev] Starting SlotLine Web Live Preview at http://127.0.0.1:$Port"
    Write-Host "[dev] Open in VS Code: Ctrl+Shift+P -> Simple Browser: Show -> http://127.0.0.1:$Port"
    & $DartExe @dartArgs
    exit $LASTEXITCODE
  }
  'preview' {
    Set-Location -LiteralPath $SlotlineDir
    Ensure-PubGet
    $previewArgs = @('widget-preview', 'start')
    if ($WebServer) {
      $previewArgs += '--web-server'
    }
    Write-Host '[dev] Starting Flutter Widget Preview...'
    & $FlutterBat @previewArgs
    exit $LASTEXITCODE
  }
}
