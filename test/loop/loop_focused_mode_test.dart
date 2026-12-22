import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/l10n_labels.dart';
import 'package:fl_clash/common/loop_mode.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/loop/loop_nodes_view.dart';
import 'package:fl_clash/loop/loop_rules_view.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/config/mitm.dart';
import 'package:fl_clash/views/config/tailscale.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:fl_clash/views/proxies/proxies.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/mitm_fakes.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

void main() {
  setUp(() {
    final previousLoopMode = loopFocusedMode;
    loopFocusedMode = true;
    addTearDown(() => loopFocusedMode = previousLoopMode);
    loadAppLocalizations(const Locale('en'));
  });

  test('default mode is enabled in app builds and disabled under tests', () {
    expect(defaultLoopFocusedMode(isTest: false), isTrue);
    expect(defaultLoopFocusedMode(isTest: true), isFalse);
  });

  testWidgets(
    'navigation keeps upstream destinations while enabling Loop nodes and groups',
    (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        Builder(
          builder: (value) {
            context = value;
            return const SizedBox();
          },
        ),
      );

      final items = navigation.getItems(
        hasProxies: false,
        openLogs: true,
        capturing: false,
        trafficStatistics: true,
      );

      expect(
        [
          for (final item in items)
            if (item.modes.contains(NavigationItemMode.desktop)) item.label,
        ],
        [
          PageLabel.dashboard,
          PageLabel.proxies,
          PageLabel.profiles,
          PageLabel.rules,
          PageLabel.requests,
          PageLabel.logs,
          PageLabel.usage,
          PageLabel.tools,
        ],
      );

      expect(
        [
          for (final item in items)
            if (item.modes.contains(NavigationItemMode.mobile)) item.label,
        ],
        [
          PageLabel.dashboard,
          PageLabel.proxies,
          PageLabel.profiles,
          PageLabel.tools,
        ],
      );

      expect([
        for (final item in items)
          if (item.modes.contains(NavigationItemMode.moreFull)) item.label,
      ], contains(PageLabel.rules));

      final profilesItem = items.firstWhere(
        (item) => item.label == PageLabel.profiles,
      );
      expect(profilesItem.builder(context), isA<LoopNodesView>());

      final rulesItem = items.firstWhere(
        (item) => item.label == PageLabel.rules,
      );
      expect(rulesItem.builder(context), isA<LoopRulesView>());

      final capturingItems = navigation.getItems(
        hasProxies: false,
        openLogs: true,
        capturing: true,
        trafficStatistics: true,
      );
      expect(
        [
          for (final item in capturingItems)
            if (item.modes.contains(NavigationItemMode.desktop)) item.label,
        ],
        [
          PageLabel.dashboard,
          PageLabel.requests,
          PageLabel.proxies,
          PageLabel.profiles,
          PageLabel.rules,
          PageLabel.logs,
          PageLabel.usage,
          PageLabel.tools,
        ],
      );
    },
  );

  test('page labels keep upstream tools label and Loop group/node labels', () {
    final l10n = currentAppLocalizations;
    expect(PageLabel.proxies.label, l10n.proxyGroup);
    expect(PageLabel.profiles.label, l10n.nodes);
    expect(PageLabel.rules.label, l10n.rule);
    expect(PageLabel.tools.label, l10n.tools);

    loopFocusedMode = false;
    expect(PageLabel.proxies.label, l10n.proxies);
    expect(PageLabel.profiles.label, l10n.profiles);
    expect(PageLabel.tools.label, l10n.tools);
  });

  testWidgets('ToolsView keeps upstream MITM, Tailscale, and backup sections', (
    tester,
  ) async {
    const window = Size(1400, 1400);
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        noMitmCertificate,
        profilesProvider.overrideWith(TestProfiles.new),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = window;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ToolsView()),
      ),
    );
    await tester.pump();

    final l10n = currentAppLocalizations;
    expect(find.byType(MitmSection), findsOneWidget);
    expect(find.byType(TailscaleEntry), findsOneWidget);
    expect(find.text(l10n.tools), findsOneWidget);
    expect(find.text(l10n.tailscale), findsOneWidget);
    expect(find.text(l10n.backupAndRestore), findsOneWidget);
    expect(find.text(l10n.theme), findsOneWidget);
    expect(find.text(l10n.general), findsOneWidget);
    expect(find.text('DNS'), findsOneWidget);
    expect(find.text(l10n.network), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProxiesView shows strategy group title and manage button', (
    tester,
  ) async {
    const window = Size(1200, 900);
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = window;
    container.read(initProvider.notifier).value = true;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: ProxiesView()),
      ),
    );
    await tester.pump();

    final l10n = currentAppLocalizations;
    expect(find.text(l10n.proxyGroup), findsOneWidget);
    expect(find.byTooltip(l10n.manageStrategyGroups), findsOneWidget);
    expect(find.text(l10n.manageStrategyGroups), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
