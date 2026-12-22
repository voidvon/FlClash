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

class _RecordingSetupAction extends SetupAction {
  var applyCount = 0;

  @override
  void build() {}

  @override
  void autoApplyProfile() {
    applyCount++;
  }
}

const _directAndMatchRawValues = [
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
];

void main() {
  group('LoopWorkspaceAction reconciliation (SQLite)', () {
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
      'ensureWorkspace heals dangling rules on boot without re-seeding deleted groups',
      () async {
        final sub = Profile.normal(
          label: 'Sub-One',
          url: 'https://example.com/sub.yaml',
        );
        final workspace = Profile.custom(label: loopWorkspaceLabel).copyWith(
          selectedMap: const {
            loopDefaultPolicyName: 'Sub-Node-1',
            'YouTube': 'HK',
          },
        );
        await db.profiles.put(sub.toCompanion());
        await db.profiles.put(workspace.toCompanion());
        await db.batch((b) {
          db.proxyGroupsDao.setProfileGroupsWithBatch(workspace.id, b, const [
            ProxyGroup(
              id: 201,
              name: loopDefaultPolicyName,
              type: GroupType.Selector,
              use: ['Sub-One'],
              emptyFallback: 'DIRECT',
              order: 'a0',
            ),
          ]);
          db.rulesDao.setProfileRulesWithBatch(
            workspace.id,
            b,
            buildLoopDefaultRules(),
          );
        });
        final container = makeContainer(
          initialProfiles: [sub, workspace],
          currentProfileId: workspace.id,
        );

        await container
            .read(loopWorkspaceActionProvider.notifier)
            .ensureWorkspace(activate: true, apply: false);

        final groups = await db.proxyGroupsDao.query(workspace.id).get();
        final rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        final updatedProfile = container
            .read(profilesProvider)
            .getProfile(workspace.id);
        expect(groups.map((g) => g.name).toList(), [loopDefaultPolicyName]);
        expect(groups.single.use, ['Sub-One']);
        expect(rules.map((r) => r.rawValue).toList(), _directAndMatchRawValues);
        expect(updatedProfile?.selectedMap, {
          loopDefaultPolicyName: 'Sub-Node-1',
        });
        expect(setupAction.applyCount, 0);
      },
    );

    test(
      'cleanupDeletedGroups and finishEditing clear dangling refs before applying',
      () async {
        final sub = Profile.normal(
          label: 'Sub-One',
          url: 'https://example.com/sub.yaml',
        );
        final container = makeContainer(initialProfiles: [sub]);
        final action = container.read(loopWorkspaceActionProvider.notifier);

        final workspaceId = await action.ensureWorkspace(
          activate: true,
          apply: false,
        );
        await db.customProxies.put(
          const CustomProxy(
            id: 50,
            definition: {'name': 'Manual-A', 'type': 'ss'},
          ).toCompanion(),
        );
        await db.proxyDialersDao.set(workspaceId, 50, 'HK');
        final seededProfile = container
            .read(profilesProvider)
            .getProfile(workspaceId)!;
        container
            .read(profilesProvider.notifier)
            .put(
              seededProfile.copyWith(
                selectedMap: const {
                  loopDefaultPolicyName: 'Sub-Node-1',
                  'YouTube': 'HK',
                  'HK': 'Sub-Node-2',
                },
              ),
            );

        container.listen(proxyGroupsProvider(workspaceId), (_, _) {});
        final initialGroups = await container.read(
          proxyGroupsProvider(workspaceId).future,
        );
        final toDelete = [
          for (final group in initialGroups)
            if (group.name != loopDefaultPolicyName) group,
        ];
        final deletedIds = {for (final group in toDelete) group.id};
        final removedNames = {for (final group in toDelete) group.name};

        container
            .read(proxyGroupsProvider(workspaceId).notifier)
            .delAll(deletedIds);
        final cleanupFuture = action.cleanupDeletedGroups(
          workspaceId,
          deletedIds: deletedIds,
          removedNames: removedNames,
        );
        final finishFuture = action.finishEditing(workspaceId);
        await cleanupFuture;
        expect(setupAction.applyCount, 0);
        await finishFuture;

        final groups = await db.proxyGroupsDao.query(workspaceId).get();
        final rules = await db.rulesDao.queryProfileRules(workspaceId).get();
        final dialers = await db.proxyDialersDao.query(workspaceId).get();
        final updatedProfile = container
            .read(profilesProvider)
            .getProfile(workspaceId);
        expect(groups.map((g) => g.name).toList(), [loopDefaultPolicyName]);
        expect(rules.map((r) => r.rawValue).toList(), _directAndMatchRawValues);
        expect(dialers, isEmpty);
        expect(updatedProfile?.selectedMap, {
          loopDefaultPolicyName: 'Sub-Node-1',
        });
        expect(setupAction.applyCount, 1);
      },
    );

    test(
      'deleting HK while keeping YouTube removes HK member and keeps YouTube rules',
      () async {
        final sub = Profile.normal(
          label: 'Sub-One',
          url: 'https://example.com/sub.yaml',
        );
        final container = makeContainer(initialProfiles: [sub]);
        final action = container.read(loopWorkspaceActionProvider.notifier);

        final workspaceId = await action.ensureWorkspace(
          activate: true,
          apply: false,
        );
        final groups = await db.proxyGroupsDao.query(workspaceId).get();
        final hk = groups.firstWhere((group) => group.name == 'HK');

        await action.cleanupDeletedGroups(
          workspaceId,
          deletedIds: {hk.id},
          removedNames: const {'HK'},
        );

        final nextGroups = await db.proxyGroupsDao.query(workspaceId).get();
        final youtube = nextGroups.firstWhere(
          (group) => group.name == 'YouTube',
        );
        final nextRules = await db.rulesDao
            .queryProfileRules(workspaceId)
            .get();
        expect(nextGroups.any((group) => group.name == 'HK'), isFalse);
        expect(youtube.proxies, isNot(contains('HK')));
        expect(nextRules.any((rule) => rule.ruleTarget == 'YouTube'), isTrue);
        expect(setupAction.applyCount, 0);
      },
    );

    test(
      'cleanupRemovedSources removes dangling rule and dialer for deleted manual proxy',
      () async {
        final container = makeContainer();
        final action = container.read(loopWorkspaceActionProvider.notifier);

        final workspaceId = await action.ensureWorkspace(
          activate: true,
          apply: false,
        );
        await db.customProxies.put(
          const CustomProxy(
            id: 10,
            definition: {'name': 'Manual-Exit', 'type': 'ss'},
          ).toCompanion(),
        );
        await db.customProxies.put(
          const CustomProxy(
            id: 11,
            definition: {'name': 'Manual-Relay', 'type': 'ss'},
          ).toCompanion(),
        );
        await action.syncAddedSources(
          proxies: const ['Manual-Exit', 'Manual-Relay'],
        );
        await db.rulesDao.putRule(
          const Rule(
            id: 901,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'relay.example.com',
            ruleTarget: 'Manual-Exit',
            order: '0',
          ),
          profileId: workspaceId,
        );
        await db.proxyDialersDao.set(workspaceId, 11, 'Manual-Exit');

        await action.cleanupRemovedSources(proxies: const ['Manual-Exit']);

        final groups = await db.proxyGroupsDao.query(workspaceId).get();
        final rules = await db.rulesDao.queryProfileRules(workspaceId).get();
        final dialers = await db.proxyDialersDao.query(workspaceId).get();
        expect(groups.first.proxies, ['Manual-Relay']);
        expect(rules.any((rule) => rule.ruleTarget == 'Manual-Exit'), isFalse);
        expect(dialers, isEmpty);
      },
    );

    test(
      'ensureWorkspace upgrades MATCH-only rules once and skips on second boot',
      () async {
        final workspace = Profile.custom(label: loopWorkspaceLabel);
        await db.profiles.put(workspace.toCompanion());
        await db.batch((b) {
          db.proxyGroupsDao.setProfileGroupsWithBatch(workspace.id, b, const [
            ProxyGroup(
              id: 201,
              name: loopDefaultPolicyName,
              type: GroupType.Selector,
              proxies: ['DIRECT'],
              order: 'a0',
            ),
          ]);
          db.rulesDao.setProfileRulesWithBatch(workspace.id, b, const [
            Rule(
              id: 301,
              ruleAction: RuleAction.MATCH,
              ruleTarget: loopDefaultPolicyName,
            ),
          ]);
        });
        final container = makeContainer(
          initialProfiles: [workspace],
          currentProfileId: workspace.id,
        );
        final action = container.read(loopWorkspaceActionProvider.notifier);

        await action.ensureWorkspace(activate: true, apply: true);
        final upgraded = await db.rulesDao
            .queryProfileRules(workspace.id)
            .get();
        expect(
          upgraded.map((r) => r.rawValue).toList(),
          _directAndMatchRawValues,
        );
        expect(upgraded.last.id, 301);
        expect(setupAction.applyCount, 1);

        await action.ensureWorkspace(activate: true, apply: true);
        final afterSecondBoot = await db.rulesDao
            .queryProfileRules(workspace.id)
            .get();
        expect(afterSecondBoot, upgraded);
        expect(setupAction.applyCount, 1);
      },
    );

    test(
      'ensureWorkspace prunes dangling legacy rules and upgrades without re-seeding',
      () async {
        final workspace = Profile.custom(label: loopWorkspaceLabel);
        await db.profiles.put(workspace.toCompanion());
        final legacyRules = [
          for (final (index, (target, domains))
              in loopServiceRuleDomains.indexed)
            for (final (offset, domain) in domains.indexed)
              Rule(
                id: 400 + index * 20 + offset,
                ruleAction: RuleAction.DOMAIN_SUFFIX,
                content: domain,
                ruleTarget: target,
              ),
          const Rule(
            id: 499,
            ruleAction: RuleAction.MATCH,
            ruleTarget: loopDefaultPolicyName,
          ),
        ];
        await db.batch((b) {
          db.proxyGroupsDao.setProfileGroupsWithBatch(workspace.id, b, const [
            ProxyGroup(
              id: 201,
              name: loopDefaultPolicyName,
              type: GroupType.Selector,
              proxies: ['DIRECT'],
              order: 'a0',
            ),
          ]);
          db.rulesDao.setProfileRulesWithBatch(workspace.id, b, legacyRules);
        });
        final container = makeContainer(
          initialProfiles: [workspace],
          currentProfileId: workspace.id,
        );

        await container
            .read(loopWorkspaceActionProvider.notifier)
            .ensureWorkspace(activate: true, apply: true);

        final groups = await db.proxyGroupsDao.query(workspace.id).get();
        final rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(groups.map((g) => g.name).toList(), [loopDefaultPolicyName]);
        expect(rules.map((r) => r.rawValue).toList(), _directAndMatchRawValues);
        expect(rules.last.id, 499);
        expect(setupAction.applyCount, 1);
      },
    );

    test('ensureWorkspace preserves user-customized rules untouched', () async {
      final workspace = Profile.custom(label: loopWorkspaceLabel);
      await db.profiles.put(workspace.toCompanion());
      const customRules = [
        Rule(
          id: 501,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 'example.com',
          ruleTarget: 'DIRECT',
        ),
        Rule(
          id: 502,
          ruleAction: RuleAction.MATCH,
          ruleTarget: loopDefaultPolicyName,
        ),
      ];
      await db.batch((b) {
        db.proxyGroupsDao.setProfileGroupsWithBatch(workspace.id, b, const [
          ProxyGroup(
            id: 201,
            name: loopDefaultPolicyName,
            type: GroupType.Selector,
            proxies: ['DIRECT'],
            order: 'a0',
          ),
        ]);
        db.rulesDao.setProfileRulesWithBatch(workspace.id, b, customRules);
      });
      final before = await db.rulesDao.queryProfileRules(workspace.id).get();
      final container = makeContainer(
        initialProfiles: [workspace],
        currentProfileId: workspace.id,
      );

      await container
          .read(loopWorkspaceActionProvider.notifier)
          .ensureWorkspace(activate: true, apply: true);

      final rules = await db.rulesDao.queryProfileRules(workspace.id).get();
      expect(rules, before);
      expect(setupAction.applyCount, 0);
    });
  });
}
