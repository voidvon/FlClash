import 'package:drift/native.dart';
import 'package:fl_clash/common/loop_mode.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/loop/loop_defaults.dart';
import 'package:fl_clash/loop/loop_rules_action.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/usage_period.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/usage.dart';
import 'package:fl_clash/views/usage/usage_app_policy.dart';
import 'package:fl_clash/views/usage/usage_detail.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../helpers/database.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _RecordingSetupAction extends SetupAction {
  var autoApplyCount = 0;
  var debounceApplyCount = 0;

  @override
  void build() {}

  @override
  void autoApplyProfile() {
    autoApplyCount++;
  }

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    debounceApplyCount++;
  }
}

class _ThrowingLoopRulesAction extends LoopRulesAction {
  var attempts = 0;

  @override
  Future<void> bindAppPolicy(
    int profileId, {
    required String appName,
    required String target,
  }) async {
    attempts++;
    throw StateError('disk full');
  }
}

TrackerInfo _tracker(int id, String process, List<String> chains) =>
    TrackerInfo(
      id: id,
      start: DateTime.utc(2026, 1, 1, 0, 0, id),
      metadata: Metadata(network: 'tcp', host: 'example.com', process: process),
      chains: chains,
      rule: 'MATCH',
      rulePayload: '',
    );

UsageSample _sample(DateTime slot, String app, {bool direct = false}) =>
    UsageSample(
      slot: slot.toUtc(),
      app: app,
      domain: '$app.example',
      host: 'a.$app.example',
      node: direct ? 'DIRECT' : 'HK-01',
      direct: direct,
      up: 1024,
      down: 1024,
    );

