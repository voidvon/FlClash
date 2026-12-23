import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/loop/loop_defaults.dart';
import 'package:fl_clash/loop/loop_nodes_view.dart';
import 'package:fl_clash/loop/loop_strategy_groups_view.dart';
import 'package:fl_clash/loop/loop_workspace.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/custom/custom_proxy_edit.dart';
import 'package:fl_clash/views/profiles/custom/groups.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/core_mocks.dart';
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

  @override
  void delAll(Iterable<int> proxyGroupIds) {
    final ids = proxyGroupIds.toSet();
    state = AsyncData(value.where((item) => !ids.contains(item.id)).toList());
  }
}

class _RecordingLoopWorkspaceAction extends LoopWorkspaceAction {
  final calls = <String>[];
  Set<int>? lastDeletedIds;
  Set<String>? lastRemovedNames;

  @override
  Future<void> cleanupDeletedGroups(
    int profileId, {
    required Set<int> deletedIds,
    required Set<String> removedNames,
  }) async {
    calls.add('cleanup:$profileId');
    lastDeletedIds = deletedIds;
    lastRemovedNames = removedNames;
  }

  @override
  Future<void> finishEditing(int profileId) async {
    calls.add('finish:$profileId');
  }
}

class _TestProxyDialers extends ProxyDialers {
  _TestProxyDialers([this.initial = const {}]);

  final Map<int, String> initial;

  @override
  Stream<Map<int, String>> build(int profileId) => Stream.value(initial);
}

class _RecordingSetupAction extends SetupAction {
  @override
  void autoApplyProfile() {}
}

