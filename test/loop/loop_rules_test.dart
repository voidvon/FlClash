import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/loop/loop_defaults.dart';
import 'package:fl_clash/models/clash_config.dart';
import 'package:flutter_test/flutter_test.dart';

const _expectedPreResolveDirect = [
  'GEOIP,LAN,DIRECT,no-resolve',
  'GEOSITE,private,DIRECT',
  'DOMAIN-SUFFIX,cn,DIRECT',
  'DOMAIN-SUFFIX,lan,DIRECT',
  'DOMAIN-SUFFIX,local,DIRECT',
  'DOMAIN-SUFFIX,localhost,DIRECT',
  'GEOSITE,cn,DIRECT',
];

const _expectedPostResolveDirect = ['GEOIP,LAN,DIRECT', 'GEOIP,CN,DIRECT'];

const _expectedDirectRawValues = [
  ..._expectedPreResolveDirect,
  ..._expectedPostResolveDirect,
];

const _expectedYoutubeRawValues = [
  'DOMAIN-SUFFIX,youtube.com,YouTube',
  'DOMAIN-SUFFIX,youtu.be,YouTube',
  'DOMAIN-SUFFIX,googlevideo.com,YouTube',
  'DOMAIN-SUFFIX,ytimg.com,YouTube',
  'DOMAIN-SUFFIX,youtubei.googleapis.com,YouTube',
  'DOMAIN-SUFFIX,youtube-nocookie.com,YouTube',
];

const _expectedTelegramDomainRawValues = [
  'DOMAIN-SUFFIX,telegram.org,Telegram',
  'DOMAIN-SUFFIX,t.me,Telegram',
  'DOMAIN-SUFFIX,telegram.me,Telegram',
  'DOMAIN-SUFFIX,tdesktop.com,Telegram',
  'DOMAIN-SUFFIX,telegra.ph,Telegram',
];

const _expectedTelegramCidrRawValues = [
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
];

List<Rule> _legacyServiceRules({int startId = 100}) {
  var nextId = startId;
  return [
    for (final (target, domains) in loopServiceRuleDomains)
      for (final domain in domains)
        Rule(
          id: nextId++,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: domain,
          ruleTarget: target,
        ),
  ];
}

