import 'package:calendar_app/core/theme/app_theme.dart';
import 'package:calendar_app/core/widgets/ui_scale.dart';
import 'package:calendar_app/features/calendar/widgets/bottom_nav_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const labels = <String>['计时', '时间轴', '已完成', '统计', '设置'];
  Finder navCell(String label) => find.byKey(ValueKey<String>('nav-$label'));

  Future<void> pumpNav(
    WidgetTester tester, {
    double scale = 1,
    double width = 400,
    double bottomInset = 0,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var index = 1;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(width, 844),
            textScaler: TextScaler.linear(scale),
            padding: EdgeInsets.only(bottom: bottomInset),
            viewPadding: EdgeInsets.only(bottom: bottomInset),
          ),
          child: UiScale(
            child: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: const SizedBox.expand(),
                bottomNavigationBar: BottomNavBar(
                  currentIndex: index,
                  onTapItem: (value) => setState(() => index = value),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final scale in <double>[0.9, 1.6, 1.8]) {
    for (final width in <double>[240, 320, 390]) {
      testWidgets('缩放 $scale、宽 $width：五项完整、无横滑且屏幕命中至少48', (tester) async {
        await pumpNav(tester, scale: scale, width: width, bottomInset: 24);
        final nav = tester.getRect(find.byType(BottomNavBar));
        double? previousRight;
        for (var i = 0; i < labels.length; i++) {
          final cell = tester.getRect(navCell(labels[i]));
          expect(cell.width, greaterThanOrEqualTo(48 - 0.01));
          expect(cell.height, greaterThanOrEqualTo(48 - 0.01));
          expect(cell.width, closeTo(width / 5, 0.01));
          expect(cell.left, greaterThanOrEqualTo(nav.left - 0.01));
          expect(cell.right, lessThanOrEqualTo(nav.right + 0.01));
          expect(cell.bottom, closeTo(nav.bottom - 24, 0.01));
          if (previousRight != null) {
            expect(cell.left, closeTo(previousRight, 0.01));
          }
          previousRight = cell.right;
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: navCell(labels[i]),
              matching: find.text(labels[i]),
            ),
          );
          expect(paragraph.didExceedMaxLines, isFalse);
          expect(
            paragraph.size.width + 0.01,
            greaterThanOrEqualTo(
              paragraph.getMaxIntrinsicWidth(double.infinity),
            ),
          );
          await tester.tapAt(cell.topLeft + const Offset(2, 2));
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<NavigationBar>(find.byType(NavigationBar))
                .selectedIndex,
            i,
          );
        }
        expect(
          find.descendant(
            of: find.byType(BottomNavBar),
            matching: find.byType(ScrollView),
          ),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('标准80dp高度、默认字阶和指示器，点击切换语义选中态', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await pumpNav(tester);
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.height, isNull);
      expect(bar.labelTextStyle, isNull);
      expect(bar.indicatorShape, isNull);
      expect(bar.indicatorColor, isNull);
      expect(
        bar.destinations.map((item) => (item as NavigationDestination).label),
        labels,
      );
      expect(tester.getRect(navCell('时间轴')).height, closeTo(80, 0.01));
      expect(find.byType(NavigationIndicator), findsNWidgets(5));
      expect(find.byKey(const Key('navUnderline')), findsNothing);
      final context = tester.element(find.byType(NavigationBar));
      final text = tester.widget<Text>(find.text('时间轴'));
      expect(
        text.style!.fontSize,
        Theme.of(context).textTheme.labelMedium!.fontSize,
      );
      expect(
        tester
            .getSemantics(navCell('时间轴'))
            .getSemanticsData()
            .flagsCollection
            .isSelected
            .toBoolOrNull(),
        isTrue,
      );
      await tester.tap(navCell('统计'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        3,
      );
      expect(
        tester
            .getSemantics(navCell('统计'))
            .getSemanticsData()
            .flagsCollection
            .isSelected
            .toBoolOrNull(),
        isTrue,
      );
      expect(
        tester
            .getSemantics(navCell('时间轴'))
            .getSemanticsData()
            .flagsCollection
            .isSelected
            .toBoolOrNull(),
        isFalse,
      );
    } finally {
      semantics.dispose();
    }
  });
}
