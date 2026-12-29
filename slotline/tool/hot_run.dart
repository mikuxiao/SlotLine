import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

const _defaultFlutterBat = r'E:\Tools\dev\flutter-sdk\bin\flutter.bat';
const _appPackageName = 'com.mikuxiao.slotline';

Future<void> main(List<String> args) async {
  var watchEnabled = true;
  var debounceMs = 350;
  var reloadKey = 'r';
  var flutterCmd = 'run';
  var flutterBat = Platform.environment['FLUTTER_BAT'] ?? _defaultFlutterBat;
  var autoRestartOnReady = false;
  var pinOnly = false;
  var unpinOnly = false;
  String? pinSerial;
  String? pinTitle;
  String? stateFilePath;
  String? nativeHash;
  String? adbBin;
  String? deviceSerial;
  final flutterArgs = <String>[];

  for (final arg in args) {
    if (arg == '--no-watch') {
      watchEnabled = false;
    } else if (arg == '--auto-restart-on-ready') {
      autoRestartOnReady = true;
    } else if (arg == '--pin-only') {
      pinOnly = true;
    } else if (arg == '--unpin-only') {
      unpinOnly = true;
    } else if (arg.startsWith('--flutter-cmd=')) {
      final candidate = arg.substring('--flutter-cmd='.length);
      if (candidate == 'run' || candidate == 'attach') {
        flutterCmd = candidate;
      }
    } else if (arg.startsWith('--reload-key=')) {
      final candidate = arg.substring('--reload-key='.length);
      if (candidate == 'r' || candidate == 'R') {
        reloadKey = candidate;
      }
    } else if (arg.startsWith('--flutter-bin=')) {
      flutterBat = arg.substring('--flutter-bin='.length);
    } else if (arg.startsWith('--debounce-ms=')) {
      final parsed = int.tryParse(arg.substring('--debounce-ms='.length));
      if (parsed != null && parsed >= 50) {
        debounceMs = parsed;
      }
    } else if (arg.startsWith('--pin-serial=')) {
      pinSerial = arg.substring('--pin-serial='.length);
    } else if (arg.startsWith('--pin-title=')) {
      pinTitle = arg.substring('--pin-title='.length);
    } else if (arg.startsWith('--state-file=')) {
      stateFilePath = arg.substring('--state-file='.length);
    } else if (arg.startsWith('--native-hash=')) {
      nativeHash = arg.substring('--native-hash='.length);
    } else if (arg.startsWith('--adb-bin=')) {
      adbBin = arg.substring('--adb-bin='.length);
    } else if (arg.startsWith('--device-serial=')) {
      deviceSerial = arg.substring('--device-serial='.length);
    } else {
      flutterArgs.add(arg);
    }
  }

  // 单次置顶/取消置顶模式：直接用原生 Win32 FFI 执行（< 5ms，无需 PowerShell 编译 C#）。
  if (pinOnly || unpinOnly) {
    final pinner = _Win32EmulatorPinner.tryCreate();
    if (pinner == null) {
      stderr.writeln('[hot_run] Win32 pinner unavailable on this platform.');
      exit(1);
    }
    pinner.setTopMost(
      titleMatch: pinTitle ?? '',
      deviceSerial: pinSerial ?? '',
      topMost: pinOnly,
      quiet: false,
    );
    exit(0);
  }

  final pinner = (pinSerial != null && pinSerial.isNotEmpty)
      ? _Win32EmulatorPinner.tryCreate()
      : null;
  Timer? pinWatchdogTimer;
  if (pinner != null) {
    pinner.setTopMost(
      titleMatch: pinTitle ?? '',
      deviceSerial: pinSerial!,
      topMost: true,
      quiet: false,
    );
    pinWatchdogTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      pinner.setTopMost(
        titleMatch: pinTitle ?? '',
        deviceSerial: pinSerial!,
        topMost: true,
        quiet: true,
      );
    });
  }

  stdout.writeln(
    '[hot_run] Starting: $flutterBat $flutterCmd ${flutterArgs.join(' ')}',
  );

  final process = await Process.start(
    'cmd.exe',
    <String>['/c', flutterBat, flutterCmd, ...flutterArgs],
    runInShell: false,
  );

  var isReady = false;
  var isShuttingDown = false;
  Timer? reloadTimer;
  Timer? fallbackRestartTimer;
  String? lastChangedPath;
  StreamSubscription<FileSystemEvent>? watchSub;
  StreamSubscription<List<int>>? stdinSub;
  StreamSubscription<ProcessSignal>? sigintSub;
  var rawModeChanged = false;
  var prevEchoMode = true;
  var prevLineMode = true;

  void restoreTerminal() {
    if (!rawModeChanged) return;
    try {
      stdin.echoMode = prevEchoMode;
      stdin.lineMode = prevLineMode;
    } catch (_) {
      // Ignore non-TTY stdin errors.
    }
    rawModeChanged = false;
  }

  Future<void> persistDevState() async {
    final targetStatePath = stateFilePath;
    final hash = nativeHash;
    final adb = adbBin;
    final serial = deviceSerial;
    if (targetStatePath == null ||
        targetStatePath.isEmpty ||
        hash == null ||
        hash.isEmpty ||
        adb == null ||
        adb.isEmpty ||
        serial == null ||
        serial.isEmpty) {
      return;
    }
    try {
      final result = await Process.run(adb, <String>[
        '-s',
        serial,
        'shell',
        'dumpsys package $_appPackageName',
      ]);
      if (result.exitCode != 0) return;
      final out = '${result.stdout}';
      final updateMatch = RegExp(
        r'lastUpdateTime=([^\r\n]+)',
      ).firstMatch(out);
      final isDebuggable = out.contains('DEBUGGABLE');
      if (!isDebuggable || updateMatch == null) return;
      final lastUpdateTime = updateMatch.group(1)!.trim();
      final payload = <String, Object?>{
        'nativeHash': hash,
        'lastUpdateTime': lastUpdateTime,
        'builtAtUtcMs': DateTime.now().toUtc().millisecondsSinceEpoch,
      };
      final file = File(targetStatePath);
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(payload));
    } catch (_) {
      // 缓存写入失败不影响主开发会话。
    }
  }

  final outBuffer = StringBuffer();
  void inspectOutput(List<int> chunk) {
    final decoded = utf8.decode(chunk, allowMalformed: true);
    outBuffer.write(decoded);
    final text = outBuffer.toString();
    if (!isReady) {
      if (text.contains('Flutter run key commands.') ||
          text.contains('To hot reload changes while running')) {
        isReady = true;
        outBuffer.clear();
        final watchLabel = watchEnabled
            ? 'Watching lib/ for .dart saves (auto reload key: $reloadKey).'
            : 'Auto-watch disabled (--no-watch). Press r to hot reload.';
        stdout.writeln('\n[hot_run] Ready ($flutterCmd). $watchLabel');
        if (flutterCmd == 'run') {
          unawaited(persistDevState());
        }
        if (autoRestartOnReady && !isShuttingDown) {
          stdout.writeln(
            '[hot_run] Detected offline Dart edits -> syncing via Hot Restart (R)...',
          );
          process.stdin.write('R');
          unawaited(process.stdin.flush());
        }
      } else if (outBuffer.length > 4096) {
        final tail = text.substring(text.length - 1024);
        outBuffer
          ..clear()
          ..write(tail);
      }
      return;
    }

    // 热重载因新增字段/构造改动被 VM 拒绝或提示需热重启时，自动升级为 Hot Restart (R)。
    if (!isShuttingDown &&
        (text.contains('Hot reload was rejected') ||
            text.contains('Try performing a hot restart') ||
            text.contains('perform a hot restart') ||
            text.contains('Some program elements were changed during reload'))) {
      outBuffer.clear();
      fallbackRestartTimer?.cancel();
      fallbackRestartTimer = Timer(const Duration(milliseconds: 250), () {
        if (!isReady || isShuttingDown) return;
        stdout.writeln(
          '[hot_run] Hot Reload rejected/incomplete -> auto upgrading to Hot Restart (R)...',
        );
        process.stdin.write('R');
        unawaited(process.stdin.flush());
      });
    } else if (outBuffer.length > 2048) {
      final tail = text.substring(text.length - 512);
      outBuffer
        ..clear()
        ..write(tail);
    }
  }

  final stdoutSub = process.stdout.listen((chunk) {
    stdout.add(chunk);
    inspectOutput(chunk);
  });
  final stderrSub = process.stderr.listen(stderr.add);

  final libDir = Directory('lib');
  if (watchEnabled && libDir.existsSync()) {
    watchSub = libDir.watch(recursive: true).listen((event) {
      if (!isReady || isShuttingDown) return;
      if (!event.path.endsWith('.dart')) return;
      lastChangedPath = event.path;
      reloadTimer?.cancel();
      reloadTimer = Timer(Duration(milliseconds: debounceMs), () {
        if (!isReady || isShuttingDown) return;
        final changed = lastChangedPath ?? 'lib/';
        final action = reloadKey == 'R' ? 'Hot Restart' : 'Hot Reload';
        stdout.writeln(
          '[hot_run] Change detected ($changed) -> $action ($reloadKey)',
        );
        process.stdin.write(reloadKey);
        unawaited(process.stdin.flush());
      });
    });
  } else if (watchEnabled) {
    stdout.writeln(
      '[hot_run] Warning: lib/ directory not found; auto-watch skipped.',
    );
  }

  try {
    if (stdin.hasTerminal) {
      prevEchoMode = stdin.echoMode;
      prevLineMode = stdin.lineMode;
      stdin.echoMode = false;
      stdin.lineMode = false;
      rawModeChanged = true;
    }
  } catch (_) {
    rawModeChanged = false;
  }

  stdinSub = stdin.listen(
    (bytes) {
      if (isShuttingDown) return;
      process.stdin.add(bytes);
      unawaited(process.stdin.flush());
    },
    onError: (_) {},
  );

  try {
    sigintSub = ProcessSignal.sigint.watch().listen((_) {
      if (isShuttingDown) return;
      isShuttingDown = true;
      reloadTimer?.cancel();
      fallbackRestartTimer?.cancel();
      pinWatchdogTimer?.cancel();
      restoreTerminal();
      final stopKey = flutterCmd == 'attach' ? 'd' : 'q';
      stdout.writeln(
        '\n[hot_run] Stopping flutter $flutterCmd (key: $stopKey)...',
      );
      try {
        process.stdin.write(stopKey);
        unawaited(process.stdin.flush());
      } catch (_) {
        process.kill();
      }
    });
  } catch (_) {
    // Signal watching may be unsupported in some redirected shells.
  }

  final exitCodeValue = await process.exitCode;
  isShuttingDown = true;
  reloadTimer?.cancel();
  fallbackRestartTimer?.cancel();
  pinWatchdogTimer?.cancel();
  await watchSub?.cancel();
  await stdinSub.cancel();
  await sigintSub?.cancel();
  await stdoutSub.cancel();
  await stderrSub.cancel();
  restoreTerminal();
  exit(exitCodeValue);
}

