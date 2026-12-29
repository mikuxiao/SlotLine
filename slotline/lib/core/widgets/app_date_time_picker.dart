import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:table_calendar/table_calendar.dart';

import '../constants/app_constants.dart';
import '../theme/app_motion.dart';
import '../theme/app_theme.dart';
import '../utils/time_utils.dart';
import 'app_ui_kit.dart';
import 'ui_scale.dart';

/// 应用统一风格的中文日期选择悬浮卡片面板：
/// 同屏集成「手动输入日期 + 快捷跳日 + 中文月历（含年月快选）」，
/// 无需切换至系统英文弹窗，输入与点选实时双向联动。
Future<DateTime?> showAppDatePicker({
  required BuildContext context,
  required DateTime initialDate,
  required String title,
  DateTime? firstDate,
  DateTime? lastDate,
}) {
  final minDay = TimeUtils.dayStartOf(firstDate ?? DateTime(1970, 1, 1));
  final maxDay = TimeUtils.dayStartOf(lastDate ?? DateTime(2100, 12, 31));
  var initial = TimeUtils.dayStartOf(initialDate);
  if (initial.isBefore(minDay)) initial = minDay;
  if (initial.isAfter(maxDay)) initial = maxDay;

  return showAppFloatingPanel<DateTime>(
    context: context,
    barrierLabel: '关闭日期选择',
    maxWidth: 380,
    beforeSwipePop: () => FocusManager.instance.primaryFocus?.unfocus(),
    builder: (_) => _AppDatePickerSheet(
      title: title,
      initialDate: initial,
      firstDate: minDay,
      lastDate: maxDay,
    ),
  );
}

/// 应用统一风格的中文时间选择悬浮卡片面板：
/// 同屏集成「小时:分钟大号手写直输 + 24 小时循环双列滚轮 + 快捷分钟/现在」，
/// 手写输入与滚轮滑动双向实时联动，彻底替代系统英文时间弹窗。
Future<TimeOfDay?> showAppTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  required String title,
}) {
  return showAppFloatingPanel<TimeOfDay>(
    context: context,
    barrierLabel: '关闭时间选择',
    maxWidth: 380,
    beforeSwipePop: () => FocusManager.instance.primaryFocus?.unfocus(),
    builder: (_) => _AppTimePickerSheet(
      title: title,
      initialTime: initialTime,
    ),
  );
}

class _AppDatePickerSheet extends StatefulWidget {
  const _AppDatePickerSheet({
    required this.title,
    required this.initialDate,
    required this.firstDate,
    required this.lastDate,
  });

  final String title;
  final DateTime initialDate;
  final DateTime firstDate;
  final DateTime lastDate;

  @override
  State<_AppDatePickerSheet> createState() => _AppDatePickerSheetState();
}

class _AppDatePickerSheetState extends State<_AppDatePickerSheet> {
  static const _weekdays = <String>['一', '二', '三', '四', '五', '六', '日'];
  static const _weekdayShort = <String>[
    '周一',
    '周二',
    '周三',
    '周四',
    '周五',
    '周六',
    '周日',
  ];
  static final RegExp _fullDateRegex = RegExp(
    r'^(\d{4})[-/.年\s]+(\d{1,2})[-/.月\s]+(\d{1,2})日?$',
  );
  static final RegExp _compact8Regex = RegExp(r'^(\d{4})(\d{2})(\d{2})$');
  static final RegExp _mdDateRegex = RegExp(
    r'^(\d{1,2})[-/.月\s]+(\d{1,2})日?$',
  );
  static final RegExp _compact4Regex = RegExp(r'^(\d{2})(\d{2})$');

  late DateTime _selectedDay;
  late DateTime _focusedDay;
  late final TextEditingController _inputCtrl;
  final FocusNode _inputFocus = FocusNode();

  bool _yearMonthMode = false;
  late int _pickerYear;
  String? _inputError;

  @override
  void initState() {
    super.initState();
    _selectedDay = widget.initialDate;
    _focusedDay = DateTime(_selectedDay.year, _selectedDay.month, 1);
    _pickerYear = _selectedDay.year;
    _inputCtrl = TextEditingController(text: _formatIsoDate(_selectedDay));
    _inputFocus.addListener(_onInputFocusChanged);
  }

  @override
  void dispose() {
    _inputFocus.removeListener(_onInputFocusChanged);
    _inputFocus.dispose();
    _inputCtrl.dispose();
    super.dispose();
  }