void main() {
  group('LoopNodesView', () {
    testWidgets(
      'shows empty state when no subscriptions or manual nodes exist',
      (tester) async {
        final container = ProviderContainer(
          overrides: [
            testViewSize(tester, const Size(1000, 900)),
            profilesProvider.overrideWith(() => TestProfiles(const [])),
            customProxiesProvider.overrideWith(() => RecordingCustomProxies()),
          ],
        );
        addTearDown(container.dispose);
        globalState.container = container;

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(child: LoopNodesView()),
          ),
        );
        await tester.pumpAndSettle();

        final l10n = currentAppLocalizations;
        expect(find.text(l10n.nullTip(l10n.nodes)), findsOneWidget);
        expect(find.text(l10n.noSubscriptionsTip), findsOneWidget);
        expect(find.byTooltip(l10n.addNodes), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders subscriptions and manual nodes and filters by search',
      (tester) async {
        final workspace = Profile.custom(label: loopWorkspaceLabel);
        final remoteSub =
            Profile.normal(
              label: 'Airport-Alpha',
              url: 'https://alpha.example.com/sub.yaml',
            ).copyWith(
              type: ProfileType.url,
              subscriptionInfo: const SubscriptionInfo(
                upload: 1024,
                download: 2048,
                total: 1024 * 1024,
              ),
            );
        final localSub = Profile.normal(label: 'Local-Config');
        const manualNodes = [
          CustomProxy(
            id: 1,
            definition: {
              'name': 'HK-Direct',
              'type': 'ss',
              'server': 'hk.example.com',
              'port': 443,
              'cipher': 'aes-128-gcm',
              'password': 'secret',
            },
          ),
          CustomProxy(
            id: 2,
            definition: {
              'name': 'JP-Relay',
              'type': 'trojan',
              'server': 'jp.example.com',
              'port': 443,
              'password': 'pw',
            },
          ),
        ];
        final container = ProviderContainer(
          overrides: [
            testViewSize(tester, const Size(1000, 900)),
            profilesProvider.overrideWith(
              () => TestProfiles([workspace, remoteSub, localSub]),
            ),
            currentProfileIdProvider.overrideWithBuild((_, _) => workspace.id),
            customProxiesProvider.overrideWith(
              () => RecordingCustomProxies(manualNodes),
            ),
            proxyDialersProvider(
              workspace.id,
            ).overrideWith(() => _TestProxyDialers(const {2: 'HK-Direct'})),
            customProxyCoreErrorsProvider.overrideWith((_) async => const {}),
          ],
        );
        addTearDown(container.dispose);
        globalState.container = container;

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(child: LoopNodesView()),
          ),
        );
        await tester.pumpAndSettle();

        final l10n = currentAppLocalizations;
        expect(find.text(l10n.subscriptions), findsOneWidget);
        expect(find.text(l10n.manualNodes), findsOneWidget);
        expect(find.text('Airport-Alpha'), findsOneWidget);
        expect(find.text('Local-Config'), findsOneWidget);
        expect(find.text('HK-Direct'), findsOneWidget);
        expect(find.text('JP-Relay'), findsOneWidget);
        expect(find.text('trojan · HK-Direct'), findsOneWidget);
        expect(find.byTooltip(l10n.update), findsOneWidget);
        expect(find.byTooltip(l10n.dialerProxy), findsOneWidget);

        await tester.tap(find.byGlyph(AppGlyphs.search));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'JP-Relay');
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(DecorationListItem),
            matching: find.text('JP-Relay'),
          ),
          findsOneWidget,
        );
        expect(find.text('HK-Direct'), findsNothing);
        expect(find.text('Airport-Alpha'), findsNothing);

        await tester.enterText(find.byType(TextField), 'Local-Config');
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(DecorationListItem),
            matching: find.text('Local-Config'),
          ),
          findsOneWidget,
        );
        expect(find.text('JP-Relay'), findsNothing);

        await tester.enterText(find.byType(TextField), 'missing-xyz');
        await tester.pumpAndSettle();
        expect(find.text(l10n.noSearchResults), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'opens EditCustomProxyView when editing a manual node from context menu',
      (tester) async {
        final mocks = coreMocks();
        when(
          () => mocks.api.validateProxies(any()),
        ).thenAnswer((_) async => const {});
        final workspace = Profile.custom(label: loopWorkspaceLabel);
        const node = CustomProxy(
          id: 2,
          definition: {
            'name': 'VLESS-Exit',
            'type': 'vless',
            'server': 'exit.example.com',
            'port': 443,
            'uuid': '00000000-0000-0000-0000-000000000000',
          },
        );
        final container = ProviderContainer(
          overrides: [
            testViewSize(tester, const Size(1000, 900)),
            coreHandlerProvider.overrideWithValue(mocks.controller),
            profilesProvider.overrideWith(() => TestProfiles([workspace])),
            currentProfileIdProvider.overrideWithBuild((_, _) => workspace.id),
            customProxiesProvider.overrideWith(
              () => RecordingCustomProxies(const [node]),
            ),
            customGroupNamesProvider.overrideWith(
              (_) => Stream.value(const <String>{}),
            ),
            proxyDialersProvider(
              workspace.id,
            ).overrideWith(() => _TestProxyDialers()),
            customProxyCoreErrorsProvider.overrideWith((_) async => const {}),
          ],
        );
        addTearDown(container.dispose);
        globalState.container = container;

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(child: LoopNodesView()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('VLESS-Exit'), buttons: 2);
        await tester.pumpAndSettle();
        await tester.tap(find.text(currentAppLocalizations.edit));
        await tester.pumpAndSettle();

        expect(find.byType(EditCustomProxyView), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('LoopStrategyGroupsView', () {
    testWidgets('renders overview items and CustomProxyGroupsSection', (
      tester,
    ) async {
      final profile = Profile.custom(label: loopWorkspaceLabel);
      final groups = [
        const ProxyGroup(
          id: 10,
          name: loopDefaultPolicyName,
          type: GroupType.Selector,
          proxies: ['HK-1'],
        ),
        const ProxyGroup(
          id: 11,
          name: 'HK',
          type: GroupType.Selector,
          includeAllProxies: true,
        ),
      ];
      const rules = [
        Rule(id: 1, ruleAction: RuleAction.MATCH, ruleTarget: 'HK'),
      ];
      final sub = Profile.normal(
        label: 'Sub-One',
        url: 'https://sub.example.com/list.yaml',
      ).copyWith(type: ProfileType.url);
      final container = ProviderContainer(
        overrides: [
          testViewSize(tester, const Size(1200, 900)),
          profilesProvider.overrideWith(() => TestProfiles([profile, sub])),
          currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
          profileRulesProvider.overrideWith2((_) => _TestProfileRules(rules)),
          proxyGroupsProvider.overrideWith2((_) => _TestProxyGroups(groups)),
          proxyDialersProvider(
            profile.id,
          ).overrideWith(() => _TestProxyDialers(const {})),
          customProfileDataProvider(profile.id).overrideWithValue(
            CustomProfileData(
              proxyGroups: groups,
              proxies: const {'HK-1'},
              proxyProviders: const {'Sub-One'},
              ruleTargets: {'DIRECT', loopDefaultPolicyName, 'HK'},
            ),
          ),
          setupActionProvider.overrideWith(_RecordingSetupAction.new),
          customProxiesProvider.overrideWith(
            () => RecordingCustomProxies(const [
              CustomProxy(id: 1, definition: {'name': 'HK-1', 'type': 'ss'}),
            ]),
          ),
          customProxyCoreErrorsProvider.overrideWith((_) async => const {}),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(child: LoopStrategyGroupsView(profileId: profile.id)),
        ),
      );
      await tester.pumpAndSettle();

      final l10n = currentAppLocalizations;
      expect(find.text(l10n.manageStrategyGroups), findsOneWidget);
      expect(find.text(l10n.defaultStrategy), findsOneWidget);
      expect(find.text(l10n.syncAllSources), findsOneWidget);
      expect(find.text(l10n.syncAllSourcesDesc(1, 1)), findsOneWidget);
      expect(find.text(l10n.dialerProxy), findsOneWidget);
      expect(find.text(l10n.rule), findsOneWidget);
      expect(find.byType(CustomProxyGroupsSection), findsOneWidget);
      expect(find.text(loopDefaultPolicyName), findsOneWidget);
      expect(find.text('HK'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'triggers cleanupDeletedGroups on group deletion and finishEditing on dispose',
      (tester) async {
        final profile = Profile.custom(label: loopWorkspaceLabel);
        const groups = [
          ProxyGroup(
            id: 10,
            name: loopDefaultPolicyName,
            type: GroupType.Selector,
            use: ['Sub-One'],
          ),
          ProxyGroup(
            id: 11,
            name: 'HK',
            type: GroupType.Selector,
            includeAllProxies: true,
          ),
        ];
        final workspaceAction = _RecordingLoopWorkspaceAction();
        final container = ProviderContainer(
          overrides: [
            testViewSize(tester, const Size(1200, 900)),
            profilesProvider.overrideWith(() => TestProfiles([profile])),
            currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
            profileRulesProvider.overrideWith2(
              (_) => _TestProfileRules(const [
                Rule(
                  id: 1,
                  ruleAction: RuleAction.MATCH,
                  ruleTarget: loopDefaultPolicyName,
                ),
              ]),
            ),
            proxyGroupsProvider.overrideWith2((_) => _TestProxyGroups(groups)),
            proxyDialersProvider(
              profile.id,
            ).overrideWith(() => _TestProxyDialers(const {})),
            customProfileDataProvider(profile.id).overrideWithValue(
              const CustomProfileData(
                proxyGroups: groups,
                proxyProviders: {'Sub-One'},
                ruleTargets: {'DIRECT', loopDefaultPolicyName, 'HK'},
              ),
            ),
            setupActionProvider.overrideWith(_RecordingSetupAction.new),
            loopWorkspaceActionProvider.overrideWith(() => workspaceAction),
            customProxiesProvider.overrideWith(() => RecordingCustomProxies()),
            customProxyCoreErrorsProvider.overrideWith((_) async => const {}),
          ],
        );
        addTearDown(container.dispose);
        globalState.container = container;

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: TestApp(
              child: LoopStrategyGroupsView(profileId: profile.id),
            ),
          ),
        );
        await tester.pumpAndSettle();

        container.read(proxyGroupsProvider(profile.id).notifier).delAll([11]);
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        expect(workspaceAction.calls, [
          'cleanup:${profile.id}',
          'finish:${profile.id}',
        ]);
        expect(workspaceAction.lastDeletedIds, {11});
        expect(workspaceAction.lastRemovedNames, {'HK'});
        expect(tester.takeException(), isNull);
      },
    );
  });
}