// ============================================================================
// 原生 Win32 FFI 窗口置顶（零外部依赖、零 csc.exe 编译、零额外 PowerShell 进程）
// ============================================================================

typedef _EnumWindowsProcNative = Int32 Function(IntPtr hwnd, IntPtr lParam);
typedef _EnumWindowsNative = Int32 Function(
  Pointer<NativeFunction<_EnumWindowsProcNative>> lpEnumFunc,
  IntPtr lParam,
);
typedef _EnumWindowsDart = int Function(
  Pointer<NativeFunction<_EnumWindowsProcNative>> lpEnumFunc,
  int lParam,
);

typedef _IsWindowVisibleNative = Int32 Function(IntPtr hwnd);
typedef _IsWindowVisibleDart = int Function(int hwnd);

typedef _GetWindowTextLengthWNative = Int32 Function(IntPtr hwnd);
typedef _GetWindowTextLengthWDart = int Function(int hwnd);

typedef _GetWindowTextWNative = Int32 Function(
  IntPtr hwnd,
  Pointer<Uint16> lpString,
  Int32 nMaxCount,
);
typedef _GetWindowTextWDart = int Function(
  int hwnd,
  Pointer<Uint16> lpString,
  int nMaxCount,
);

typedef _GetWindowThreadProcessIdNative = Uint32 Function(
  IntPtr hwnd,
  Pointer<Uint32> lpdwProcessId,
);
typedef _GetWindowThreadProcessIdDart = int Function(
  int hwnd,
  Pointer<Uint32> lpdwProcessId,
);

