import 'dart:ui' as ui;

import 'package:calendar_app/core/theme/app_theme.dart';
import 'package:calendar_app/core/widgets/ui_scale.dart';
import 'package:calendar_app/features/calendar/widgets/bottom_nav_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget wrapNav({
    required double width,
    required double scale,
    int currentIndex = BottomNavBar.timelineIndex,
    bool moreActive = false,
    ValueChanged<int>? onTap,
    VoidCallback? onSwipeLeft,
    VoidCallback? onSwipeRight,
  }) {
    return MaterialApp(
      theme: AppTheme.light(),
      home: MediaQuery(
        data: MediaQueryData(
          size: Size(width, 800),
          textScaler: TextScaler.linear(scale),
        ),
        child: UiScale(
          child: Scaffold(
            bottomNavigationBar: BottomNavBar(
              currentIndex: currentIndex,
              moreActive: moreActive,
              onTapItem: onTap ?? (_) {},
              onSwipeLeft: onSwipeLeft,
              onSwipeRight: onSwipeRight,
            ),
            body: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }

  testWidgets('时间轴靠左、更多居正中、文件栏靠右，3等分对称布局，无多余项', (tester) async {
    await tester.pumpWidget(wrapNav(width: 390, scale: 1.0));
    await tester.pumpAndSettle();

    final navRect = tester.getRect(find.byType(BottomNavBar));
    final timelineRect = tester.getRect(
      find.byKey(const ValueKey<String>('nav-时间轴')),
    );
    final moreRect = tester.getRect(
      find.byKey(const ValueKey<String>('nav-更多')),
    );
    final filesRect = tester.getRect(
      find.byKey(const ValueKey<String>('nav-文件栏')),
    );

    expect(timelineRect.left, closeTo(navRect.left, 0.5));
    expect(timelineRect.width, closeTo(navRect.width / 3, 0.5));
    expect(moreRect.center.dx, closeTo(navRect.center.dx, 0.5));
    expect(moreRect.width, closeTo(navRect.width / 3, 0.5));
    expect(filesRect.right, closeTo(navRect.right, 0.5));
    expect(filesRect.width, closeTo(navRect.width / 3, 0.5));

    for (final removed in <String>['计时', '已完成', '统计', '设置', '待办']) {
      expect(find.text(removed), findsNothing);
    }
  });

  testWidgets('点击 nav-时间轴 / nav-更多 / nav-文件栏 分别回调 0/1/2，选中态同步更新', (
    tester,
  ) async {
    final tapped = <int>[];
    await tester.pumpWidget(
      wrapNav(
        width: 390,
        scale: 1.0,
        currentIndex: BottomNavBar.timelineIndex,
        moreActive: false,
        onTap: tapped.add,
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .getSemantics(find.byKey(const ValueKey<String>('nav-时间轴')))
          .flagsCollection
          .isSelected,
      ui.Tristate.isTrue,
    );
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey<String>('nav-更多')))
          .flagsCollection
          .isSelected,
      ui.Tristate.isFalse,
    );
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey<String>('nav-文件栏')))
          .flagsCollection
          .isSelected,
      ui.Tristate.isFalse,
    );

    await tester.tap(find.byKey(const ValueKey<String>('nav-时间轴')));
    await tester.tap(find.byKey(const ValueKey<String>('nav-更多')));
    await tester.tap(find.byKey(const ValueKey<String>('nav-文件栏')));
    expect(tapped, <int>[
      BottomNavBar.timelineIndex,
      BottomNavBar.moreIndex,
      BottomNavBar.filesIndex,
    ]);

    await tester.pumpWidget(
      wrapNav(
        width: 390,
        scale: 1.0,
        currentIndex: BottomNavBar.filesIndex,
        moreActive: false,
        onTap: tapped.add,
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .getSemantics(find.byKey(const ValueKey<String>('nav-时间轴')))
          .flagsCollection
          .isSelected,
      ui.Tristate.isFalse,
    );
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey<String>('nav-文件栏')))
          .flagsCollection
          .isSelected,
      ui.Tristate.isTrue,
    );

    await tester.pumpWidget(
      wrapNav(
        width: 390,
        scale: 1.0,
        currentIndex: BottomNavBar.timelineIndex,
        moreActive: true,
        onTap: tapped.add,
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .getSemantics(find.byKey(const ValueKey<String>('nav-时间轴')))
          .flagsCollection
          .isSelected,
      ui.Tristate.isFalse,
    );
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey<String>('nav-更多')))
          .flagsCollection
          .isSelected,
      ui.Tristate.isTrue,
    );
  });

  testWidgets('底部导航标签字号统一为 labelMedium (12sp) 且高度 ≥ 48dp', (tester) async {
    await tester.pumpWidget(wrapNav(width: 390, scale: 1.0));
    await tester.pumpAndSettle();

    final timelineText = tester.widget<Text>(find.text('时间轴'));
    final moreText = tester.widget<Text>(find.text('更多'));
    final filesText = tester.widget<Text>(find.text('文件栏'));
    expect(timelineText.style?.fontSize, 12.0);
    expect(moreText.style?.fontSize, 12.0);
    expect(filesText.style?.fontSize, 12.0);
    expect(
      tester.getRect(find.byKey(const ValueKey<String>('nav-时间轴'))).height,
      greaterThanOrEqualTo(48.0),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey<String>('nav-更多'))).height,
      greaterThanOrEqualTo(48.0),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey<String>('nav-文件栏'))).height,
      greaterThanOrEqualTo(48.0),
    );
  });

  for (final width in <double>[240.0, 320.0, 390.0]) {
    for (final scale in <double>[0.9, 1.6, 1.8]) {
      testWidgets('width=$width scale=$scale 下无溢出、无截断且命中高度 ≥ 48dp', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(wrapNav(width: width, scale: scale));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(ScrollView), findsNothing);

        for (final label in <String>['时间轴', '更多', '文件栏']) {
          final cellFinder = find.byKey(ValueKey<String>('nav-$label'));
          expect(
            tester.getRect(cellFinder).height,
            greaterThanOrEqualTo(48.0 - 0.5),
          );

          final renderParagraph = tester.renderObject<RenderParagraph>(
            find.text(label),
          );
          final text = tester.widget<Text>(find.text(label));
          final painter = TextPainter(
            text: TextSpan(text: label, style: text.style),
            maxLines: 1,
            textDirection: ui.TextDirection.ltr,
          )..layout(maxWidth: renderParagraph.constraints.maxWidth);
          expect(painter.didExceedMaxLines, isFalse);
          expect(
            renderParagraph.size.width + 0.01,
            greaterThanOrEqualTo(painter.maxIntrinsicWidth),
          );
        }
      });
    }
  }

  testWidgets('快速左滑/右滑与慢速短距横向拖动均可靠触发滑切，极小晃动不误触', (tester) async {
    var leftCount = 0;
    var rightCount = 0;
    await tester.pumpWidget(
      wrapNav(
        width: 390,
        scale: 1.0,
        onSwipeLeft: () => leftCount++,
        onSwipeRight: () => rightCount++,
      ),
    );
    await tester.pumpAndSettle();

    // 快速左滑与右滑
    await tester.fling(find.byType(BottomNavBar), const Offset(-100, 0), 500);
    await tester.pumpAndSettle();
    expect(leftCount, 1);
    expect(rightCount, 0);

    await tester.fling(find.byType(BottomNavBar), const Offset(100, 0), 500);
    await tester.pumpAndSettle();
    expect(leftCount, 1);
    expect(rightCount, 1);

    // 慢速短距离拖动（36dp，耗时 600ms，结束速度低）
    await tester.timedDrag(
      find.byType(BottomNavBar),
      const Offset(-36, 0),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(leftCount, 2);

    await tester.timedDrag(
      find.byType(BottomNavBar),
      const Offset(36, 0),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(rightCount, 2);

    // 极小晃动（10dp）不误触滑切
    await tester.timedDrag(
      find.byType(BottomNavBar),
      const Offset(-10, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(leftCount, 2);
    expect(rightCount, 2);
  });

  testWidgets('UiScale 1.6x 缩放下慢速横向拖动仍能可靠触发左滑/右滑', (tester) async {
    var leftCount = 0;
    var rightCount = 0;
    await tester.pumpWidget(
      wrapNav(
        width: 390,
        scale: 1.6,
        onSwipeLeft: () => leftCount++,
        onSwipeRight: () => rightCount++,
      ),
    );
    await tester.pumpAndSettle();

    await tester.timedDrag(
      find.byType(BottomNavBar),
      const Offset(-48, 0),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();
    expect(leftCount, 1);

    await tester.timedDrag(
      find.byType(BottomNavBar),
      const Offset(48, 0),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();
    expect(rightCount, 1);
  });
}