void main() {
  group('buildLoopDefaultRules', () {
    test('orders pre-resolve direct, service, post-resolve direct, MATCH', () {
      final rules = buildLoopDefaultRules(defaultTarget: 'HK');

      expect(rules, hasLength(35));
      expect(rules.map((rule) => rule.rawValue).toList(), [
        ..._expectedPreResolveDirect,
        ..._expectedYoutubeRawValues,
        ..._expectedTelegramDomainRawValues,
        ..._expectedTelegramCidrRawValues,
        ..._expectedPostResolveDirect,
        'MATCH,HK',
      ]);
      expect(rules.first.noResolve, isTrue);
      expect(rules[32].noResolve, isFalse);
      expect(rules[33].noResolve, isFalse);
      expect(rules.map((rule) => rule.id).toSet(), hasLength(35));
    });
  });

  group('needsLoopDirectRulesUpgrade', () {
    test('returns true for MATCH-only and legacy YouTube/Telegram sets', () {
      expect(
        needsLoopDirectRulesUpgrade(const [
          Rule(id: 1, ruleAction: RuleAction.MATCH, ruleTarget: 'Available'),
        ]),
        isTrue,
      );
      expect(
        needsLoopDirectRulesUpgrade(const [
          Rule(id: 1, ruleAction: RuleAction.MATCH, ruleTarget: 'HK'),
        ]),
        isTrue,
      );
      expect(
        needsLoopDirectRulesUpgrade([
          ..._legacyServiceRules(),
          const Rule(
            id: 200,
            ruleAction: RuleAction.MATCH,
            ruleTarget: 'Available',
          ),
        ]),
        isTrue,
      );
      expect(
        needsLoopDirectRulesUpgrade(const [
          Rule(
            id: 1,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'youtube.com',
            ruleTarget: 'YouTube',
          ),
          Rule(id: 2, ruleAction: RuleAction.MATCH, ruleTarget: 'Available'),
        ]),
        isTrue,
      );
    });

    test('returns false for empty, upgraded, or user-customized rules', () {
      expect(needsLoopDirectRulesUpgrade(const []), isFalse);
      expect(needsLoopDirectRulesUpgrade(buildLoopDefaultRules()), isFalse);
      expect(
        needsLoopDirectRulesUpgrade([
          ...buildLoopPreResolveDirectRules(),
          ...buildLoopPostResolveDirectRules(),
          const Rule(
            id: 1,
            ruleAction: RuleAction.MATCH,
            ruleTarget: 'Available',
          ),
        ]),
        isFalse,
      );
      expect(
        needsLoopDirectRulesUpgrade(const [
          Rule(
            id: 1,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'example.com',
            ruleTarget: 'DIRECT',
          ),
          Rule(id: 2, ruleAction: RuleAction.MATCH, ruleTarget: 'Available'),
        ]),
        isFalse,
      );
      expect(
        needsLoopDirectRulesUpgrade(const [
          Rule(
            id: 1,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'ads.example',
            ruleTarget: 'REJECT',
          ),
          Rule(id: 2, ruleAction: RuleAction.MATCH, ruleTarget: 'Available'),
        ]),
        isFalse,
      );
      expect(
        needsLoopDirectRulesUpgrade(const [
          Rule(
            id: 1,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: 'youtube.com',
            ruleTarget: 'HK',
          ),
          Rule(id: 2, ruleAction: RuleAction.MATCH, ruleTarget: 'Available'),
        ]),
        isFalse,
      );
    });
  });

  group('upgradeLoopDirectRules', () {
    test('upgrades MATCH-only rules without adding deleted service rules', () {
      const original = [
        Rule(id: 77, ruleAction: RuleAction.MATCH, ruleTarget: 'HK'),
      ];

      final upgraded = upgradeLoopDirectRules(original);

      expect(upgraded.map((rule) => rule.rawValue).toList(), [
        ..._expectedDirectRawValues,
        'MATCH,HK',
      ]);
      expect(upgraded.last.id, 77);
      expect(identical(upgradeLoopDirectRules(upgraded), upgraded), isTrue);
    });

    test('preserves legacy service ids and inserts Telegram CIDRs', () {
      final legacy = [
        ..._legacyServiceRules(startId: 500),
        const Rule(
          id: 900,
          ruleAction: RuleAction.MATCH,
          ruleTarget: 'Available',
        ),
      ];

      final upgraded = upgradeLoopDirectRules(legacy);

      expect(upgraded.map((rule) => rule.rawValue).toList(), [
        ..._expectedPreResolveDirect,
        ..._expectedYoutubeRawValues,
        ..._expectedTelegramDomainRawValues,
        ..._expectedTelegramCidrRawValues,
        ..._expectedPostResolveDirect,
        'MATCH,Available',
      ]);
      expect(upgraded.sublist(7, 18).map((rule) => rule.id).toList(), [
        for (var id = 500; id < 511; id++) id,
      ]);
      expect(upgraded.last.id, 900);
      expect(identical(upgradeLoopDirectRules(upgraded), upgraded), isTrue);
    });

    test('inserts Telegram CIDRs immediately after Telegram domains', () {
      const legacy = [
        Rule(
          id: 10,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 't.me',
          ruleTarget: 'Telegram',
        ),
        Rule(
          id: 11,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 'youtube.com',
          ruleTarget: 'YouTube',
        ),
        Rule(id: 12, ruleAction: RuleAction.MATCH, ruleTarget: 'SG'),
      ];

      final upgraded = upgradeLoopDirectRules(legacy);

      expect(upgraded.map((rule) => rule.rawValue).toList(), [
        ..._expectedPreResolveDirect,
        'DOMAIN-SUFFIX,t.me,Telegram',
        ..._expectedTelegramCidrRawValues,
        'DOMAIN-SUFFIX,youtube.com,YouTube',
        ..._expectedPostResolveDirect,
        'MATCH,SG',
      ]);
      expect(upgraded[7].id, 10);
      expect(upgraded[22].id, 11);
      expect(upgraded.last.id, 12);
    });

    test('returns non-legacy rules unchanged and tolerates missing MATCH', () {
      const custom = [
        Rule(
          id: 1,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 'example.com',
          ruleTarget: 'DIRECT',
        ),
      ];
      expect(identical(upgradeLoopDirectRules(custom), custom), isTrue);

      const youtubeOnly = [
        Rule(
          id: 2,
          ruleAction: RuleAction.DOMAIN_SUFFIX,
          content: 'youtube.com',
          ruleTarget: 'YouTube',
        ),
      ];
      expect(upgradeLoopDirectRules(youtubeOnly).map((rule) => rule.rawValue), [
        ..._expectedPreResolveDirect,
        'DOMAIN-SUFFIX,youtube.com,YouTube',
        ..._expectedPostResolveDirect,
      ]);
    });
  });

  group('mergeMissingLoopDefaults and reconcileLoopWorkspaceReferences', () {
    test('mergeMissingLoopDefaults upgrades legacy rules idempotently', () {
      const legacy = [
        Rule(id: 42, ruleAction: RuleAction.MATCH, ruleTarget: 'HK'),
      ];
      final merged = mergeMissingLoopDefaults(
        existingGroups: const [],
        existingRules: legacy,
      );

      expect(merged.rules.map((rule) => rule.rawValue).toList(), [
        ..._expectedDirectRawValues,
        'MATCH,HK',
      ]);
      expect(merged.rules.last.id, 42);

      final secondPass = mergeMissingLoopDefaults(
        existingGroups: merged.groups,
        existingRules: merged.rules,
      );
      expect(identical(secondPass.rules, merged.rules), isTrue);
    });

    test(
      'deleting YouTube and Telegram keeps all 9 DIRECT rules and MATCH',
      () {
        const available = ProxyGroup(
          id: 1,
          name: loopDefaultPolicyName,
          type: GroupType.Selector,
          use: ['Sub-One'],
          emptyFallback: 'DIRECT',
        );
        final reconciled = reconcileLoopWorkspaceReferences(
          groups: const [available],
          rules: buildLoopDefaultRules(),
          providers: const ['Sub-One'],
          removedNames: const {'YouTube', 'Telegram'},
        );

        expect(reconciled.rules.map((rule) => rule.rawValue).toList(), [
          ..._expectedDirectRawValues,
          'MATCH,Available',
        ]);
      },
    );
  });

  group('buildLoopDefaultRulesForGroups', () {
    test('includes YouTube and Telegram when both groups exist', () {
      final rules = buildLoopDefaultRulesForGroups(
        groupNames: const ['Available', 'YouTube', 'Telegram', 'HK'],
      );

      expect(rules.map((rule) => rule.rawValue).toList(), [
        ..._expectedPreResolveDirect,
        ..._expectedYoutubeRawValues,
        ..._expectedTelegramDomainRawValues,
        ..._expectedTelegramCidrRawValues,
        ..._expectedPostResolveDirect,
        'MATCH,Available',
      ]);
    });

    test('omits service rules when only Available exists', () {
      final rules = buildLoopDefaultRulesForGroups(
        groupNames: const ['Available'],
      );

      expect(rules.map((rule) => rule.rawValue).toList(), [
        ..._expectedDirectRawValues,
        'MATCH,Available',
      ]);
    });

    test('includes only Telegram rules and honors defaultTarget', () {
      final rules = buildLoopDefaultRulesForGroups(
        groupNames: const ['Available', 'Telegram'],
        defaultTarget: 'DIRECT',
      );

      expect(rules.map((rule) => rule.rawValue).toList(), [
        ..._expectedPreResolveDirect,
        ..._expectedTelegramDomainRawValues,
        ..._expectedTelegramCidrRawValues,
        ..._expectedPostResolveDirect,
        'MATCH,DIRECT',
      ]);
    });

    test('falls back to first non-empty group or DIRECT', () {
      final customOnly = buildLoopDefaultRulesForGroups(
        groupNames: const ['', 'Custom'],
        defaultTarget: '',
      );
      expect(customOnly.last.rawValue, 'MATCH,Custom');

      final emptyGroups = buildLoopDefaultRulesForGroups(groupNames: const []);
      expect(emptyGroups.map((rule) => rule.rawValue).toList(), [
        ..._expectedDirectRawValues,
        'MATCH,DIRECT',
      ]);
    });
  });

  group('rule list helpers', () {
    Rule domain(int id, String content, String target) => Rule(
      id: id,
      ruleAction: RuleAction.DOMAIN_SUFFIX,
      content: content,
      ruleTarget: target,
    );
    Rule match(int id, String target) =>
        Rule(id: id, ruleAction: RuleAction.MATCH, ruleTarget: target);
    Rule ruleSet(
      int id,
      String provider,
      String target, {
      bool noResolve = false,
    }) => Rule(
      id: id,
      ruleAction: RuleAction.RULE_SET,
      ruleProvider: provider,
      ruleTarget: target,
      noResolve: noResolve,
    );

    test('trailingMatchIndexOf returns last MATCH index or -1', () {
      final rules = [
        match(1, 'DIRECT'),
        domain(2, 'example.com', 'Available'),
        match(3, 'Available'),
      ];
      expect(trailingMatchIndexOf(rules), 2);
      expect(trailingMatchIndexOf([rules[1]]), -1);
    });

    test('upsertRuleBeforeMatch inserts before MATCH and edits in place', () {
      final initial = [domain(1, 'a.test', 'DIRECT'), match(2, 'Available')];
      final added = domain(3, 'b.test', 'HK');

      final inserted = upsertRuleBeforeMatch(initial, added);
      expect(inserted.map((r) => r.id).toList(), [1, 3, 2]);

      final updated = upsertRuleBeforeMatch(
        inserted,
        added.copyWith(ruleTarget: 'SG'),
      );
      expect(updated.map((r) => r.rawValue).toList(), [
        'DOMAIN-SUFFIX,a.test,DIRECT',
        'DOMAIN-SUFFIX,b.test,SG',
        'MATCH,Available',
      ]);

      final matchUpdated = upsertRuleBeforeMatch(updated, match(99, 'JP'));
      expect(matchUpdated.last.id, 99);
      expect(matchUpdated.last.rawValue, 'MATCH,JP');
      expect(matchUpdated, hasLength(3));
      expect(upsertRuleBeforeMatch(const [], added), [added]);
    });

    test(
      'insertRulesBeforeMatch inserts non-MATCH rules and updates MATCH',
      () {
        final initial = [domain(1, 'a.test', 'DIRECT'), match(2, 'Available')];
        expect(
          identical(insertRulesBeforeMatch(initial, const []), initial),
          true,
        );

        final next = insertRulesBeforeMatch(initial, [
          domain(3, 'b.test', 'HK'),
          match(4, 'SG'),
          domain(5, 'c.test', 'JP'),
        ]);
        expect(next.map((r) => r.rawValue).toList(), [
          'DOMAIN-SUFFIX,a.test,DIRECT',
          'DOMAIN-SUFFIX,b.test,HK',
          'DOMAIN-SUFFIX,c.test,JP',
          'MATCH,SG',
        ]);

        final appended = insertRulesBeforeMatch(
          [domain(1, 'a.test', 'DIRECT')],
          [domain(2, 'b.test', 'HK'), match(3, 'Available')],
        );
        expect(appended.map((r) => r.id).toList(), [1, 2, 3]);
      },
    );

    test('bind, inspect, and unbind rule set helpers handle all counts', () {
      final base = [match(1, 'Available')];
      expect(ruleSetBindingCountOf(base, 'Ads'), 0);
      expect(boundRuleSetTargetOf(base, 'Ads'), isNull);
      expect(identical(unbindRuleSetRules(base, 'Ads'), base), isTrue);

      final bound = bindRuleSetRule(
        base,
        providerName: 'Ads',
        target: 'REJECT',
        noResolve: true,
      );
      expect(bound.map((r) => r.rawValue).toList(), [
        'RULE-SET,Ads,REJECT,no-resolve',
        'MATCH,Available',
      ]);
      expect(ruleSetBindingCountOf(bound, 'Ads'), 1);
      expect(boundRuleSetTargetOf(bound, 'Ads'), 'REJECT');
      expect(
        identical(
          bindRuleSetRule(
            bound,
            providerName: 'Ads',
            target: 'REJECT',
            noResolve: true,
          ),
          bound,
        ),
        isTrue,
      );

      final rebound = bindRuleSetRule(
        bound,
        providerName: 'Ads',
        target: 'DIRECT',
      );
      expect(rebound.first.id, bound.first.id);
      expect(rebound.first.rawValue, 'RULE-SET,Ads,DIRECT');

      final multiSame = [
        ruleSet(10, 'Geo', 'DIRECT'),
        ruleSet(11, 'Geo', 'DIRECT', noResolve: true),
        match(12, 'Available'),
      ];
      expect(ruleSetBindingCountOf(multiSame, 'Geo'), 2);
      expect(boundRuleSetTargetOf(multiSame, 'Geo'), 'DIRECT');

      final multiDiff = [
        multiSame[0],
        multiSame[1].copyWith(ruleTarget: 'HK'),
        multiSame[2],
      ];
      expect(ruleSetBindingCountOf(multiDiff, 'Geo'), 2);
      expect(boundRuleSetTargetOf(multiDiff, 'Geo'), isNull);
      expect(unbindRuleSetRules(multiDiff, 'Geo'), [multiSame[2]]);
    });

    test('reorderRuleList and duplicateRuleInList handle edge cases', () {
      final rules = [
        domain(1, 'a.test', 'DIRECT'),
        domain(2, 'b.test', 'DIRECT'),
        match(3, 'Available'),
      ];
      expect(identical(reorderRuleList(rules, 1, 1), rules), isTrue);
      expect(identical(reorderRuleList(rules, -1, 1), rules), isTrue);
      expect(identical(reorderRuleList(rules, 0, 3), rules), isTrue);
      expect(reorderRuleList(rules, 0, 2).map((r) => r.id).toList(), [2, 3, 1]);
      expect(reorderRuleList(rules, 2, 0).map((r) => r.id).toList(), [3, 1, 2]);

      expect(identical(duplicateRuleInList(rules, 999), rules), isTrue);
      final duplicated = duplicateRuleInList([
        rules[0].copyWith(order: 'a0'),
        rules[1],
        rules[2],
      ], 1);
      expect(duplicated, hasLength(4));
      expect(duplicated[1].id, isNot(1));
      expect(duplicated[1].order, isNull);
      expect(duplicated[1].rawValue, rules[0].rawValue);
      expect(duplicated[2].id, 2);
    });
  });
}