typedef _GetWindowNative = IntPtr Function(IntPtr hwnd, Uint32 uCmd);
typedef _GetWindowDart = int Function(int hwnd, int uCmd);

typedef _SetWindowPosNative = Int32 Function(
  IntPtr hwnd,
  IntPtr hWndInsertAfter,
  Int32 x,
  Int32 y,
  Int32 cx,
  Int32 cy,
  Uint32 uFlags,
);
typedef _SetWindowPosDart = int Function(
  int hwnd,
  int hWndInsertAfter,
  int x,
  int y,
  int cx,
  int cy,
  int uFlags,
);

typedef _GetWindowLongPtrWNative = IntPtr Function(IntPtr hwnd, Int32 nIndex);
typedef _GetWindowLongPtrWDart = int Function(int hwnd, int nIndex);

typedef _GetProcessHeapNative = IntPtr Function();
typedef _GetProcessHeapDart = int Function();

typedef _HeapAllocNative = Pointer<Void> Function(
  IntPtr hHeap,
  Uint32 dwFlags,
  IntPtr dwBytes,
);
typedef _HeapAllocDart = Pointer<Void> Function(
  int hHeap,
  int dwFlags,
  int dwBytes,
);

typedef _HeapFreeNative = Int32 Function(
  IntPtr hHeap,
  Uint32 dwFlags,
  Pointer<Void> lpMem,
);
typedef _HeapFreeDart = int Function(
  int hHeap,
  int dwFlags,
  Pointer<Void> lpMem,
);

