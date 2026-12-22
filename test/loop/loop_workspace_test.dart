import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/loop/loop_defaults.dart';
import 'package:fl_clash/loop/loop_workspace.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/database.dart';
import '../helpers/test_profiles.dart';

class _TestProfileRules extends ProfileRules {
  final List<Rule> initial;

  _TestProfileRules(this.initial);

  @override
  Stream<List<Rule>> build(int profileId) => Stream.value(initial);
}

class _RecordingSetupAction extends SetupAction {
  var applyCount = 0;

  @override
  void build() {}

  @override
  void autoApplyProfile() {
    applyCount++;
  }
}

void main() {
  group('loopWorkspaceProfileProvider', () {
    test('returns current custom profile over another custom profile', () {
      final firstCustom = Profile.custom(label: 'First');
      final secondCustom = Profile.custom(label: 'Second');
      final container = ProviderContainer(
        overrides: [
          currentProfileIdProvider.overrideWithBuild((_, _) => secondCustom.id),
          profilesProvider.overrideWith(
            () => TestProfiles([firstCustom, secondCustom]),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(loopWorkspaceProfileProvider), secondCustom);
    });

    test('falls back to first custom profile when current is non-custom', () {
      final subscription = Profile.normal(
        label: 'Sub',
        url: 'https://example.com/sub.yaml',
      );
      final workspace = Profile.custom(label: loopWorkspaceLabel);
      final container = ProviderContainer(
        overrides: [
          currentProfileIdProvider.overrideWithBuild((_, _) => subscription.id),
          profilesProvider.overrideWith(
            () => TestProfiles([subscription, workspace]),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(loopWorkspaceProfileProvider), workspace);
    });

    test('returns null when no custom profile exists', () {
      final subscription = Profile.normal(
        label: 'Sub',
        url: 'https://example.com/sub.yaml',
      );
      final container = ProviderContainer(
        overrides: [
          currentProfileIdProvider.overrideWithBuild((_, _) => subscription.id),
          profilesProvider.overrideWith(() => TestProfiles([subscription])),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(loopWorkspaceProfileProvider), isNull);
    });
  });

  group('loopSubscriptionsProvider', () {
    test('filters out custom profiles and preserves order', () {
      final fileProfile = Profile.normal(label: 'File');
      final customProfile = Profile.custom(label: 'Loop');
      final urlProfile = Profile.normal(
        label: 'Remote',
        url: 'https://example.com/sub.yaml',
      );
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(
            () => TestProfiles([fileProfile, customProfile, urlProfile]),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(loopSubscriptionsProvider), [
        fileProfile,
        urlProfile,
      ]);
    });
  });

  group('loopDefaultPolicyProvider', () {
    test('returns the last MATCH rule target once rules load', () async {
      const rules = [
        Rule(
          id: 1,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 'youtube.com',
          ruleTarget: 'YouTube',
        ),
        Rule(id: 2, ruleAction: RuleAction.MATCH, ruleTarget: 'SG'),
      ];
      final container = ProviderContainer(
        overrides: [
          profileRulesProvider(42).overrideWith(() => _TestProfileRules(rules)),
        ],
      );
      addTearDown(container.dispose);
      container.listen(profileRulesProvider(42), (_, _) {});

      await container.read(profileRulesProvider(42).future);

      expect(container.read(loopDefaultPolicyProvider(42)), 'SG');
    });

    test('returns null while loading or when no MATCH rule exists', () async {
      const rules = [
        Rule(
          id: 1,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 't.me',
          ruleTarget: 'Telegram',
        ),
      ];
      final container = ProviderContainer(
        overrides: [
          profileRulesProvider(7).overrideWith(() => _TestProfileRules(rules)),
        ],
      );
      addTearDown(container.dispose);
      container.listen(profileRulesProvider(7), (_, _) {});

      expect(container.read(loopDefaultPolicyProvider(7)), isNull);
      await container.read(profileRulesProvider(7).future);
      expect(container.read(loopDefaultPolicyProvider(7)), isNull);
    });
  });

  group('LoopWorkspaceAction (SQLite)', () {
    late Database db;
    late _RecordingSetupAction setupAction;

    ProviderContainer makeContainer({
      List<Profile> initialProfiles = const [],
      int? currentProfileId,
    }) {
      setupAction = _RecordingSetupAction();
      final container = ProviderContainer(
        overrides: [
          currentProfileIdProvider.overrideWithBuild(
            (_, _) => currentProfileId,
          ),
          profilesProvider.overrideWith(() => TestProfiles(initialProfiles)),
          setupActionProvider.overrideWith(() => setupAction),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    setUp(() {
      db = useTestDatabase();
    });

    test(
      'cold-boot ensureWorkspace persists defaults with no listeners',
      () async {
        final container = makeContainer();

        final workspaceId = await container
            .read(loopWorkspaceActionProvider.notifier)
            .ensureWorkspace(activate: true, apply: false);

        final storedProfile = await db.profilesDao.get(workspaceId);
        final groups = await db.proxyGroupsDao.query(workspaceId).get();
        final rules = await db.rulesDao.queryProfileRules(workspaceId).get();

        expect(storedProfile, isNotNull);
        expect(storedProfile!.type, ProfileType.custom);
        expect(storedProfile.label, loopWorkspaceLabel);
        expect(groups.map((g) => g.name).toList(), [
          'Available',
          'YouTube',
          'Telegram',
          'HK',
          'TW',
          'SG',
          'JP',
          'KR',
          'US',
        ]);
        expect(groups.first.proxies, ['DIRECT']);
        expect(groups.first.use, isNull);
        expect(groups.every((g) => g.order != null), isTrue);
        expect(rules.last.ruleAction, RuleAction.MATCH);
        expect(rules.last.ruleTarget, 'Available');
        expect(container.read(currentProfileIdProvider), workspaceId);
        expect(setupAction.applyCount, 0);
      },
    );

    test(
      'repairs an existing empty workspace alongside a subscription',
      () async {
        final subscription = Profile.normal(
          label: 'Sub-One',
          url: 'https://example.com/sub.yaml',
        );
        final workspace = Profile.custom(label: loopWorkspaceLabel);
        await db.profiles.put(subscription.toCompanion());
        await db.profiles.put(workspace.toCompanion());
        final container = makeContainer(
          initialProfiles: [subscription, workspace],
          currentProfileId: subscription.id,
        );

        final id = await container
            .read(loopWorkspaceActionProvider.notifier)
            .ensureWorkspace(activate: true, apply: false);

        expect(id, workspace.id);
        final groups = await db.proxyGroupsDao.query(workspace.id).get();
        final rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(groups.map((g) => g.name).toList(), [
          'Available',
          'YouTube',
          'Telegram',
          'HK',
          'TW',
          'SG',
          'JP',
          'KR',
          'US',
        ]);
        expect(groups.first.proxies, isNull);
        expect(groups.first.use, ['Sub-One']);
        expect(rules.last.ruleAction, RuleAction.MATCH);
        expect(rules.last.ruleTarget, 'Available');
        expect(container.read(currentProfileIdProvider), workspace.id);
        expect(setupAction.applyCount, 0);
      },
    );

    test(
      'auto-syncs bootstrap Available pool when sources already exist',
      () async {
        final subscription = Profile.normal(
          label: 'Sub-One',
          url: 'https://example.com/sub.yaml',
        );
        final workspace = Profile.custom(label: loopWorkspaceLabel);
        await db.profiles.put(subscription.toCompanion());
        await db.profiles.put(workspace.toCompanion());
        await db.customProxies.put(
          const CustomProxy(
            id: 101,
            definition: {'name': 'Manual-HK', 'type': 'ss'},
          ).toCompanion(),
        );
        await db.batch((b) {
          db.proxyGroupsDao.setProfileGroupsWithBatch(workspace.id, b, const [
            ProxyGroup(
              id: 201,
              name: 'Available',
              type: GroupType.Selector,
              proxies: ['DIRECT'],
              order: 'a0',
            ),
          ]);
        });
        final container = makeContainer(
          initialProfiles: [subscription, workspace],
          currentProfileId: workspace.id,
        );

        await container
            .read(loopWorkspaceActionProvider.notifier)
            .ensureWorkspace(activate: true, apply: true);

        final groups = await db.proxyGroupsDao.query(workspace.id).get();
        final rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(groups.single.proxies, ['Manual-HK']);
        expect(groups.single.use, ['Sub-One']);
        expect(rules.map((r) => r.rawValue).toList(), [
          'GEOIP,LAN,DIRECT,no-resolve',
          'GEOSITE,private,DIRECT',
          'DOMAIN-SUFFIX,cn,DIRECT',
          'DOMAIN-SUFFIX,lan,DIRECT',
          'DOMAIN-SUFFIX,local,DIRECT',
          'DOMAIN-SUFFIX,localhost,DIRECT',
          'GEOSITE,cn,DIRECT',
          'GEOIP,LAN,DIRECT',
          'GEOIP,CN,DIRECT',
          'MATCH,Available',
        ]);
        expect(setupAction.applyCount, 1);
      },
    );

    test(
      'mutation actions persist before returning and emit updates',
      () async {
        final subA = Profile.normal(
          label: 'Sub-A',
          url: 'https://example.com/a.yaml',
        );
        final subB = Profile.normal(
          label: 'Sub-B',
          url: 'https://example.com/b.yaml',
        );
        final container = makeContainer(initialProfiles: [subA]);
        final action = container.read(loopWorkspaceActionProvider.notifier);

        final workspaceId = await action.ensureWorkspace(
          activate: true,
          apply: true,
        );
        expect(setupAction.applyCount, 1);

        final groupsEvents = <List<ProxyGroup>>[];
        final rulesEvents = <List<Rule>>[];
        container.listen(proxyGroupsProvider(workspaceId), (_, next) {
          if (next.hasValue) {
            groupsEvents.add(next.requireValue);
          }
        }, fireImmediately: true);
        container.listen(profileRulesProvider(workspaceId), (_, next) {
          if (next.hasValue) {
            rulesEvents.add(next.requireValue);
          }
        }, fireImmediately: true);
        await container.read(proxyGroupsProvider(workspaceId).future);
        await container.read(profileRulesProvider(workspaceId).future);

        await db.customProxies.put(
          const CustomProxy(
            id: 1,
            definition: {'name': 'Node-1', 'type': 'ss'},
          ).toCompanion(),
        );
        await action.syncAddedSources(proxies: const ['Node-1']);
        var groups = await db.proxyGroupsDao.query(workspaceId).get();
        expect(groups.first.proxies, ['Node-1']);
        expect(groups.first.use, ['Sub-A']);

        container.read(profilesProvider.notifier).put(subB);
        await action.syncAllSources(workspaceId);
        groups = await db.proxyGroupsDao.query(workspaceId).get();
        expect(groups.first.proxies, ['Node-1']);
        expect(groups.first.use, ['Sub-A', 'Sub-B']);

        await action.cleanupRemovedSources(
          proxies: const ['Node-1'],
          providers: const ['Sub-B'],
        );
        groups = await db.proxyGroupsDao.query(workspaceId).get();
        expect(groups.first.proxies, isNull);
        expect(groups.first.use, ['Sub-A']);

        await action.setDefaultPolicy(workspaceId, 'HK');
        var rules = await db.rulesDao.queryProfileRules(workspaceId).get();
        expect(rules.last.ruleAction, RuleAction.MATCH);
        expect(rules.last.ruleTarget, 'HK');

        await db.batch((b) {
          db.proxyGroupsDao.setProfileGroupsWithBatch(workspaceId, b, const [
            ProxyGroup(
              id: 99,
              name: 'Custom',
              type: GroupType.Selector,
              proxies: ['DIRECT'],
              order: 'a0',
            ),
          ]);
          db.rulesDao.setProfileRulesWithBatch(workspaceId, b, const []);
        });
        await action.seedDefaultGroups(workspaceId);
        groups = await db.proxyGroupsDao.query(workspaceId).get();
        rules = await db.rulesDao.queryProfileRules(workspaceId).get();
        expect(groups.first.name, 'Custom');
        expect(groups, hasLength(10));
        expect(rules, hasLength(35));
        expect(rules.last.ruleAction, RuleAction.MATCH);
        expect(rules.last.ruleTarget, 'Available');

        await pumpEventQueue();
        expect(groupsEvents.last, hasLength(10));
        expect(rulesEvents.last, hasLength(35));
        expect(setupAction.applyCount, 6);
      },
    );

    test('concurrent ensureWorkspace calls create only one profile', () async {
      final container = makeContainer();
      final action = container.read(loopWorkspaceActionProvider.notifier);

      final ids = await Future.wait([
        action.ensureWorkspace(activate: false, apply: false),
        action.ensureWorkspace(activate: true, apply: false),
        action.ensureWorkspace(activate: true, apply: false),
      ]);

      expect(ids.toSet(), hasLength(1));
      final profiles = await db.profilesDao.query().get();
      expect(profiles, hasLength(1));
      expect(profiles.single.id, ids.first);
      expect(container.read(currentProfileIdProvider), ids.first);
    });
  });
}
