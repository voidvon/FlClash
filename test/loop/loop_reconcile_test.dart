import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/loop/loop_defaults.dart';
import 'package:fl_clash/models/clash_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('reconcileLoopWorkspaceReferences', () {
    test(
      'drops dangling YouTube/Telegram rules and keeps Available selection',
      () {
        const available = ProxyGroup(
          id: 1,
          name: loopDefaultPolicyName,
          type: GroupType.Selector,
          use: ['Sub-One'],
          emptyFallback: 'DIRECT',
        );
        final rules = buildLoopDefaultRules();
        final selectedMap = {
          loopDefaultPolicyName: 'Sub-Node-1',
          'YouTube': 'HK',
          'HK': 'HK-1',
        };

        final reconciled = reconcileLoopWorkspaceReferences(
          groups: const [available],
          rules: rules,
          selectedMap: selectedMap,
          providers: const ['Sub-One'],
          removedNames: const {
            'YouTube',
            'Telegram',
            'HK',
            'TW',
            'SG',
            'JP',
            'KR',
            'US',
          },
        );

        expect(reconciled.groups, [available]);
        expect(identical(reconciled.groups.single, available), isTrue);
        expect(reconciled.groups.single.use, ['Sub-One']);
        expect(reconciled.rules.map((r) => r.rawValue).toList(), [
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
        expect(reconciled.selectedMap, {loopDefaultPolicyName: 'Sub-Node-1'});
      },
    );

    test(
      'removes deleted HK member and clears matching defaultSelected and selection',
      () {
        const available = ProxyGroup(
          id: 1,
          name: loopDefaultPolicyName,
          type: GroupType.Selector,
          use: ['Sub-One'],
        );
        const sg = ProxyGroup(
          id: 3,
          name: 'SG',
          type: GroupType.Selector,
          use: ['Sub-One'],
        );
        const youtube = ProxyGroup(
          id: 2,
          name: 'YouTube',
          type: GroupType.Selector,
          proxies: [loopDefaultPolicyName, 'HK', 'SG'],
          defaultSelected: 'HK',
          emptyFallback: 'HK',
          includeAllProxies: true,
          includeAllProviders: true,
        );
        const rules = [
          Rule(
            id: 10,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'youtube.com',
            ruleTarget: 'YouTube',
          ),
          Rule(id: 11, ruleAction: RuleAction.MATCH, ruleTarget: 'Available'),
        ];

        final reconciled = reconcileLoopWorkspaceReferences(
          groups: const [available, youtube, sg],
          rules: rules,
          selectedMap: const {
            loopDefaultPolicyName: 'Sub-Node-1',
            'YouTube': 'HK',
          },
          removedNames: const {'HK'},
        );

        expect(reconciled.groups[1].proxies, [loopDefaultPolicyName, 'SG']);
        expect(reconciled.groups[1].defaultSelected, isNull);
        expect(reconciled.groups[1].emptyFallback, 'DIRECT');
        expect(reconciled.rules, rules);
        expect(reconciled.selectedMap, {loopDefaultPolicyName: 'Sub-Node-1'});
      },
    );

    test('retargets MATCH to surviving selector when Available is deleted', () {
      const myGroup = ProxyGroup(
        id: 2,
        name: 'MyGroup',
        type: GroupType.Selector,
        use: ['Sub-One'],
      );
      const rules = [
        Rule(
          id: 1,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 'example.com',
          ruleTarget: 'Available',
        ),
        Rule(id: 2, ruleAction: RuleAction.MATCH, ruleTarget: 'Available'),
      ];

      final reconciled = reconcileLoopWorkspaceReferences(
        groups: const [myGroup],
        rules: rules,
        removedNames: const {'Available'},
      );

      expect(reconciled.rules.map((r) => r.rawValue), ['MATCH,MyGroup']);
    });

    test(
      'drops group rules, retargets MATCH to DIRECT, and clears dialers when all groups deleted',
      () {
        final rules = buildLoopDefaultRules();
        final reconciled = reconcileLoopWorkspaceReferences(
          groups: const [],
          rules: rules,
          dialers: const {1: 'HK', 2: 'DIRECT'},
          selectedMap: const {'Available': 'Node-1', 'HK': 'HK-1'},
          removedNames: const {'Available', 'HK'},
        );

        expect(reconciled.groups, isEmpty);
        expect(reconciled.rules.map((r) => r.rawValue).toList(), [
          'GEOIP,LAN,DIRECT,no-resolve',
          'GEOSITE,private,DIRECT',
          'DOMAIN-SUFFIX,cn,DIRECT',
          'DOMAIN-SUFFIX,lan,DIRECT',
          'DOMAIN-SUFFIX,local,DIRECT',
          'DOMAIN-SUFFIX,localhost,DIRECT',
          'GEOSITE,cn,DIRECT',
          'GEOIP,LAN,DIRECT',
          'GEOIP,CN,DIRECT',
          'MATCH,DIRECT',
        ]);
        expect(reconciled.dialers, {2: 'DIRECT'});
        expect(reconciled.selectedMap, isEmpty);
      },
    );

    test(
      'removes dangling rule and dialer when manual proxy is deleted and restores DIRECT on emptied pool',
      () {
        const pool = ProxyGroup(
          id: 1,
          name: loopDefaultPolicyName,
          type: GroupType.Selector,
          proxies: ['NodeA'],
          defaultSelected: 'NodeA',
        );
        const rules = [
          Rule(
            id: 10,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'example.com',
            ruleTarget: 'NodeA',
          ),
          Rule(id: 11, ruleAction: RuleAction.MATCH, ruleTarget: 'Available'),
        ];

        final reconciled = reconcileLoopWorkspaceReferences(
          groups: const [pool],
          rules: rules,
          dialers: const {42: 'NodeA'},
          selectedMap: const {loopDefaultPolicyName: 'NodeA'},
          manualProxies: const [],
          removedNames: const {'NodeA'},
        );

        expect(reconciled.groups.single.proxies, ['DIRECT']);
        expect(reconciled.groups.single.defaultSelected, isNull);
        expect(reconciled.rules.map((r) => r.rawValue), ['MATCH,Available']);
        expect(reconciled.dialers, isEmpty);
        expect(reconciled.selectedMap, isEmpty);
      },
    );

    test(
      'preserves DIRECT, REJECT, GLOBAL, SUB_RULE, and extraBaseTargets',
      () {
        const pool = ProxyGroup(
          id: 1,
          name: loopDefaultPolicyName,
          type: GroupType.Selector,
          proxies: ['DIRECT', 'REJECT', 'Tailscale'],
        );
        const rules = [
          Rule(
            id: 1,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'direct.test',
            ruleTarget: 'DIRECT',
          ),
          Rule(
            id: 2,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'reject.test',
            ruleTarget: 'REJECT',
          ),
          Rule(
            id: 3,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'global.test',
            ruleTarget: 'GLOBAL',
          ),
          Rule(
            id: 4,
            ruleAction: RuleAction.SUB_RULE,
            content: 'DOMAIN,sub.test',
            subRule: 'CustomSub',
          ),
          Rule(
            id: 5,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'ts.test',
            ruleTarget: 'Tailscale',
          ),
          Rule(id: 6, ruleAction: RuleAction.MATCH, ruleTarget: 'Available'),
        ];

        const groups = [pool];
        final reconciled = reconcileLoopWorkspaceReferences(
          groups: groups,
          rules: rules,
          dialers: const {1: 'Tailscale', 2: 'GLOBAL'},
          extraBaseTargets: const {'Tailscale'},
        );

        expect(identical(reconciled.groups, groups), isTrue);
        expect(reconciled.groups.single.proxies, [
          'DIRECT',
          'REJECT',
          'Tailscale',
        ]);
        expect(identical(reconciled.rules, rules), isTrue);
        expect(reconciled.dialers, {1: 'Tailscale', 2: 'GLOBAL'});
      },
    );

    test(
      'prunes RULE_SET rules matching removedRuleProviders and keeps survivors',
      () {
        const pool = ProxyGroup(
          id: 1,
          name: loopDefaultPolicyName,
          type: GroupType.Selector,
          use: ['Sub-One'],
        );
        const rules = [
          Rule(
            id: 1,
            ruleAction: RuleAction.RULE_SET,
            ruleProvider: 'Ads',
            ruleTarget: 'REJECT',
          ),
          Rule(
            id: 2,
            ruleAction: RuleAction.RULE_SET,
            ruleProvider: 'Streaming',
            ruleTarget: 'Available',
          ),
          Rule(
            id: 3,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'keep.test',
            ruleTarget: 'DIRECT',
          ),
          Rule(id: 4, ruleAction: RuleAction.MATCH, ruleTarget: 'Available'),
        ];

        final reconciled = reconcileLoopWorkspaceReferences(
          groups: const [pool],
          rules: rules,
          removedRuleProviders: const {'Ads'},
        );

        expect(reconciled.rules.map((r) => r.rawValue).toList(), [
          'RULE-SET,Streaming,Available',
          'DOMAIN-SUFFIX,keep.test,DIRECT',
          'MATCH,Available',
        ]);
      },
    );

    test(
      'prunes missing or null RULE_SET providers when pruneMissingRuleProviders is true',
      () {
        const pool = ProxyGroup(
          id: 1,
          name: loopDefaultPolicyName,
          type: GroupType.Selector,
          use: ['Sub-One'],
        );
        const rules = [
          Rule(
            id: 1,
            ruleAction: RuleAction.RULE_SET,
            ruleProvider: 'Missing',
            ruleTarget: 'Available',
          ),
          Rule(
            id: 2,
            ruleAction: RuleAction.RULE_SET,
            ruleProvider: null,
            ruleTarget: 'DIRECT',
          ),
          Rule(
            id: 3,
            ruleAction: RuleAction.RULE_SET,
            ruleProvider: 'Kept',
            ruleTarget: 'Available',
          ),
          Rule(
            id: 4,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'keep.test',
            ruleTarget: 'DIRECT',
          ),
          Rule(id: 5, ruleAction: RuleAction.MATCH, ruleTarget: 'Available'),
        ];

        final reconciled = reconcileLoopWorkspaceReferences(
          groups: const [pool],
          rules: rules,
          ruleProviders: const ['Kept'],
          pruneMissingRuleProviders: true,
        );

        expect(reconciled.rules.map((r) => r.rawValue).toList(), [
          'RULE-SET,Kept,Available',
          'DOMAIN-SUFFIX,keep.test,DIRECT',
          'MATCH,Available',
        ]);
      },
    );
  });
}
