import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/loop/loop_defaults.dart';
import 'package:fl_clash/loop/loop_rules_view.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/custom_profile_fakes.dart';
import '../helpers/glyph_finders.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _TestProfileRules extends ProfileRules {
  _TestProfileRules(this.initial);

  final List<Rule> initial;

  @override
  Stream<List<Rule>> build(int profileId) => Stream.value(initial);
}

class _TestProxyGroups extends ProxyGroups {
  _TestProxyGroups(this.initial);

  final List<ProxyGroup> initial;

  @override
  Stream<List<ProxyGroup>> build(int profileId) => Stream.value(initial);
}

class _TestClashProviders extends ClashProviders {
  _TestClashProviders(this.initial);

  final List<ClashProvider> initial;

  @override
  Stream<List<ClashProvider>> build() => Stream.value(initial);
}

class _TestProxyDialers extends ProxyDialers {
  @override
  Stream<Map<int, String>> build(int profileId) => Stream.value(const {});
}

ProviderContainer _createContainer(
  WidgetTester tester, {
  required Profile workspace,
  required List<Rule> rules,
  required List<ProxyGroup> groups,
  required List<ClashProvider> providers,
}) {
  final groupNames = {for (final group in groups) group.name};
  final providerLabels = {for (final provider in providers) provider.label};
  final container = ProviderContainer(
    overrides: [
      testViewSize(tester, const Size(1200, 900)),
      profilesProvider.overrideWith(() => TestProfiles([workspace])),
      currentProfileIdProvider.overrideWithBuild((_, _) => workspace.id),
      profileRulesProvider.overrideWith2((_) => _TestProfileRules(rules)),
      proxyGroupsProvider.overrideWith2((_) => _TestProxyGroups(groups)),
      proxyDialersProvider(workspace.id).overrideWith(_TestProxyDialers.new),
      clashProvidersProvider.overrideWith(() => _TestClashProviders(providers)),
      customProxiesProvider.overrideWith(() => RecordingCustomProxies()),
      customProfileDataProvider(workspace.id).overrideWithValue(
        CustomProfileData(
          proxyGroups: groups,
          ruleProviders: providerLabels,
          ruleTargets: {'DIRECT', 'REJECT', ...groupNames},
        ),
      ),
      customProfileIssuesProvider(
        workspace.id,
      ).overrideWithValue(const CustomProfileIssues()),
    ],
  );
  addTearDown(container.dispose);
  globalState.container = container;
  return container;
}

