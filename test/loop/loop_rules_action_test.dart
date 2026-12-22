import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/loop/loop_defaults.dart';
import 'package:fl_clash/loop/loop_rules_action.dart';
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

void main() {
  group('LoopRulesAction (SQLite)', () {
    late Database db;
    late _RecordingSetupAction setupAction;
    late Profile workspace;

    ProviderContainer makeContainer({bool includeWorkspace = true}) {
      setupAction = _RecordingSetupAction();
      final profiles = includeWorkspace ? [workspace] : const <Profile>[];
      final container = ProviderContainer(
        overrides: [
          currentProfileIdProvider.overrideWithBuild(
            (_, _) => includeWorkspace ? workspace.id : null,
          ),
          profilesProvider.overrideWith(() => TestProfiles(profiles)),
          setupActionProvider.overrideWith(() => setupAction),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    Future<void> seedWorkspace({
      List<ProxyGroup> groups = const [
        ProxyGroup(
          id: 201,
          name: loopDefaultPolicyName,
          type: GroupType.Selector,
          proxies: ['DIRECT'],
          order: 'a0',
        ),
      ],
      List<Rule> rules = const [
        Rule(
          id: 301,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 'first.test',
          ruleTarget: 'DIRECT',
        ),
        Rule(
          id: 302,
          ruleAction: RuleAction.MATCH,
          ruleTarget: loopDefaultPolicyName,
        ),
      ],
    }) async {
      await db.profiles.put(workspace.toCompanion());
      await db.batch((b) {
        if (groups.isNotEmpty) {
          db.proxyGroupsDao.setProfileGroupsWithBatch(workspace.id, b, groups);
        }
        if (rules.isNotEmpty) {
          db.rulesDao.setProfileRulesWithBatch(workspace.id, b, rules);
        }
      });
    }

    setUp(() {
      db = useTestDatabase();
      workspace = Profile.custom(label: loopWorkspaceLabel);
    });

    test(
      'saveRule inserts new rules before MATCH and updates existing in place',
      () async {
        await seedWorkspace();
        final container = makeContainer();
        final action = container.read(loopRulesActionProvider.notifier);

        await action.saveRule(
          workspace.id,
          const Rule(
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'second.test',
            ruleTarget: loopDefaultPolicyName,
          ),
        );

        final afterInsert = await db.rulesDao
            .queryProfileRules(workspace.id)
            .get();
        expect(afterInsert.map((r) => r.rawValue).toList(), [
          'DOMAIN-SUFFIX,first.test,DIRECT',
          'DOMAIN-SUFFIX,second.test,Available',
          'MATCH,Available',
        ]);
        expect(afterInsert[1].id, isNot(-1));
        expect(setupAction.applyCount, 1);

        await action.saveRule(
          workspace.id,
          afterInsert[1].copyWith(ruleTarget: 'REJECT'),
        );
        final afterEdit = await db.rulesDao
            .queryProfileRules(workspace.id)
            .get();
        expect(afterEdit.map((r) => r.rawValue).toList(), [
          'DOMAIN-SUFFIX,first.test,DIRECT',
          'DOMAIN-SUFFIX,second.test,REJECT',
          'MATCH,Available',
        ]);
        expect(afterEdit[1].id, afterInsert[1].id);
        expect(setupAction.applyCount, 2);
      },
    );

    test('insertRules assigns fresh IDs and inserts before MATCH', () async {
      await seedWorkspace();
      final container = makeContainer();
      final action = container.read(loopRulesActionProvider.notifier);

      await action.insertRules(workspace.id, const [
        Rule(
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 'preset-a.test',
          ruleTarget: 'DIRECT',
        ),
        Rule(
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 'preset-b.test',
          ruleTarget: 'REJECT',
        ),
      ]);

      final rules = await db.rulesDao.queryProfileRules(workspace.id).get();
      expect(rules.map((r) => r.rawValue).toList(), [
        'DOMAIN-SUFFIX,first.test,DIRECT',
        'DOMAIN-SUFFIX,preset-a.test,DIRECT',
        'DOMAIN-SUFFIX,preset-b.test,REJECT',
        'MATCH,Available',
      ]);
      expect(rules.map((r) => r.id).toSet(), hasLength(4));
      expect(rules.every((r) => r.id != -1), isTrue);
      expect(setupAction.applyCount, 1);
    });

    test(
      'moveRule, duplicateRule, deleteRules, and replaceRules persist cleanly',
      () async {
        await seedWorkspace(
          rules: const [
            Rule(
              id: 301,
              ruleAction: RuleAction.DOMAIN_SUFFIX,
              content: 'a.test',
              ruleTarget: 'DIRECT',
            ),
            Rule(
              id: 302,
              ruleAction: RuleAction.DOMAIN_SUFFIX,
              content: 'b.test',
              ruleTarget: 'REJECT',
            ),
            Rule(
              id: 303,
              ruleAction: RuleAction.MATCH,
              ruleTarget: loopDefaultPolicyName,
            ),
          ],
        );
        final container = makeContainer();
        final action = container.read(loopRulesActionProvider.notifier);

        await action.moveRule(workspace.id, 0, 1);
        var rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(rules.map((r) => r.id).toList(), [302, 301, 303]);

        await action.duplicateRule(workspace.id, 302);
        rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(rules, hasLength(4));
        expect(rules[1].rawValue, rules[0].rawValue);
        expect(rules[1].id, isNot(302));

        await action.deleteRules(workspace.id, rules.map((r) => r.id).toSet());
        rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(rules.map((r) => r.rawValue).toList(), ['MATCH,Available']);

        await action.replaceRules(workspace.id, const []);
        rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(rules.map((r) => r.rawValue).toList(), ['MATCH,Available']);

        await action.replaceRules(workspace.id, const [
          Rule(
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'only.test',
            ruleTarget: 'DIRECT',
          ),
        ]);
        rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(rules.map((r) => r.rawValue).toList(), [
          'DOMAIN-SUFFIX,only.test,DIRECT',
        ]);
        expect(rules.single.id, isNot(-1));
        expect(setupAction.applyCount, 5);
      },
    );

    test(
      'bindRuleProvider updates in place and unbindRuleProvider removes rule',
      () async {
        await seedWorkspace();
        final container = makeContainer();
        final action = container.read(loopRulesActionProvider.notifier);

        await action.bindRuleProvider(
          workspace.id,
          providerName: 'Ads',
          target: 'REJECT',
          noResolve: true,
        );
        var rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(rules.map((r) => r.rawValue).toList(), [
          'DOMAIN-SUFFIX,first.test,DIRECT',
          'RULE-SET,Ads,REJECT,no-resolve',
          'MATCH,Available',
        ]);
        final boundId = rules[1].id;
        expect(setupAction.applyCount, 1);

        await action.bindRuleProvider(
          workspace.id,
          providerName: 'Ads',
          target: 'REJECT',
          noResolve: true,
        );
        expect(setupAction.applyCount, 1);

        await action.bindRuleProvider(
          workspace.id,
          providerName: 'Ads',
          target: 'DIRECT',
        );
        rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(rules[1].id, boundId);
        expect(rules[1].rawValue, 'RULE-SET,Ads,DIRECT');
        expect(setupAction.applyCount, 2);

        await action.unbindRuleProvider(workspace.id, 'Ads');
        rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(rules.map((r) => r.rawValue).toList(), [
          'DOMAIN-SUFFIX,first.test,DIRECT',
          'MATCH,Available',
        ]);
        expect(setupAction.applyCount, 3);
      },
    );

    test(
      'cleanupRemovedRuleProviders prunes dangling RULE_SET rules and applies',
      () async {
        await seedWorkspace(
          rules: const [
            Rule(
              id: 301,
              ruleAction: RuleAction.RULE_SET,
              ruleProvider: 'Ads',
              ruleTarget: 'REJECT',
            ),
            Rule(
              id: 302,
              ruleAction: RuleAction.RULE_SET,
              ruleProvider: 'Streaming',
              ruleTarget: loopDefaultPolicyName,
            ),
            Rule(
              id: 303,
              ruleAction: RuleAction.MATCH,
              ruleTarget: loopDefaultPolicyName,
            ),
          ],
        );
        final container = makeContainer();
        final action = container.read(loopRulesActionProvider.notifier);

        await action.cleanupRemovedRuleProviders(['Ads']);

        final rules = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(rules.map((r) => r.rawValue).toList(), [
          'RULE-SET,Streaming,Available',
          'MATCH,Available',
        ]);
        expect(setupAction.applyCount, 1);

        await action.cleanupRemovedRuleProviders(['Ads']);
        expect(setupAction.applyCount, 1);
      },
    );

    test(
      'resetDefaultRules matches only surviving groups and preserves valid target',
      () async {
        await seedWorkspace(
          groups: const [
            ProxyGroup(
              id: 201,
              name: loopDefaultPolicyName,
              type: GroupType.Selector,
              proxies: ['DIRECT'],
              order: 'a0',
            ),
          ],
          rules: const [
            Rule(
              id: 301,
              ruleAction: RuleAction.DOMAIN_SUFFIX,
              content: 'youtube.com',
              ruleTarget: 'YouTube',
            ),
            Rule(
              id: 302,
              ruleAction: RuleAction.MATCH,
              ruleTarget: 'DeletedGroup',
            ),
          ],
        );
        final container = makeContainer();
        final action = container.read(loopRulesActionProvider.notifier);

        await action.resetDefaultRules(workspace.id);

        final rules = await db.rulesDao.queryProfileRules(workspace.id).get();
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

        await action.saveRule(
          workspace.id,
          const Rule(ruleAction: RuleAction.MATCH, ruleTarget: 'DIRECT'),
        );
        await action.resetDefaultRules(workspace.id);
        final afterDirectReset = await db.rulesDao
            .queryProfileRules(workspace.id)
            .get();
        expect(afterDirectReset.last.rawValue, 'MATCH,DIRECT');
      },
    );

    test(
      'bindAppPolicy and unbindAppPolicy sync PROCESS-NAME rules and apply',
      () async {
        await seedWorkspace();
        final container = makeContainer();
        final action = container.read(loopRulesActionProvider.notifier);

        await action.bindAppPolicy(
          workspace.id,
          appName: 'Browser',
          target: 'HK',
        );
        final bound = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(bound.map((r) => r.rawValue).toList(), [
          'PROCESS-NAME,Browser,HK',
          'DOMAIN-SUFFIX,first.test,DIRECT',
          'MATCH,Available',
        ]);
        expect(setupAction.applyCount, 1);

        await action.bindAppPolicy(
          workspace.id,
          appName: 'browser',
          target: 'HK',
        );
        expect(setupAction.applyCount, 1);

        await action.bindAppPolicy(
          workspace.id,
          appName: 'browser',
          target: 'DIRECT',
        );
        final updated = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(updated.map((r) => r.rawValue).toList(), [
          'PROCESS-NAME,Browser,DIRECT',
          'DOMAIN-SUFFIX,first.test,DIRECT',
          'MATCH,Available',
        ]);
        expect(updated.first.id, bound.first.id);
        expect(setupAction.applyCount, 2);

        await action.unbindAppPolicy(workspace.id, 'BROWSER');
        final unbound = await db.rulesDao.queryProfileRules(workspace.id).get();
        expect(unbound.map((r) => r.rawValue).toList(), [
          'DOMAIN-SUFFIX,first.test,DIRECT',
          'MATCH,Available',
        ]);
        expect(setupAction.applyCount, 3);

        await action.unbindAppPolicy(workspace.id, 'browser');
        expect(setupAction.applyCount, 3);
      },
    );
  });
}