class _WinWindowInfo {
  const _WinWindowInfo({
    required this.handle,
    required this.pid,
    required this.title,
    required this.isOwner,
  });

  final int handle;
  final int pid;
  final String title;
  final bool isOwner;
}

class _Win32EmulatorPinner {
  _Win32EmulatorPinner._(
    this._heap,
    this._heapAlloc,
    this._heapFree,
    this._enumWindows,
    this._isWindowVisible,
    this._getWindowTextLengthW,
    this._getWindowTextW,
    this._getWindowThreadProcessId,
    this._getWindow,
    this._setWindowPos,
    this._getWindowLongPtrW,
  );

  static const int _gwlExStyle = -20;
  static const int _wsExTopMost = 0x8;
  static const int _gwOwner = 4;
  static const List<int> _flagCandidates = <int>[
    0x0013, // SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE
    0x0413, // + SWP_NOSENDCHANGING
    0x0613, // + SWP_NOSENDCHANGING | SWP_NOOWNERZORDER
  ];

  final int _heap;
  final _HeapAllocDart _heapAlloc;
  final _HeapFreeDart _heapFree;
  final _EnumWindowsDart _enumWindows;
  final _IsWindowVisibleDart _isWindowVisible;
  final _GetWindowTextLengthWDart _getWindowTextLengthW;
  final _GetWindowTextWDart _getWindowTextW;
  final _GetWindowThreadProcessIdDart _getWindowThreadProcessId;
  final _GetWindowDart _getWindow;
  final _SetWindowPosDart _setWindowPos;
  final _GetWindowLongPtrWDart _getWindowLongPtrW;