void main() {
  const sampleGroups = [
    ProxyGroup(
      id: 10,
      name: loopDefaultPolicyName,
      type: GroupType.Selector,
      proxies: ['HK'],
    ),
    ProxyGroup(id: 11, name: 'HK', type: GroupType.Selector),
  ];

  final sampleRules = [
    const Rule(
      id: 1,
      ruleAction: RuleAction.RULE_SET,
      ruleProvider: 'DirectList',
      ruleTarget: 'DIRECT',
    ),
    const Rule(
      id: 2,
      ruleAction: RuleAction.GEOSITE,
      content: 'cn',
      ruleTarget: 'DIRECT',
    ),
    const Rule(
      id: 3,
      ruleAction: RuleAction.GEOIP,
      content: 'LAN',
      ruleTarget: 'DIRECT',
      noResolve: true,
    ),
    const Rule(
      id: 4,
      ruleAction: RuleAction.MATCH,
      ruleTarget: loopDefaultPolicyName,
    ),
  ];

  const sampleProviders = [
    ClashProvider(
      id: 100,
      label: 'DirectList',
      url: 'https://example.com/direct.yaml',
    ),
    ClashProvider(
      id: 101,
      label: 'RejectList',
      url: 'https://example.com/reject.yaml',
    ),
  ];

  testWidgets('renders default strategy, rule sets, and routing rules', (
    tester,
  ) async {
    final workspace = Profile.custom(label: loopWorkspaceLabel);
    final container = _createContainer(
      tester,
      workspace: workspace,
      rules: sampleRules,
      groups: sampleGroups,
      providers: sampleProviders,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: LoopRulesView()),
      ),
    );
    await tester.pumpAndSettle();

    final l10n = currentAppLocalizations;
    expect(find.text(l10n.defaultStrategy), findsOneWidget);
    expect(find.text(loopDefaultPolicyName), findsNWidgets(2));
    expect(find.text(l10n.ruleProviders), findsOneWidget);
    expect(find.text('DirectList'), findsNWidgets(2));
    expect(find.text('${l10n.remote} · → DIRECT'), findsOneWidget);
    expect(find.text('RejectList'), findsOneWidget);
    expect(find.text('${l10n.remote} · ${l10n.unbound}'), findsOneWidget);
    expect(find.text('GEOSITE'), findsOneWidget);
    expect(find.text('GEOIP'), findsOneWidget);
    expect(find.text('MATCH'), findsOneWidget);
    expect(find.byTooltip(l10n.sync), findsOneWidget);
    expect(find.byTooltip(l10n.add), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search filters both rule sets and routing rules', (
    tester,
  ) async {
    final workspace = Profile.custom(label: loopWorkspaceLabel);
    final container = _createContainer(
      tester,
      workspace: workspace,
      rules: sampleRules,
      groups: sampleGroups,
      providers: sampleProviders,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: LoopRulesView()),
      ),
    );
    await tester.pumpAndSettle();

    final l10n = currentAppLocalizations;
    await tester.tap(find.byGlyph(AppGlyphs.search));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'RejectList');
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(DecorationListItem),
        matching: find.text('RejectList'),
      ),
      findsOneWidget,
    );
    expect(find.text('DirectList'), findsNothing);
    expect(find.text('GEOSITE'), findsNothing);
    expect(find.text('MATCH'), findsNothing);

    await tester.enterText(find.byType(TextField), 'GEOSITE');
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(DecorationListItem),
        matching: find.text('GEOSITE'),
      ),
      findsOneWidget,
    );
    expect(find.text('GEOIP'), findsNothing);
    expect(find.text('RejectList'), findsNothing);

    await tester.enterText(find.byType(TextField), 'missing-xyz');
    await tester.pumpAndSettle();
    expect(find.text(l10n.ruleEmpty), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'tapping a rule opens the rule editor populated with its values',
    (tester) async {
      final workspace = Profile.custom(label: loopWorkspaceLabel);
      final container = _createContainer(
        tester,
        workspace: workspace,
        rules: sampleRules,
        groups: sampleGroups,
        providers: sampleProviders,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(child: LoopRulesView()),
        ),
      );
      await tester.pumpAndSettle();

      final l10n = currentAppLocalizations;
      await tester.tap(find.text('GEOSITE'));
      await tester.pumpAndSettle();

      expect(find.text(l10n.editRule), findsOneWidget);
      expect(find.text(l10n.content), findsOneWidget);
      expect(find.text('cn'), findsWidgets);
      expect(find.text(l10n.splitStrategy), findsOneWidget);
      expect(find.text(l10n.delete), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tapping a bound rule set opens the bind sheet with unbind', (
    tester,
  ) async {
    final workspace = Profile.custom(label: loopWorkspaceLabel);
    final container = _createContainer(
      tester,
      workspace: workspace,
      rules: sampleRules,
      groups: sampleGroups,
      providers: sampleProviders,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: LoopRulesView()),
      ),
    );
    await tester.pumpAndSettle();

    final l10n = currentAppLocalizations;
    await tester.tap(find.text('${l10n.remote} · → DIRECT'));
    await tester.pumpAndSettle();

    expect(find.text(l10n.proxyGroup), findsOneWidget);
    expect(find.text(l10n.basicStrategy), findsOneWidget);
    expect(find.text(l10n.unbindRuleSet), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('handles empty rule providers and no issues cleanly', (
    tester,
  ) async {
    final workspace = Profile.custom(label: loopWorkspaceLabel);
    final container = _createContainer(
      tester,
      workspace: workspace,
      rules: const [
        Rule(
          id: 1,
          ruleAction: RuleAction.MATCH,
          ruleTarget: loopDefaultPolicyName,
        ),
      ],
      groups: sampleGroups,
      providers: const [],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: LoopRulesView()),
      ),
    );
    await tester.pumpAndSettle();

    final l10n = currentAppLocalizations;
    expect(find.text(l10n.importUrl), findsOneWidget);
    expect(find.byTooltip(l10n.sync), findsNothing);
    expect(find.byType(ErrorBanner), findsNothing);
    expect(find.text('MATCH'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
