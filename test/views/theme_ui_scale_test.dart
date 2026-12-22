import 'dart:convert';

import 'package:fl_clash/application.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/theme_ui_scale.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  group('ui scale helpers', () {
    test('normalizes floating drift and clamps to bounds', () {
      expect(normalizeUiScale(0.8500000000000001), 0.85);
      expect(normalizeUiScale(0.92), 0.9);
      expect(normalizeUiScale(0.93), 0.95);
      expect(normalizeUiScale(0.5), minUiScale);
      expect(normalizeUiScale(2.0), maxUiScale);
      expect(normalizeUiScale(double.nan), 1.0);
      expect(stepUiScale(1.0, -1), 0.95);
      expect(stepUiScale(minUiScale, -1), minUiScale);
      expect(stepUiScale(maxUiScale, 1), maxUiScale);
    });

    test('compensates macOS traffic lights and header height for scale', () {
      expect(
        windowControlsOverSidebar(isMacOS: true, version: 15, uiScale: 0.8),
        const Size(97.5, 40),
      );
      expect(
        windowControlsOverPage(
          isMacOS: true,
          version: 15,
          isMobileView: false,
          uiScale: 0.8,
        ),
        const Size(97.5, 40),
      );
      expect(
        windowControlsOverPage(
          isMacOS: true,
          version: 15,
          isMobileView: true,
          uiScale: 0.8,
        ),
        Size.zero,
      );
      expect(
        scaledWindowHeaderHeight(height: 28, isMacOS: true, uiScale: 0.8),
        35,
      );
      expect(
        scaledWindowHeaderHeight(height: 32, isMacOS: false, uiScale: 0.8),
        32,
      );
    });

    test('ThemeProps round-trips uiScale and defaults to 1.0', () {
      expect(const ThemeProps().uiScale, 1.0);
      const props = ThemeProps(uiScale: 0.85);
      final decoded = ThemeProps.fromJson(
        jsonDecode(jsonEncode(props.toJson())) as Map<String, Object?>,
      );
      expect(decoded.uiScale, 0.85);
    });
  });

  group('UiScaleFrame', () {
    testWidgets('scales MediaQuery and keeps full hit-test coverage', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      MediaQueryData? observed;
      var taps = 0;

      Widget build(double scale) => Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(
            size: Size(800, 600),
            devicePixelRatio: 2,
            padding: EdgeInsets.only(top: 20),
            viewPadding: EdgeInsets.only(top: 20),
            viewInsets: EdgeInsets.only(bottom: 40),
            systemGestureInsets: EdgeInsets.only(left: 16),
          ),
          child: UiScaleFrame(
            scale: scale,
            child: Builder(
              builder: (context) {
                observed = MediaQuery.of(context);
                return Align(
                  alignment: Alignment.bottomRight,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => taps++,
                    child: const SizedBox(width: 40, height: 40),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.pumpWidget(build(0.8));
      expect(observed!.size, const Size(1000, 750));
      expect(observed!.devicePixelRatio, closeTo(1.6, 1e-6));
      expect(observed!.padding, const EdgeInsets.only(top: 25));
      expect(observed!.viewInsets, const EdgeInsets.only(bottom: 50));
      expect(observed!.systemGestureInsets, const EdgeInsets.only(left: 20));

      final childElement = tester.element(find.byType(GestureDetector));
      await tester.tapAt(const Offset(790, 590));
      expect(taps, 1);

      await tester.pumpWidget(build(1.2));
      expect(tester.element(find.byType(GestureDetector)), same(childElement));
      expect(observed!.size.width, closeTo(800 / 1.2, 1e-6));
      await tester.tapAt(const Offset(790, 590));
      expect(taps, 2);
    });
  });

  group('ThemeUiScaleItem', () {
    late ProviderContainer container;

    Future<void> pumpItem(WidgetTester tester) async {
      container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(child: ThemeUiScaleItem()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'updates percentage live while dragging and commits on release',
      (tester) async {
        await pumpItem(tester);
        expect(find.text('100%'), findsOneWidget);
        expect(container.read(themeSettingProvider).uiScale, 1.0);

        final slider = find.byType(Slider);
        final gesture = await tester.startGesture(tester.getCenter(slider));
        await gesture.moveBy(const Offset(-120, 0));
        await tester.pump();

        expect(container.read(themeSettingProvider).uiScale, 1.0);
        expect(find.text('100%'), findsNothing);

        await gesture.up();
        await tester.pumpAndSettle();

        final committed = container.read(themeSettingProvider).uiScale;
        expect(committed, lessThan(1.0));
        expect(committed, greaterThanOrEqualTo(minUiScale));
        expect(find.text(committed.percentText), findsOneWidget);
      },
    );

    testWidgets('resets non-default scale back to 100%', (tester) async {
      await pumpItem(tester);
      container
          .read(themeSettingProvider.notifier)
          .update((state) => state.copyWith(uiScale: 0.85));
      await tester.pumpAndSettle();

      expect(find.text('85%'), findsOneWidget);
      await tester.tap(find.byTooltip('Reset'));
      await tester.pumpAndSettle();

      expect(container.read(themeSettingProvider).uiScale, 1.0);
      expect(find.text('100%'), findsOneWidget);
    });
  });
}