  static _Win32EmulatorPinner? tryCreate() {
    if (!Platform.isWindows) return null;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final user32 = DynamicLibrary.open('user32.dll');
      final getProcessHeap = kernel32
          .lookupFunction<_GetProcessHeapNative, _GetProcessHeapDart>(
            'GetProcessHeap',
          );
      final heap = getProcessHeap();
      if (heap == 0) return null;
      final getLongName = sizeOf<IntPtr>() == 8
          ? 'GetWindowLongPtrW'
          : 'GetWindowLongW';
      return _Win32EmulatorPinner._(
        heap,
        kernel32.lookupFunction<_HeapAllocNative, _HeapAllocDart>('HeapAlloc'),
        kernel32.lookupFunction<_HeapFreeNative, _HeapFreeDart>('HeapFree'),
        user32.lookupFunction<_EnumWindowsNative, _EnumWindowsDart>(
          'EnumWindows',
        ),
        user32.lookupFunction<_IsWindowVisibleNative, _IsWindowVisibleDart>(
          'IsWindowVisible',
        ),
        user32.lookupFunction<
          _GetWindowTextLengthWNative,
          _GetWindowTextLengthWDart
        >('GetWindowTextLengthW'),
        user32.lookupFunction<_GetWindowTextWNative, _GetWindowTextWDart>(
          'GetWindowTextW',
        ),
        user32.lookupFunction<
          _GetWindowThreadProcessIdNative,
          _GetWindowThreadProcessIdDart
        >('GetWindowThreadProcessId'),
        user32.lookupFunction<_GetWindowNative, _GetWindowDart>('GetWindow'),
        user32.lookupFunction<_SetWindowPosNative, _SetWindowPosDart>(
          'SetWindowPos',
        ),
        user32.lookupFunction<_GetWindowLongPtrWNative, _GetWindowLongPtrWDart>(
          getLongName,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  bool _isTopMost(int hwnd) =>
      (_getWindowLongPtrW(hwnd, _gwlExStyle) & _wsExTopMost) != 0;

  List<String> _resolveTitleCandidates({
    required String titleMatch,
    required String deviceSerial,
  }) {
    final candidates = <String>[];
    final emuMatch = RegExp(r'^emulator-(\d+)$').firstMatch(deviceSerial);
    if (emuMatch != null) {
      candidates.add(':${emuMatch.group(1)}');
    }
    final trimmed = titleMatch.trim();
    if (trimmed.isNotEmpty && !candidates.contains(trimmed)) {
      candidates.add(trimmed);
    }
    if (!candidates.contains('Android Emulator')) {
      candidates.add('Android Emulator');
    }
    return candidates;
  }

  void setTopMost({
    required String titleMatch,
    required String deviceSerial,
    required bool topMost,
    required bool quiet,
  }) {
    final candidates = _resolveTitleCandidates(
      titleMatch: titleMatch,
      deviceSerial: deviceSerial,
    );
    final windows = <_WinWindowInfo>[];
    final pidPtr = _heapAlloc(_heap, 0, 4).cast<Uint32>();
    if (pidPtr == nullptr) return;

    late final NativeCallable<_EnumWindowsProcNative> callable;
    try {
      callable = NativeCallable<_EnumWindowsProcNative>.isolateLocal(
        (int hwnd, int lParam) {
          if (_isWindowVisible(hwnd) != 0) {
            final len = _getWindowTextLengthW(hwnd);
            if (len > 0) {
              final buf = _heapAlloc(_heap, 0, (len + 2) * 2).cast<Uint16>();
              if (buf != nullptr) {
                try {
                  final written = _getWindowTextW(hwnd, buf, len + 2);
                  if (written > 0) {
                    final title = String.fromCharCodes(
                      buf.asTypedList(written),
                    );
                    pidPtr.value = 0;
                    _getWindowThreadProcessId(hwnd, pidPtr);
                    final owner = _getWindow(hwnd, _gwOwner);
                    windows.add(
                      _WinWindowInfo(
                        handle: hwnd,
                        pid: pidPtr.value,
                        title: title,
                        isOwner: owner == 0,
                      ),
                    );
                  }
                } finally {
                  _heapFree(_heap, 0, buf.cast<Void>());
                }
              }
            }
          }
          return 1;
        },
        exceptionalReturn: 0,
      );
      _enumWindows(callable.nativeFunction, 0);
    } finally {
      callable.close();
      _heapFree(_heap, 0, pidPtr.cast<Void>());
    }

    final targetPids = <int>{};
    for (final token in candidates) {
      final needle = token.toLowerCase();
      for (final w in windows) {
        if (w.title.toLowerCase().contains(needle)) {
          targetPids.add(w.pid);
        }
      }
      if (targetPids.isNotEmpty) break;
    }

    if (targetPids.isEmpty) {
      if (!quiet) {
        stdout.writeln(
          '[dev] No visible emulator window matched (${candidates.join(', ')}).',
        );
      }
      return;
    }

    final hAfter = topMost ? -1 : -2;
    final matched =
        windows.where((w) => targetPids.contains(w.pid)).toList()
          ..sort((a, b) => (a.isOwner ? 0 : 1).compareTo(b.isOwner ? 0 : 1));

    for (final w in matched) {
      final currentState = _isTopMost(w.handle);
      if (quiet && currentState == topMost) continue;
      var ok = false;
      var state = currentState;
      var usedFlags = 0;
      for (final flags in _flagCandidates) {
        usedFlags = flags;
        ok = _setWindowPos(w.handle, hAfter, 0, 0, 0, 0, flags) != 0;
        state = _isTopMost(w.handle);
        if (state == topMost) break;
      }
      if (!quiet) {
        stdout.writeln(
          "[dev] PID=${w.pid} owner=${w.isOwner} '${w.title}' -> ok=$ok flags=0x${usedFlags.toRadixString(16).toUpperCase()} TopMost=$state",
        );
      }
    }
  }
}