  void _onInputFocusChanged() {
    if (_inputFocus.hasFocus) {
      _inputCtrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _inputCtrl.text.length,
      );
      return;
    }
    // 失焦时若内容为空或非法，恢复当前选中日期展示，避免脏文本残留。
    final parsed = _parseManualDate(_inputCtrl.text);
    if (parsed == null) {
      _syncInputText(_selectedDay);
      if (_inputError != null) setState(() => _inputError = null);
    }
  }

  String _formatIsoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-${_two(d.day)}';

  void _syncInputText(DateTime d) {
    final text = _formatIsoDate(d);
    if (_inputCtrl.text == text) return;
    _inputCtrl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  DateTime? _parseManualDate(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    int? year;
    int? month;
    int? day;

    final fullMatch = _fullDateRegex.firstMatch(trimmed);
    if (fullMatch != null) {
      year = int.tryParse(fullMatch.group(1)!);
      month = int.tryParse(fullMatch.group(2)!);
      day = int.tryParse(fullMatch.group(3)!);
    } else {
      final compact8 = _compact8Regex.firstMatch(trimmed);
      if (compact8 != null) {
        year = int.tryParse(compact8.group(1)!);
        month = int.tryParse(compact8.group(2)!);
        day = int.tryParse(compact8.group(3)!);
      } else {
        final mdMatch = _mdDateRegex.firstMatch(trimmed);
        if (mdMatch != null) {
          year = _selectedDay.year;
          month = int.tryParse(mdMatch.group(1)!);
          day = int.tryParse(mdMatch.group(2)!);
        } else {
          final compact4 = _compact4Regex.firstMatch(trimmed);
          if (compact4 != null) {
            year = _selectedDay.year;
            month = int.tryParse(compact4.group(1)!);
            day = int.tryParse(compact4.group(2)!);
          }
        }
      }
    }

    if (year == null || month == null || day == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;

    final candidate = DateTime(year, month, day);
    if (candidate.year != year ||
        candidate.month != month ||
        candidate.day != day) {
      return null;
    }
    if (candidate.isBefore(widget.firstDate) ||
        candidate.isAfter(widget.lastDate)) {
      return null;
    }
    return candidate;
  }

  void _handleManualChanged(String raw) {
    final parsed = _parseManualDate(raw);
    if (parsed != null) {
      setState(() {
        _selectedDay = parsed;
        _focusedDay = DateTime(parsed.year, parsed.month, 1);
        _pickerYear = parsed.year;
        _inputError = null;
      });
    } else if (_inputError != null) {
      setState(() => _inputError = null);
    }
  }

  void _selectDate(DateTime day, {bool unfocus = true}) {
    var clamped = TimeUtils.dayStartOf(day);
    if (clamped.isBefore(widget.firstDate)) clamped = widget.firstDate;
    if (clamped.isAfter(widget.lastDate)) clamped = widget.lastDate;
    if (unfocus) _inputFocus.unfocus();
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _selectedDay = clamped;
      _focusedDay = DateTime(clamped.year, clamped.month, 1);
      _pickerYear = clamped.year;
      _yearMonthMode = false;
      _inputError = null;
    });
    _syncInputText(clamped);
  }

  void _shiftMonth(int delta) {
    final target = DateTime(_focusedDay.year, _focusedDay.month + delta, 1);
    final minMonth = DateTime(widget.firstDate.year, widget.firstDate.month, 1);
    final maxMonth = DateTime(widget.lastDate.year, widget.lastDate.month, 1);
    if (target.isBefore(minMonth) || target.isAfter(maxMonth)) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _focusedDay = target;
      _pickerYear = target.year;
    });
  }

  void _submit() {
    final raw = _inputCtrl.text.trim();
    if (raw.isNotEmpty) {
      final parsed = _parseManualDate(raw);
      if (parsed == null) {
        setState(() => _inputError = '请输入有效日期，如 2026-12-25 或 12-25');
        return;
      }
      Navigator.of(context).pop(parsed);
      return;
    }
    Navigator.of(context).pop(_selectedDay);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = theme.textTheme;
    final tokens = context.timelineTokens;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);

    final today = TimeUtils.dayStartOf(DateTime.now());
    final quickDays = <({String label, DateTime day})>[
      (label: '昨天', day: today.subtract(const Duration(days: 1))),
      (label: '今天', day: today),
      (label: '明天', day: today.add(const Duration(days: 1))),
      (label: '下周', day: today.add(const Duration(days: 7))),
    ];
    final selectedBadge =
        '${TimeUtils.monthDay(_selectedDay)} ${_weekdayShort[_selectedDay.weekday - 1]}';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppFloatingPanelHeader(
          icon: Icons.calendar_month_rounded,
          title: widget.title,
          onClose: () => Navigator.of(context).pop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // 1. 手写直输 + 快捷跳日同屏区
              AppSurfaceCard(
                color: scheme.surfaceContainerLowest,
                borderRadius: AppConstants.cardRadius,
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TextField(
                      key: const Key('appDatePickerManualInput'),
                      controller: _inputCtrl,
                      focusNode: _inputFocus,
                      keyboardType: TextInputType.datetime,
                      textInputAction: TextInputAction.done,
                      style: text.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: AppTextStyles.tabularFigures,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '手写日期，如 2026-12-25 或 12-25',
                        errorText: _inputError,
                        prefixIcon: Icon(
                          Icons.edit_calendar_rounded,
                          size: 19,
                          color: scheme.primary,
                        ),
                        suffixIcon: IconButton(
                          tooltip: '跳到今天',
                          onPressed: () => _selectDate(today),
                          icon: Icon(
                            Icons.today_rounded,
                            size: 19,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        filled: true,
                        fillColor: dark
                            ? scheme.surfaceContainer
                            : scheme.surfaceContainerLow,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: scheme.outlineVariant,
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: scheme.outlineVariant.withValues(
                              alpha: dark ? 0.7 : 0.9,
                            ),
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: scheme.primary,
                            width: 1.5,
                          ),
                        ),
                        constraints: BoxConstraints(
                          minHeight: math.max(44.0, minTarget - 2),
                        ),
                      ),
                      onChanged: _handleManualChanged,
                      onSubmitted: (_) => _submit(),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        for (int i = 0; i < quickDays.length; i++) ...<Widget>[
                          if (i > 0) const SizedBox(width: 6),
                          Expanded(
                            child: _PickerQuickChip(
                              key: ValueKey<String>(
                                'appDateQuick-${quickDays[i].label}',
                              ),
                              label: quickDays[i].label,
                              selected: TimeUtils.isSameDay(
                                _selectedDay,
                                quickDays[i].day,
                              ),
                              dark: dark,
                              onTap: () => _selectDate(quickDays[i].day),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // 2. 中文月历（含年月快选切换）
              AppSurfaceCard(
                color: scheme.surfaceContainerLowest,
                borderRadius: AppConstants.cardRadius,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        IconButton(
                          key: const Key('appDatePrevMonthBtn'),
                          tooltip: _yearMonthMode ? '上一年' : '上个月',
                          style: IconButton.styleFrom(
                            minimumSize: Size(minTarget, minTarget),
                          ),
                          onPressed: () {
                            if (_yearMonthMode) {
                              if (_pickerYear > widget.firstDate.year) {
                                unawaited(HapticFeedback.selectionClick());
                                setState(() => _pickerYear--);
                              }
                            } else {
                              _shiftMonth(-1);
                            }
                          },
                          icon: const Icon(Icons.chevron_left_rounded),
                        ),
                        Expanded(
                          child: Center(
                            child: InkWell(
                              key: const Key('appDateYearMonthToggleBtn'),
                              borderRadius: BorderRadius.circular(10),
                              onTap: () {
                                _inputFocus.unfocus();
                                unawaited(HapticFeedback.selectionClick());
                                setState(() {
                                  _pickerYear = _focusedDay.year;
                                  _yearMonthMode = !_yearMonthMode;
                                });
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Text(
                                      _yearMonthMode
                                          ? '$_pickerYear年'
                                          : '${_focusedDay.year}年${_focusedDay.month}月',
                                      style: text.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: scheme.onSurface,
                                        fontFeatures:
                                            AppTextStyles.tabularFigures,
                                      ),
                                    ),
                                    const SizedBox(width: 2),
                                    Icon(
                                      _yearMonthMode
                                          ? Icons.expand_less_rounded
                                          : Icons.expand_more_rounded,
                                      size: 18,
                                      color: scheme.primary,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          key: const Key('appDateNextMonthBtn'),
                          tooltip: _yearMonthMode ? '下一年' : '下个月',
                          style: IconButton.styleFrom(
                            minimumSize: Size(minTarget, minTarget),
                          ),
                          onPressed: () {
                            if (_yearMonthMode) {
                              if (_pickerYear < widget.lastDate.year) {
                                unawaited(HapticFeedback.selectionClick());
                                setState(() => _pickerYear++);
                              }
                            } else {
                              _shiftMonth(1);
                            }
                          },
                          icon: const Icon(Icons.chevron_right_rounded),
                        ),
                      ],
                    ),
                    AnimatedSize(
                      duration: AppMotion.resolve(context, AppMotion.fast),
                      curve: AppMotion.emphasized,
                      alignment: Alignment.topCenter,
                      child: _yearMonthMode
                          ? _buildMonthGrid(scheme, text, dark)
                          : TableCalendar<void>(
                              firstDay: widget.firstDate,
                              lastDay: widget.lastDate,
                              focusedDay: _focusedDay,
                              currentDay: today,
                              startingDayOfWeek: StartingDayOfWeek.monday,
                              headerVisible: false,
                              availableGestures:
                                  AvailableGestures.horizontalSwipe,
                              daysOfWeekHeight: 24,
                              rowHeight: math.max(38.0, minTarget * 0.80),
                              selectedDayPredicate: (d) =>
                                  TimeUtils.isSameDay(d, _selectedDay),
                              onPageChanged: (focused) {
                                setState(() {
                                  _focusedDay = DateTime(
                                    focused.year,
                                    focused.month,
                                    1,
                                  );
                                  _pickerYear = focused.year;
                                });
                              },
                              onDaySelected: (selectedDay, _) =>
                                  _selectDate(selectedDay),
                              calendarBuilders: CalendarBuilders<void>(
                                dowBuilder: (_, day) => Center(
                                  child: Text(
                                    _weekdays[day.weekday - 1],
                                    style: AppTextStyles.axisTick.copyWith(
                                      color: tokens.axisLabel,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                defaultBuilder: (_, day, _) => _buildDayCell(
                                  day: day,
                                  scheme: scheme,
                                  tokens: tokens,
                                  dark: dark,
                                ),
                                outsideBuilder: (_, day, _) => _buildDayCell(
                                  day: day,
                                  scheme: scheme,
                                  tokens: tokens,
                                  dark: dark,
                                  outside: true,
                                ),
                                selectedBuilder: (_, day, _) => _buildDayCell(
                                  day: day,
                                  scheme: scheme,
                                  tokens: tokens,
                                  dark: dark,
                                  selected: true,
                                ),
                                todayBuilder: (_, day, _) => _buildDayCell(
                                  day: day,
                                  scheme: scheme,
                                  tokens: tokens,
                                  dark: dark,
                                  today: true,
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 3. 底部确认栏
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('appDatePickerCancelBtn'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size(minTarget, minTarget),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      key: const Key('appDatePickerConfirmBtn'),
                      style: FilledButton.styleFrom(
                        minimumSize: Size(minTarget, minTarget),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _submit,
                      child: Text(
                        '确定 · $selectedBadge',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontFeatures: AppTextStyles.tabularFigures,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      ],
    );
  }

  Widget _buildMonthGrid(ColorScheme scheme, TextTheme text, bool dark) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
      child: Column(
        children: <Widget>[
          for (int row = 0; row < 3; row++) ...<Widget>[
            if (row > 0) const SizedBox(height: 8),
            Row(
              children: <Widget>[
                for (int col = 0; col < 4; col++) ...<Widget>[
                  if (col > 0) const SizedBox(width: 8),
                  Expanded(
                    child: Builder(
                      builder: (_) {
                        final month = row * 4 + col + 1;
                        final isCurrentFocused =
                            _pickerYear == _focusedDay.year &&
                            month == _focusedDay.month;
                        final isSelectedMonth =
                            _pickerYear == _selectedDay.year &&
                            month == _selectedDay.month;
                        return _PickerQuickChip(
                          key: ValueKey<String>(
                            'appDateMonth-$_pickerYear-$month',
                          ),
                          label: '$month月',
                          selected: isSelectedMonth || isCurrentFocused,
                          dark: dark,
                          height: 42,
                          onTap: () {
                            unawaited(HapticFeedback.selectionClick());
                            setState(() {
                              _focusedDay = DateTime(_pickerYear, month, 1);
                              _yearMonthMode = false;
                            });
                          },
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDayCell({
    required DateTime day,
    required ColorScheme scheme,
    required TimelineTokens tokens,
    required bool dark,
    bool selected = false,
    bool today = false,
    bool outside = false,
  }) {
    final textColor = selected
        ? scheme.onPrimary
        : (today
              ? scheme.primary
              : (outside ? tokens.fadedText : scheme.onSurface));

    return Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary
              : (today
                    ? scheme.primaryContainer.withValues(
                        alpha: dark ? 0.45 : 0.72,
                      )
                    : Colors.transparent),
          borderRadius: BorderRadius.circular(10),
        ),
        child: SizedBox(
          width: 34,
          height: 34,
          child: Center(
            child: Text(
              '${day.day}',
              style: AppTextStyles.metaText.copyWith(
                fontSize: 13.5,
                fontWeight: (selected || today)
                    ? FontWeight.w700
                    : FontWeight.w500,
                color: textColor,
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _two(int v) => v.toString().padLeft(2, '0');
}

class _AppTimePickerSheet extends StatefulWidget {
  const _AppTimePickerSheet({
    required this.title,
    required this.initialTime,
  });

  final String title;
  final TimeOfDay initialTime;

  @override
  State<_AppTimePickerSheet> createState() => _AppTimePickerSheetState();
}

class _AppTimePickerSheetState extends State<_AppTimePickerSheet> {
  static const _quickMinutes = <int>[0, 15, 30, 45];
  static const _wheelItemExtent = 42.0;
  static final List<TextInputFormatter> _timeInputFormatters =
      <TextInputFormatter>[
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(2),
      ];

  late final ValueNotifier<int> _hourNotifier;
  late final ValueNotifier<int> _minuteNotifier;
  late final Listenable _timeListenable;

  late final TextEditingController _hourCtrl;
  late final TextEditingController _minuteCtrl;
  final FocusNode _hourFocus = FocusNode();
  final FocusNode _minuteFocus = FocusNode();

  late final FixedExtentScrollController _hourWheelCtrl;
  late final FixedExtentScrollController _minuteWheelCtrl;

  bool _syncingHourWheel = false;
  bool _syncingMinuteWheel = false;
  String? _inputError;

  int get _hour => _hourNotifier.value;
  int get _minute => _minuteNotifier.value;

  @override
  void initState() {
    super.initState();
    _hourNotifier = ValueNotifier<int>(widget.initialTime.hour);
    _minuteNotifier = ValueNotifier<int>(widget.initialTime.minute);
    _timeListenable = Listenable.merge(<Listenable>[
      _hourNotifier,
      _minuteNotifier,
    ]);
    _hourCtrl = TextEditingController(text: _two(_hour));
    _minuteCtrl = TextEditingController(text: _two(_minute));
    _hourWheelCtrl = FixedExtentScrollController(initialItem: _hour);
    _minuteWheelCtrl = FixedExtentScrollController(initialItem: _minute);
    _hourFocus.addListener(_onHourFocusChanged);
    _minuteFocus.addListener(_onMinuteFocusChanged);
  }

  @override
  void dispose() {
    _hourFocus.removeListener(_onHourFocusChanged);
    _minuteFocus.removeListener(_onMinuteFocusChanged);
    _hourFocus.dispose();
    _minuteFocus.dispose();
    _hourCtrl.dispose();
    _minuteCtrl.dispose();
    _hourWheelCtrl.dispose();
    _minuteWheelCtrl.dispose();
    _hourNotifier.dispose();
    _minuteNotifier.dispose();
    super.dispose();
  }

  void _onHourFocusChanged() {
    if (_hourFocus.hasFocus) {
      _hourCtrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _hourCtrl.text.length,
      );
      return;
    }
    _normalizeHourText();
  }

  void _onMinuteFocusChanged() {
    if (_minuteFocus.hasFocus) {
      _minuteCtrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _minuteCtrl.text.length,
      );
      return;
    }
    _normalizeMinuteText();
  }

  void _normalizeHourText() {
    final parsed = int.tryParse(_hourCtrl.text.trim());
    if (parsed != null && parsed >= 0 && parsed <= 23) {
      _setHour(parsed, fromInput: true, syncText: true);
    } else {
      _setText(_hourCtrl, _two(_hour));
    }
  }

  void _normalizeMinuteText() {
    final parsed = int.tryParse(_minuteCtrl.text.trim());
    if (parsed != null && parsed >= 0 && parsed <= 59) {
      _setMinute(parsed, fromInput: true, syncText: true);
    } else {
      _setText(_minuteCtrl, _two(_minute));
    }
  }

  void _setText(TextEditingController ctrl, String value) {
    if (ctrl.text == value) return;
    ctrl.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  void _scrollWheelTo(
    FixedExtentScrollController controller, {
    required int targetMod,
    required int modulo,
    required ValueChanged<bool> setSyncing,
  }) {
    if (!controller.hasClients) return;
    final currentRaw = controller.selectedItem;
    final currentMod = ((currentRaw % modulo) + modulo) % modulo;
    if (currentMod == targetMod) return;
    var delta = (targetMod - currentMod + modulo) % modulo;
    if (delta > modulo / 2) delta -= modulo;
    final targetRaw = currentRaw + delta;

    setSyncing(true);
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.jumpToItem(targetRaw);
      setSyncing(false);
    } else {
      unawaited(
        controller
            .animateToItem(
              targetRaw,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
            )
            .whenComplete(() {
              if (mounted) setSyncing(false);
            }),
      );
    }
  }

  void _setHour(
    int nextHour, {
    bool fromWheel = false,
    bool fromInput = false,
    bool syncText = true,
  }) {
    final clamped = nextHour.clamp(0, 23);
    _hourNotifier.value = clamped;
    if (_inputError != null) {
      setState(() => _inputError = null);
    }
    if (syncText) _setText(_hourCtrl, _two(clamped));
    if (!fromWheel) {
      _scrollWheelTo(
        _hourWheelCtrl,
        targetMod: clamped,
        modulo: 24,
        setSyncing: (v) => _syncingHourWheel = v,
      );
    }
    if (!fromInput && _hourFocus.hasFocus) {
      _hourFocus.unfocus();
    }
  }

  void _setMinute(
    int nextMinute, {
    bool fromWheel = false,
    bool fromInput = false,
    bool syncText = true,
  }) {
    final clamped = nextMinute.clamp(0, 59);
    _minuteNotifier.value = clamped;
    if (_inputError != null) {
      setState(() => _inputError = null);
    }
    if (syncText) _setText(_minuteCtrl, _two(clamped));
    if (!fromWheel) {
      _scrollWheelTo(
        _minuteWheelCtrl,
        targetMod: clamped,
        modulo: 60,
        setSyncing: (v) => _syncingMinuteWheel = v,
      );
    }
    if (!fromInput && _minuteFocus.hasFocus) {
      _minuteFocus.unfocus();
    }
  }

  void _onHourTyped(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      if (_inputError != null) setState(() => _inputError = null);
      return;
    }
    final parsed = int.tryParse(trimmed);
    if (parsed == null || parsed < 0 || parsed > 23) {
      setState(() => _inputError = '小时范围为 00–23');
      return;
    }
    _setHour(parsed, fromInput: true, syncText: false);
    if (trimmed.length >= 2) {
      _minuteFocus.requestFocus();
    }
  }

  void _onMinuteTyped(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      if (_inputError != null) setState(() => _inputError = null);
      return;
    }
    final parsed = int.tryParse(trimmed);
    if (parsed == null || parsed < 0 || parsed > 59) {
      setState(() => _inputError = '分钟范围为 00–59');
      return;
    }
    _setMinute(parsed, fromInput: true, syncText: false);
  }

  void _setToNow() {
    _hourFocus.unfocus();
    _minuteFocus.unfocus();
    unawaited(HapticFeedback.selectionClick());
    final now = DateTime.now();
    _setHour(now.hour);
    _setMinute(now.minute);
  }

  void _submit() {
    final hText = _hourCtrl.text.trim();
    final mText = _minuteCtrl.text.trim();
    final parsedH = hText.isEmpty ? _hour : int.tryParse(hText);
    final parsedM = mText.isEmpty ? _minute : int.tryParse(mText);
    if (parsedH == null ||
        parsedH < 0 ||
        parsedH > 23 ||
        parsedM == null ||
        parsedM < 0 ||
        parsedM > 59) {
      setState(() => _inputError = '请输入 00–23 时、00–59 分');
      return;
    }
    Navigator.of(context).pop(TimeOfDay(hour: parsedH, minute: parsedM));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = theme.textTheme;
    final dark = context.isDark;
    final minTarget = UiScale.minTouchTargetOf(context);

    final fieldFill = dark ? scheme.surfaceContainer : scheme.surfaceContainerLow;
    final fieldBorder = scheme.outlineVariant.withValues(
      alpha: dark ? 0.72 : 0.92,
    );

    Widget buildNumberField({
      required Key key,
      required TextEditingController controller,
      required FocusNode focusNode,
      required String unitLabel,
      required TextInputAction action,
      required ValueChanged<String> onChanged,
      required VoidCallback onSubmitted,
    }) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            width: 86,
            child: TextField(
              key: key,
              controller: controller,
              focusNode: focusNode,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              textInputAction: action,
              inputFormatters: _timeInputFormatters,
              style: text.headlineMedium?.copyWith(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
                color: scheme.onSurface,
                fontFeatures: AppTextStyles.tabularFigures,
              ),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 12,
                ),
                filled: true,
                fillColor: fieldFill,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: fieldBorder),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: fieldBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: scheme.primary, width: 1.6),
                ),
              ),
              onChanged: onChanged,
              onSubmitted: (_) => onSubmitted(),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            unitLabel,
            style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        AppFloatingPanelHeader(
          icon: Icons.schedule_rounded,
          title: widget.title,
          onClose: () => Navigator.of(context).pop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // 1. 同屏手写输入卡片（小时 : 分钟）
              AppSurfaceCard(
                color: scheme.surfaceContainerLowest,
                borderRadius: AppConstants.cardRadius,
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                child: Column(
                  children: <Widget>[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        buildNumberField(
                          key: const Key('appTimePickerHourInput'),
                          controller: _hourCtrl,
                          focusNode: _hourFocus,
                          unitLabel: '小时（00–23）',
                          action: TextInputAction.next,
                          onChanged: _onHourTyped,
                          onSubmitted: () => _minuteFocus.requestFocus(),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                          child: Text(
                            ':',
                            style: text.headlineMedium?.copyWith(
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        buildNumberField(
                          key: const Key('appTimePickerMinuteInput'),
                          controller: _minuteCtrl,
                          focusNode: _minuteFocus,
                          unitLabel: '分钟（00–59）',
                          action: TextInputAction.done,
                          onChanged: _onMinuteTyped,
                          onSubmitted: _submit,
                        ),
                      ],
                    ),
                    if (_inputError != null) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        _inputError!,
                        style: text.bodySmall?.copyWith(
                          color: scheme.error,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // 2. 双列循环中文滚轮 + 快捷分钟卡片
              AppSurfaceCard(
                color: scheme.surfaceContainerLowest,
                borderRadius: AppConstants.cardRadius,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SizedBox(
                      height: 172,
                      child: Stack(
                        alignment: Alignment.center,
                        children: <Widget>[
                          IgnorePointer(
                            child: Container(
                              height: _wheelItemExtent,
                              margin: const EdgeInsets.symmetric(horizontal: 6),
                              decoration: BoxDecoration(
                                color: scheme.primaryContainer.withValues(
                                  alpha: dark ? 0.36 : 0.62,
                                ),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: scheme.primary.withValues(
                                    alpha: dark ? 0.38 : 0.25,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: ListWheelScrollView.useDelegate(
                                  key: const Key('appTimePickerHourWheel'),
                                  controller: _hourWheelCtrl,
                                  itemExtent: _wheelItemExtent,
                                  diameterRatio: 1.5,
                                  perspective: 0.003,
                                  physics: const FixedExtentScrollPhysics(),
                                  onSelectedItemChanged: (raw) {
                                    if (_syncingHourWheel) return;
                                    final next = ((raw % 24) + 24) % 24;
                                    if (next == _hour) return;
                                    unawaited(HapticFeedback.selectionClick());
                                    _setHour(next, fromWheel: true);
                                  },
                                  childDelegate: _LoopingWheelChildDelegate(
                                    modulo: 24,
                                    builder: (context, h) => GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () {
                                        _hourFocus.unfocus();
                                        _minuteFocus.unfocus();
                                        unawaited(
                                          HapticFeedback.selectionClick(),
                                        );
                                        _setHour(h);
                                      },
                                      child: Center(
                                        child: ValueListenableBuilder<int>(
                                          valueListenable: _hourNotifier,
                                          builder: (_, selectedHour, _) {
                                            final active = h == selectedHour;
                                            return Text(
                                              '${_two(h)} 时',
                                              style: text.titleMedium?.copyWith(
                                                fontSize: active ? 19 : 15.5,
                                                fontWeight: active
                                                    ? FontWeight.w700
                                                    : FontWeight.w400,
                                                color: active
                                                    ? scheme.primary
                                                    : scheme.onSurfaceVariant,
                                                fontFeatures: AppTextStyles
                                                    .tabularFigures,
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Text(
                                ':',
                                style: text.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: scheme.primary,
                                ),
                              ),
                              Expanded(
                                child: ListWheelScrollView.useDelegate(
                                  key: const Key('appTimePickerMinuteWheel'),
                                  controller: _minuteWheelCtrl,
                                  itemExtent: _wheelItemExtent,
                                  diameterRatio: 1.5,
                                  perspective: 0.003,
                                  physics: const FixedExtentScrollPhysics(),
                                  onSelectedItemChanged: (raw) {
                                    if (_syncingMinuteWheel) return;
                                    final next = ((raw % 60) + 60) % 60;
                                    if (next == _minute) return;
                                    unawaited(HapticFeedback.selectionClick());
                                    _setMinute(next, fromWheel: true);
                                  },
                                  childDelegate: _LoopingWheelChildDelegate(
                                    modulo: 60,
                                    builder: (context, m) => GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () {
                                        _hourFocus.unfocus();
                                        _minuteFocus.unfocus();
                                        unawaited(
                                          HapticFeedback.selectionClick(),
                                        );
                                        _setMinute(m);
                                      },
                                      child: Center(
                                        child: ValueListenableBuilder<int>(
                                          valueListenable: _minuteNotifier,
                                          builder: (_, selectedMinute, _) {
                                            final active = m == selectedMinute;
                                            return Text(
                                              '${_two(m)} 分',
                                              style: text.titleMedium?.copyWith(
                                                fontSize: active ? 19 : 15.5,
                                                fontWeight: active
                                                    ? FontWeight.w700
                                                    : FontWeight.w400,
                                                color: active
                                                    ? scheme.primary
                                                    : scheme.onSurfaceVariant,
                                                fontFeatures: AppTextStyles
                                                    .tabularFigures,
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    ValueListenableBuilder<int>(
                      valueListenable: _minuteNotifier,
                      builder: (_, selectedMinute, _) => Row(
                        children: <Widget>[
                          for (
                            int i = 0;
                            i < _quickMinutes.length;
                            i++
                          ) ...<Widget>[
                            if (i > 0) const SizedBox(width: 5),
                            Expanded(
                              child: _PickerQuickChip(
                                key: ValueKey<String>(
                                  'appTimeQuickMin-${_quickMinutes[i]}',
                                ),
                                label: ':${_two(_quickMinutes[i])}',
                                selected: selectedMinute == _quickMinutes[i],
                                dark: dark,
                                onTap: () {
                                  _hourFocus.unfocus();
                                  _minuteFocus.unfocus();
                                  unawaited(HapticFeedback.selectionClick());
                                  _setMinute(_quickMinutes[i]);
                                },
                              ),
                            ),
                          ],
                          const SizedBox(width: 5),
                          Expanded(
                            flex: 1,
                            child: _PickerQuickChip(
                              key: const Key('appTimeQuickNow'),
                              label: '现在',
                              accent: true,
                              dark: dark,
                              onTap: _setToNow,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 3. 底部确认栏
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('appTimePickerCancelBtn'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: Size(minTarget, minTarget),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      key: const Key('appTimePickerConfirmBtn'),
                      style: FilledButton.styleFrom(
                        minimumSize: Size(minTarget, minTarget),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _submit,
                      child: ListenableBuilder(
                        listenable: _timeListenable,
                        builder: (_, _) => Text(
                          '确定 · ${_two(_hour)}:${_two(_minute)}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontFeatures: AppTextStyles.tabularFigures,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      ],
    );
  }

  static String _two(int v) => v.toString().padLeft(2, '0');
}

class _LoopingWheelChildDelegate extends ListWheelChildDelegate {
  _LoopingWheelChildDelegate({
    required this.modulo,
    required this.builder,
  });

  final int modulo;
  final Widget Function(BuildContext context, int value) builder;

  @override
  int? get estimatedChildCount => null;

  @override
  Widget? build(BuildContext context, int index) {
    if (modulo <= 0) return null;
    final value = ((index % modulo) + modulo) % modulo;
    return IndexedSemantics(index: value, child: builder(context, value));
  }

  @override
  bool shouldRebuild(covariant _LoopingWheelChildDelegate oldDelegate) =>
      oldDelegate.modulo != modulo || oldDelegate.builder != builder;
}

class _PickerQuickChip extends StatelessWidget {
  const _PickerQuickChip({
    super.key,
    required this.label,
    required this.dark,
    required this.onTap,
    this.selected = false,
    this.accent = false,
    this.height = 36,
  });

  final String label;
  final bool dark;
  final VoidCallback onTap;
  final bool selected;
  final bool accent;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final Color bgColor;
    final Color borderColor;
    final Color fgColor;
    final double borderWidth;

    if (selected) {
      bgColor = scheme.primaryContainer.withValues(alpha: dark ? 0.60 : 0.85);
      borderColor = scheme.primary.withValues(alpha: dark ? 0.72 : 0.55);
      fgColor = scheme.primary;
      borderWidth = 1.2;
    } else if (accent) {
      bgColor = scheme.primaryContainer.withValues(alpha: dark ? 0.36 : 0.50);
      borderColor = scheme.primary.withValues(alpha: dark ? 0.45 : 0.32);
      fgColor = scheme.primary;
      borderWidth = 1.0;
    } else {
      bgColor = dark
          ? scheme.surfaceContainerLow
          : scheme.surfaceContainerLowest;
      borderColor = scheme.outlineVariant.withValues(alpha: dark ? 0.65 : 0.90);
      fgColor = scheme.onSurface;
      borderWidth = 1.0;
    }

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.resolve(context, AppMotion.fast),
          curve: AppMotion.emphasized,
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: borderColor, width: borderWidth),
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 13,
                  fontWeight: (selected || accent)
                      ? FontWeight.w600
                      : FontWeight.w500,
                  color: fgColor,
                  fontFeatures: AppTextStyles.tabularFigures,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
