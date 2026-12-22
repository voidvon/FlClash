import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/loop/loop_defaults.dart';
import 'package:fl_clash/models/clash_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('buildLoopDefaultGroups', () {
    test('uses DIRECT bootstrap when no sources exist', () {
      final groups = buildLoopDefaultGroups();
      final names = groups.map((group) => group.name).toList();
      final ids = groups.map((group) => group.id).toSet();

      expect(names, [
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
      expect(ids, hasLength(groups.length));
      for (final group in groups) {
        expect(group.type, GroupType.Selector);
        expect(group.emptyFallback, 'DIRECT');
      }
      expect(groups.first.proxies, ['DIRECT']);
      expect(groups.first.use, isNull);
      for (final serviceName in const ['YouTube', 'Telegram']) {
        final group = groups.firstWhere((item) => item.name == serviceName);
        expect(group.proxies, [
          'Available',
          'HK',
          'TW',
          'SG',
          'JP',
          'KR',
          'US',
        ]);
        expect(group.includeAllProxies, isTrue);
        expect(group.includeAllProviders, isTrue);
      }
      for (final (region, regex) in loopRegionGroups) {
        final group = groups.firstWhere((item) => item.name == region);
        expect(group.filter, regex);
        expect(group.includeAllProxies, isTrue);
        expect(group.includeAllProviders, isTrue);
      }
    });

    test('deduplicates manual proxies and providers and skips DIRECT', () {
      final groups = buildLoopDefaultGroups(
        manualProxies: ['NodeA', 'NodeB', 'NodeA', ''],
        providers: ['Sub1', 'Sub1', 'Sub2'],
      );
      final pool = groups.first;

      expect(pool.proxies, ['NodeA', 'NodeB']);
      expect(pool.use, ['Sub1', 'Sub2']);
    });

    test('omits proxies when only providers exist', () {
      final pool = buildLoopDefaultGroups(providers: ['Sub1']).first;

      expect(pool.proxies, isNull);
      expect(pool.use, ['Sub1']);
    });
  });

  group('buildLoopDefaultRules', () {
    test('builds pre-resolve direct, service, post-resolve, and MATCH', () {
      final rules = buildLoopDefaultRules(defaultTarget: 'HK');

      expect(rules.map((rule) => rule.rawValue).toList(), [
        'GEOIP,LAN,DIRECT,no-resolve',
        'GEOSITE,private,DIRECT',
        'DOMAIN-SUFFIX,cn,DIRECT',
        'DOMAIN-SUFFIX,lan,DIRECT',
        'DOMAIN-SUFFIX,local,DIRECT',
        'DOMAIN-SUFFIX,localhost,DIRECT',
        'GEOSITE,cn,DIRECT',
        'DOMAIN-SUFFIX,youtube.com,YouTube',
        'DOMAIN-SUFFIX,youtu.be,YouTube',
        'DOMAIN-SUFFIX,googlevideo.com,YouTube',
        'DOMAIN-SUFFIX,ytimg.com,YouTube',
        'DOMAIN-SUFFIX,youtubei.googleapis.com,YouTube',
        'DOMAIN-SUFFIX,youtube-nocookie.com,YouTube',
        'DOMAIN-SUFFIX,telegram.org,Telegram',
        'DOMAIN-SUFFIX,t.me,Telegram',
        'DOMAIN-SUFFIX,telegram.me,Telegram',
        'DOMAIN-SUFFIX,tdesktop.com,Telegram',
        'DOMAIN-SUFFIX,telegra.ph,Telegram',
        'IP-CIDR,91.108.56.0/22,Telegram,no-resolve',
        'IP-CIDR,91.108.4.0/22,Telegram,no-resolve',
        'IP-CIDR,91.108.8.0/22,Telegram,no-resolve',
        'IP-CIDR,91.108.16.0/22,Telegram,no-resolve',
        'IP-CIDR,91.108.12.0/22,Telegram,no-resolve',
        'IP-CIDR,149.154.160.0/20,Telegram,no-resolve',
        'IP-CIDR,91.105.192.0/23,Telegram,no-resolve',
        'IP-CIDR,91.108.20.0/22,Telegram,no-resolve',
        'IP-CIDR,185.76.151.0/24,Telegram,no-resolve',
        'IP-CIDR6,2001:b28:f23d::/48,Telegram,no-resolve',
        'IP-CIDR6,2001:b28:f23f::/48,Telegram,no-resolve',
        'IP-CIDR6,2001:67c:4e8::/48,Telegram,no-resolve',
        'IP-CIDR6,2001:b28:f23c::/48,Telegram,no-resolve',
        'IP-CIDR6,2a0a:f280::/32,Telegram,no-resolve',
        'GEOIP,LAN,DIRECT',
        'GEOIP,CN,DIRECT',
        'MATCH,HK',
      ]);
      expect(rules.map((rule) => rule.id).toSet(), hasLength(rules.length));
    });
  });

  group('findLoopPoolGroup', () {
    test('prefers Available, then first selector, then null', () {
      const urlTest = ProxyGroup(id: 1, name: 'Auto', type: GroupType.URLTest);
      const firstSelector = ProxyGroup(
        id: 2,
        name: 'Custom',
        type: GroupType.Selector,
      );
      const available = ProxyGroup(
        id: 3,
        name: loopDefaultPolicyName,
        type: GroupType.Selector,
      );

      expect(findLoopPoolGroup(const []), isNull);
      expect(findLoopPoolGroup(const [urlTest]), isNull);
      expect(findLoopPoolGroup(const [urlTest, firstSelector]), firstSelector);
      expect(
        findLoopPoolGroup(const [urlTest, firstSelector, available]),
        available,
      );
    });
  });

  group('isBootstrapOnlyPoolGroup', () {
    test('returns true only for DIRECT-only pool without implicit sources', () {
      const bootstrap = ProxyGroup(
        id: 1,
        name: 'Available',
        type: GroupType.Selector,
        proxies: ['DIRECT'],
      );
      expect(isBootstrapOnlyPoolGroup(bootstrap), isTrue);
      expect(
        isBootstrapOnlyPoolGroup(bootstrap.copyWith(use: const ['Sub1'])),
        isFalse,
      );
      expect(
        isBootstrapOnlyPoolGroup(
          bootstrap.copyWith(proxies: const ['DIRECT', 'NodeA']),
        ),
        isFalse,
      );
      expect(
        isBootstrapOnlyPoolGroup(bootstrap.copyWith(proxies: const ['NodeA'])),
        isFalse,
      );
      expect(
        isBootstrapOnlyPoolGroup(bootstrap.copyWith(includeAllProxies: true)),
        isFalse,
      );
      expect(
        isBootstrapOnlyPoolGroup(bootstrap.copyWith(includeAllProviders: true)),
        isFalse,
      );
    });
  });

  group('syncPoolGroupMembers', () {
    test('drops bootstrap DIRECT when adding a real proxy', () {
      const pool = ProxyGroup(
        id: 1,
        name: 'Available',
        type: GroupType.Selector,
        proxies: ['DIRECT'],
        defaultSelected: 'DIRECT',
      );

      final synced = syncPoolGroupMembers(
        pool,
        allManualProxies: const ['NodeA'],
        allProviders: const [],
        addedProxies: const {'NodeA'},
      );

      expect(synced.proxies, ['NodeA']);
      expect(synced.use, isNull);
      expect(synced.defaultSelected, isNull);
    });

    test('drops bootstrap DIRECT when adding a provider', () {
      const pool = ProxyGroup(
        id: 1,
        name: 'Available',
        type: GroupType.Selector,
        proxies: ['DIRECT'],
      );

      final synced = syncPoolGroupMembers(
        pool,
        allManualProxies: const [],
        allProviders: const ['SubA'],
        addedProviders: const {'SubA'},
      );

      expect(synced.proxies, isNull);
      expect(synced.use, ['SubA']);
    });

    test('preserves explicit DIRECT alongside real proxies and sub-groups', () {
      const pool = ProxyGroup(
        id: 1,
        name: 'Available',
        type: GroupType.Selector,
        proxies: ['REJECT', 'DIRECT', 'NodeA'],
        use: ['SubA'],
        usePosition: {'SubA': 1, 'Removed': 2},
      );

      final synced = syncPoolGroupMembers(
        pool,
        allManualProxies: const ['NodeA', 'NodeB', 'NodeC'],
        allProviders: const ['SubA', 'SubB'],
        addedProxies: const {'NodeB'},
        addedProviders: const {'SubB'},
      );

      expect(synced.proxies, ['REJECT', 'DIRECT', 'NodeA', 'NodeB']);
      expect(synced.use, ['SubA', 'SubB']);
      expect(synced.usePosition, {'SubA': 1});
    });

    test('includes all existing sources when includeAllExisting is true', () {
      const pool = ProxyGroup(
        id: 1,
        name: 'Available',
        type: GroupType.Selector,
        proxies: ['NodeB'],
        use: ['SubA'],
      );

      final synced = syncPoolGroupMembers(
        pool,
        allManualProxies: const ['NodeA', 'NodeB'],
        allProviders: const ['SubA', 'SubB'],
        removedProxies: const {'NodeB'},
        includeAllExisting: true,
      );

      expect(synced.proxies, ['NodeA']);
      expect(synced.use, ['SubA', 'SubB']);
    });

    test('restores DIRECT fallback when last source is removed', () {
      const pool = ProxyGroup(
        id: 1,
        name: 'Available',
        type: GroupType.Selector,
        proxies: ['NodeA'],
        use: ['SubA'],
        usePosition: {'SubA': 0},
        defaultSelected: 'NodeA',
      );

      final synced = syncPoolGroupMembers(
        pool,
        allManualProxies: const [],
        allProviders: const [],
        removedProxies: const {'NodeA'},
        removedProviders: const {'SubA'},
      );

      expect(synced.proxies, ['DIRECT']);
      expect(synced.use, isNull);
      expect(synced.usePosition, isNull);
      expect(synced.defaultSelected, isNull);
    });

    test('does not insert DIRECT when includeAll flags remain enabled', () {
      const pool = ProxyGroup(
        id: 1,
        name: 'Available',
        type: GroupType.Selector,
        proxies: ['NodeA'],
        includeAllProxies: true,
      );

      final synced = syncPoolGroupMembers(
        pool,
        allManualProxies: const [],
        allProviders: const [],
        removedProxies: const {'NodeA'},
      );

      expect(synced.proxies, isNull);
      expect(synced.use, isNull);
    });
  });

  group('pruneRemovedSources', () {
    test('prunes across groups and restores DIRECT only on pool group', () {
      const pool = ProxyGroup(
        id: 1,
        name: 'Available',
        type: GroupType.Selector,
        proxies: ['NodeA'],
        use: ['SubA'],
        usePosition: {'SubA': 0},
        defaultSelected: 'NodeA',
      );
      const custom = ProxyGroup(
        id: 2,
        name: 'Custom',
        type: GroupType.Selector,
        proxies: ['NodeA'],
        use: ['SubA'],
        usePosition: {'SubA': 0},
        defaultSelected: 'NodeA',
      );
      const untouched = ProxyGroup(
        id: 3,
        name: 'Keep',
        type: GroupType.Selector,
        proxies: ['NodeB'],
      );

      final result = pruneRemovedSources(
        const [pool, custom, untouched],
        removedProxies: const {'NodeA'},
        removedProviders: const {'SubA'},
      );

      expect(result[0].proxies, ['DIRECT']);
      expect(result[0].use, isNull);
      expect(result[0].usePosition, isNull);
      expect(result[0].defaultSelected, isNull);
      expect(result[1].proxies, isNull);
      expect(result[1].use, isNull);
      expect(result[1].usePosition, isNull);
      expect(result[1].defaultSelected, isNull);
      expect(identical(result[2], untouched), isTrue);
    });

    test('returns original list when nothing is removed', () {
      const groups = [
        ProxyGroup(
          id: 1,
          name: 'Available',
          type: GroupType.Selector,
          proxies: ['NodeA'],
        ),
      ];

      expect(identical(pruneRemovedSources(groups), groups), isTrue);
    });
  });

  group('default policy rule helpers', () {
    test('reads and updates the last MATCH rule preserving id and order', () {
      const rules = [
        Rule(
          id: 1,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 'youtube.com',
          ruleTarget: 'YouTube',
        ),
        Rule(
          id: 2,
          ruleAction: RuleAction.MATCH,
          ruleTarget: 'Available',
          order: 'a0',
        ),
        Rule(
          id: 3,
          ruleAction: RuleAction.MATCH,
          ruleTarget: 'HK',
          order: 'a1',
        ),
      ];

      expect(defaultPolicyTargetOf(rules), 'HK');
      expect(defaultPolicyTargetOf(const []), isNull);

      final updated = withDefaultPolicyTarget(rules, 'SG');
      expect(updated[1], rules[1]);
      expect(updated[2].id, 3);
      expect(updated[2].order, 'a1');
      expect(updated[2].ruleTarget, 'SG');
      expect(
        identical(withDefaultPolicyTarget(updated, 'SG'), updated),
        isTrue,
      );
    });

    test('appends MATCH rule when absent', () {
      const rules = [
        Rule(
          id: 1,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 't.me',
          ruleTarget: 'Telegram',
        ),
      ];

      final updated = withDefaultPolicyTarget(rules, 'JP');
      expect(updated, hasLength(2));
      expect(updated.last.ruleAction, RuleAction.MATCH);
      expect(updated.last.ruleTarget, 'JP');
    });
  });

  group('mergeMissingLoopDefaults', () {
    test('adds only missing groups and missing MATCH rule', () {
      const existingAvailable = ProxyGroup(
        id: 10,
        name: 'Available',
        type: GroupType.Selector,
        proxies: ['KeepMe'],
      );
      const existingRule = Rule(
        id: 20,
        ruleAction: RuleAction.DOMAIN_SUFFIX,
        content: 'example.com',
        ruleTarget: 'DIRECT',
      );

      final merged = mergeMissingLoopDefaults(
        existingGroups: const [existingAvailable],
        existingRules: const [existingRule],
        manualProxies: const ['NodeA'],
        providers: const ['SubA'],
      );

      expect(merged.groups.first, existingAvailable);
      expect(merged.groups, hasLength(9));
      expect(merged.rules.first, existingRule);
      expect(merged.rules.last.ruleAction, RuleAction.MATCH);
      expect(merged.rules.last.ruleTarget, 'Available');

      final secondPass = mergeMissingLoopDefaults(
        existingGroups: merged.groups,
        existingRules: merged.rules,
      );
      expect(identical(secondPass.groups, merged.groups), isTrue);
      expect(identical(secondPass.rules, merged.rules), isTrue);
    });
  });
}