Future<void> _until(WidgetTester tester, bool Function() holds) async {
  for (var turn = 0; !holds(); turn++) {
    if (turn == 100) {
      fail('the expected state never came');
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

bool _shows(Finder finder) => finder.evaluate().isNotEmpty;

Future<void> _closeDetail(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(usageDatabase.close);
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  group('app policy helpers', () {
    Rule processRule(int id, String content, String target) => Rule(
      id: id,
      ruleAction: RuleAction.PROCESS_NAME,
      content: content,
      ruleTarget: target,
    );

    test('bound, bind, and unbind helpers handle case and duplicates', () {
      const domain = Rule(
        id: 1,
        ruleAction: RuleAction.DOMAIN_SUFFIX,
        content: 'cn',
        ruleTarget: 'DIRECT',
      );
      const match = Rule(
        id: 2,
        ruleAction: RuleAction.MATCH,
        ruleTarget: 'Available',
      );
      final base = [domain, match];

      expect(canBindAppPolicy('browser'), isTrue);
      expect(canBindAppPolicy(''), isFalse);
      expect(canBindAppPolicy('  '), isFalse);
      expect(canBindAppPolicy('a,b'), isFalse);
      expect(boundAppPolicyTargetOf(base, 'browser'), isNull);

      final bound = bindAppPolicyRule(base, appName: 'browser', target: 'HK');
      expect(bound.map((r) => r.rawValue).toList(), [
        'PROCESS-NAME,browser,HK',
        'DOMAIN-SUFFIX,cn,DIRECT',
        'MATCH,Available',
      ]);
      expect(boundAppPolicyTargetOf(bound, 'BROWSER'), 'HK');
      expect(
        identical(
          bindAppPolicyRule(bound, appName: 'BROWSER', target: 'HK'),
          bound,
        ),
        isTrue,
      );

      final withDuplicates = [
        domain,
        processRule(10, 'Browser', 'HK'),
        processRule(11, 'browser', 'JP'),
        match,
      ];
      final updated = bindAppPolicyRule(
        withDuplicates,
        appName: 'browser',
        target: 'SG',
      );
      expect(updated.map((r) => r.rawValue).toList(), [
        'DOMAIN-SUFFIX,cn,DIRECT',
        'PROCESS-NAME,Browser,SG',
        'MATCH,Available',
      ]);
      expect(updated[1].id, 10);

      expect(unbindAppPolicyRules(withDuplicates, 'BROWSER'), [domain, match]);
      expect(identical(unbindAppPolicyRules(base, 'browser'), base), isTrue);
    });

    test(
      'observedAppPolicyGroups returns unique outermost chains newest first',
      () {
        final log = ConnectionLog(20).open([
          _tracker(1, 'Chrome', ['HK-01', 'HK', 'Available']),
          _tracker(2, 'Safari', ['DIRECT']),
          _tracker(3, 'chrome', ['DIRECT']),
          _tracker(4, 'CHROME', ['JP-01', 'Available']),
        ]);

        expect(observedAppPolicyGroups(log, 'chrome'), ['Available', 'DIRECT']);
        expect(observedAppPolicyGroups(log, 'safari'), ['DIRECT']);
        expect(observedAppPolicyGroups(log, 'curl'), isEmpty);
      },
    );
  });

  group('UsageDetailSheet app policy', () {
    late Database db;
    late _RecordingSetupAction setupAction;
    late UsageRange todayRange;
    late DateTime noon;

    setUp(() {
      db = useTestDatabase();
      usageDatabase = UsageDatabase(NativeDatabase.memory());
      setupAction = _RecordingSetupAction();
      final now = DateTime.now();
      noon = DateTime(now.year, now.month, now.day, 12);
      todayRange = UsageRange(
        UsagePeriod.day,
        0,
        DateTime(now.year, now.month, now.day),
      );
    });

    Future<void> seedCustomProfile(
      Profile workspace, {
      List<Rule>? rules,
    }) async {
      await db.profiles.put(workspace.toCompanion());
      await db.batch((b) {
        db.proxyGroupsDao.setProfileGroupsWithBatch(workspace.id, b, const [
          ProxyGroup(
            id: 201,
            name: loopDefaultPolicyName,
            type: GroupType.Selector,
            proxies: ['DIRECT'],
          ),
          ProxyGroup(id: 202, name: 'HK', type: GroupType.Selector),
          ProxyGroup(id: 203, name: 'JP', type: GroupType.URLTest),
        ]);
        db.rulesDao.setProfileRulesWithBatch(
          workspace.id,
          b,
          rules ??
              const [
                Rule(
                  id: 301,
                  ruleAction: RuleAction.GEOSITE,
                  content: 'cn',
                  ruleTarget: 'DIRECT',
                ),
                Rule(
                  id: 302,
                  ruleAction: RuleAction.MATCH,
                  ruleTarget: loopDefaultPolicyName,
                ),
              ],
        );
      });
    }

    Widget buildSheet({
      required UsageDimension dimension,
      required String name,
      required List<Override> overrides,
    }) {
      return TestApp(
        overrides: [
          packageIconSourceProvider.overrideWithValue(null),
          appLabelProvider(name).overrideWithValue(const AsyncData(null)),
          setupActionProvider.overrideWith(() => setupAction),
          ...overrides,
        ],
        child: Builder(
          builder: (context) => TonalButton(
            label: 'Open detail',
            onPressed: () => showUsageDetail(
              context,
              dimension: dimension,
              name: name,
              scope: 'Today',
              range: todayRange,
              from: todayRange.from,
              to: todayRange.to,
            ),
          ),
        ),
      );
    }

    Future<void> openDetail(WidgetTester tester) async {
      await tester.tap(find.text('Open detail'));
      await _until(tester, () => _shows(find.byType(UsageDetailSheet)));
      await tester.pumpAndSettle();
    }

    Future<void> openPolicySheet(WidgetTester tester, String waitFor) async {
      await tester.tap(find.text('Proxy group'));
      await _until(
        tester,
        () =>
            _shows(find.byType(SelectionSheet<String>)) &&
            _shows(find.text(waitFor)),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'displays observed policy, updates rules on change, and resets to follow rules',
      (tester) async {
        tester.view.physicalSize = const Size(420, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final previousLoopMode = loopFocusedMode;
        loopFocusedMode = true;
        addTearDown(() => loopFocusedMode = previousLoopMode);

        final workspace = Profile.custom(label: loopWorkspaceLabel);
        await tester.runAsync(() async {
          await seedCustomProfile(workspace);
          await usageDatabase.ingest(1, [_sample(noon, 'browser')]);
        });
        final log = ConnectionLog(10).open([
          _tracker(1, 'browser', ['JP-01', 'JP']),
        ]);

        await tester.pumpWidget(
          buildSheet(
            dimension: UsageDimension.app,
            name: 'browser',
            overrides: [
              profilesProvider.overrideWith(() => TestProfiles([workspace])),
              currentProfileIdProvider.overrideWithBuild(
                (_, _) => workspace.id,
              ),
              requestsProvider.overrideWithBuild((_, _) => log),
            ],
          ),
        );
        await openDetail(tester);
        await _until(tester, () => _shows(find.text('Proxy group')));

        expect(find.text('JP'), findsOneWidget);
        expect(find.text('Follow rules'), findsOneWidget);

        await openPolicySheet(tester, 'HK');
        expect(find.text('Follow rules'), findsWidgets);
        expect(find.text('HK'), findsOneWidget);
        expect(find.text('DIRECT'), findsOneWidget);

        await tester.tap(find.text('HK'));
        await _until(tester, () => _shows(find.text('App rule')));
        await tester.pumpAndSettle();

        expect(find.byType(SelectionSheet<String>), findsNothing);
        expect(find.text('HK'), findsOneWidget);
        expect(setupAction.autoApplyCount, 1);

        final rulesAfterBind = await tester.runAsync(
          () => db.rulesDao.queryProfileRules(workspace.id).get(),
        );
        expect(rulesAfterBind!.map((r) => r.rawValue).toList(), [
          'PROCESS-NAME,browser,HK',
          'GEOSITE,cn,DIRECT',
          'MATCH,Available',
        ]);

        await openPolicySheet(tester, 'Follow rules');
        await tester.tap(find.text('Follow rules').last);
        await _until(
          tester,
          () =>
              !_shows(find.byType(SelectionSheet<String>)) &&
              _shows(find.text('Follow rules')),
        );
        await tester.pumpAndSettle();

        expect(find.text('App rule'), findsNothing);
        expect(setupAction.autoApplyCount, 2);
        final rulesAfterUnbind = await tester.runAsync(
          () => db.rulesDao.queryProfileRules(workspace.id).get(),
        );
        expect(rulesAfterUnbind!.map((r) => r.rawValue).toList(), [
          'GEOSITE,cn,DIRECT',
          'MATCH,Available',
        ]);

        await _closeDetail(tester);
      },
    );

    testWidgets(
      'syncs added rules and disables matching global rule on subscription profiles',
      (tester) async {
        tester.view.physicalSize = const Size(420, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final profile = Profile.normal(label: 'Sub', url: 'https://a.test/sub');
        const globalRule = Rule(
          id: 900,
          ruleAction: RuleAction.PROCESS_NAME,
          content: 'browser',
          ruleTarget: 'Proxy',
        );
        await tester.runAsync(() async {
          await db.profiles.put(profile.toCompanion());
          await db.rulesDao.putRule(globalRule);
          await usageDatabase.ingest(1, [_sample(noon, 'browser')]);
        });

        await tester.pumpWidget(
          buildSheet(
            dimension: UsageDimension.app,
            name: 'browser',
            overrides: [
              profilesProvider.overrideWith(() => TestProfiles([profile])),
              currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
              groupsProvider.overrideWithBuild(
                (_, _) => const [
                  Group(type: GroupType.Selector, name: 'Proxy'),
                  Group(type: GroupType.Selector, name: 'Media'),
                ],
              ),
            ],
          ),
        );
        await openDetail(tester);
        await _until(tester, () => _shows(find.text('App rule')));
        expect(
          find.descendant(
            of: find.byType(UsageAppPolicySection),
            matching: find.text('Proxy'),
          ),
          findsOneWidget,
        );

        await openPolicySheet(tester, 'Media');
        await tester.tap(find.text('Media'));
        await _until(
          tester,
          () =>
              !_shows(find.byType(SelectionSheet<String>)) &&
              _shows(find.text('Media')),
        );
        await tester.pumpAndSettle();

        expect(setupAction.debounceApplyCount, 1);
        final added = await tester.runAsync(
          () => db.rulesDao.queryProfileRules(profile.id).get(),
        );
        expect(added!.map((r) => r.rawValue).toList(), [
          'PROCESS-NAME,browser,Media',
        ]);

        await openPolicySheet(tester, 'Follow rules');
        await tester.tap(find.text('Follow rules'));
        await _until(
          tester,
          () =>
              !_shows(find.byType(SelectionSheet<String>)) &&
              _shows(find.text('Follow rules')),
        );
        await tester.pumpAndSettle();

        expect(setupAction.debounceApplyCount, 2);
        final afterReset = await tester.runAsync(
          () => db.rulesDao.queryProfileRules(profile.id).get(),
        );
        final disabled = await tester.runAsync(
          () => db.rulesDao.queryDisabledRuleIds(profile.id).get(),
        );
        expect(afterReset, isEmpty);
        expect(disabled, [globalRule.id]);

        await _closeDetail(tester);
      },
    );

    testWidgets('hides policy row for non-app dimensions and unknown app', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(420, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final workspace = Profile.custom(label: loopWorkspaceLabel);
      await tester.runAsync(() async {
        await seedCustomProfile(workspace);
        await usageDatabase.ingest(1, [
          _sample(noon, 'browser'),
          _sample(noon, ''),
        ]);
      });

      for (final (dimension, name) in [
        (UsageDimension.domain, 'browser.example'),
        (UsageDimension.node, 'HK-01'),
        (UsageDimension.app, ''),
      ]) {
        await tester.pumpWidget(
          buildSheet(
            dimension: dimension,
            name: name,
            overrides: [
              profilesProvider.overrideWith(() => TestProfiles([workspace])),
              currentProfileIdProvider.overrideWithBuild(
                (_, _) => workspace.id,
              ),
            ],
          ),
        );
        await openDetail(tester);
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(UsageAppPolicySection), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }

      await _closeDetail(tester);
    });

    testWidgets('catches async save errors without crashing the detail sheet', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(420, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final workspace = Profile.custom(label: loopWorkspaceLabel);
      final failingAction = _ThrowingLoopRulesAction();
      await tester.runAsync(() async {
        await seedCustomProfile(workspace);
        await usageDatabase.ingest(1, [_sample(noon, 'browser')]);
      });

      await tester.pumpWidget(
        buildSheet(
          dimension: UsageDimension.app,
          name: 'browser',
          overrides: [
            profilesProvider.overrideWith(() => TestProfiles([workspace])),
            currentProfileIdProvider.overrideWithBuild((_, _) => workspace.id),
            loopRulesActionProvider.overrideWith(() => failingAction),
          ],
        ),
      );
      await openDetail(tester);
      await _until(tester, () => _shows(find.text('Default: Available')));

      await openPolicySheet(tester, 'HK');
      await tester.tap(find.text('HK'));
      await _until(tester, () => failingAction.attempts == 1);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(UsageDetailSheet), findsOneWidget);
      expect(find.text('App rule'), findsNothing);

      await _closeDetail(tester);
    });
  });
}
