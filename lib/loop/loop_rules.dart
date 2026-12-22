import 'package:fl_clash/common/snowflake.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/clash_config.dart';

const loopDefaultPolicyName = 'Available';
const loopDirectTarget = 'DIRECT';
const _telegramTarget = 'Telegram';

const _directDomainSuffixes = ['cn', 'lan', 'local', 'localhost'];

const loopServiceRuleDomains = <(String, List<String>)>[
  (
    'YouTube',
    [
      'youtube.com',
      'youtu.be',
      'googlevideo.com',
      'ytimg.com',
      'youtubei.googleapis.com',
      'youtube-nocookie.com',
    ],
  ),
  (
    _telegramTarget,
    ['telegram.org', 't.me', 'telegram.me', 'tdesktop.com', 'telegra.ph'],
  ),
];

const _telegramIpv4Cidrs = [
  '91.108.56.0/22',
  '91.108.4.0/22',
  '91.108.8.0/22',
  '91.108.16.0/22',
  '91.108.12.0/22',
  '149.154.160.0/20',
  '91.105.192.0/23',
  '91.108.20.0/22',
  '185.76.151.0/24',
];

const _telegramIpv6Cidrs = [
  '2001:b28:f23d::/48',
  '2001:b28:f23f::/48',
  '2001:67c:4e8::/48',
  '2001:b28:f23c::/48',
  '2a0a:f280::/32',
];

final Map<String, Set<String>> _legacyServiceDomainsByTarget = {
  for (final (target, domains) in loopServiceRuleDomains)
    target: domains.toSet(),
};

List<Rule> _buildTelegramCidrRules() => [
  for (final cidr in _telegramIpv4Cidrs)
    Rule(
      id: snowflake.id,
      ruleAction: RuleAction.IP_CIDR,
      content: cidr,
      ruleTarget: _telegramTarget,
      noResolve: true,
    ),
  for (final cidr in _telegramIpv6Cidrs)
    Rule(
      id: snowflake.id,
      ruleAction: RuleAction.IP_CIDR6,
      content: cidr,
      ruleTarget: _telegramTarget,
      noResolve: true,
    ),
];

List<Rule> buildLoopPreResolveDirectRules() => [
  Rule(
    id: snowflake.id,
    ruleAction: RuleAction.GEOIP,
    content: 'LAN',
    ruleTarget: loopDirectTarget,
    noResolve: true,
  ),
  Rule(
    id: snowflake.id,
    ruleAction: RuleAction.GEOSITE,
    content: 'private',
    ruleTarget: loopDirectTarget,
  ),
  for (final suffix in _directDomainSuffixes)
    Rule(
      id: snowflake.id,
      ruleAction: RuleAction.DOMAIN_SUFFIX,
      content: suffix,
      ruleTarget: loopDirectTarget,
    ),
  Rule(
    id: snowflake.id,
    ruleAction: RuleAction.GEOSITE,
    content: 'cn',
    ruleTarget: loopDirectTarget,
  ),
];

List<Rule> buildLoopPostResolveDirectRules() => [
  Rule(
    id: snowflake.id,
    ruleAction: RuleAction.GEOIP,
    content: 'LAN',
    ruleTarget: loopDirectTarget,
  ),
  Rule(
    id: snowflake.id,
    ruleAction: RuleAction.GEOIP,
    content: 'CN',
    ruleTarget: loopDirectTarget,
  ),
];

List<Rule> buildLoopDefaultRules({
  String defaultTarget = loopDefaultPolicyName,
}) => buildLoopDefaultRulesForGroups(
  groupNames: [for (final (target, _) in loopServiceRuleDomains) target],
  defaultTarget: defaultTarget,
);

List<Rule> buildLoopDefaultRulesForGroups({
  required Iterable<String> groupNames,
  String? defaultTarget,
}) {
  final groupSet = <String>{};
  String? firstGroup;
  for (final name in groupNames) {
    if (name.isEmpty) {
      continue;
    }
    firstGroup ??= name;
    groupSet.add(name);
  }
  final resolvedTarget = defaultTarget != null && defaultTarget.isNotEmpty
      ? defaultTarget
      : groupSet.contains(loopDefaultPolicyName)
      ? loopDefaultPolicyName
      : firstGroup ?? loopDirectTarget;
  return [
    ...buildLoopPreResolveDirectRules(),
    for (final (target, domains) in loopServiceRuleDomains)
      if (groupSet.contains(target)) ...[
        for (final domain in domains)
          Rule(
            id: snowflake.id,
            ruleAction: RuleAction.DOMAIN_SUFFIX,
            content: domain,
            ruleTarget: target,
          ),
        if (target == _telegramTarget) ..._buildTelegramCidrRules(),
      ],
    ...buildLoopPostResolveDirectRules(),
    Rule(
      id: snowflake.id,
      ruleAction: RuleAction.MATCH,
      ruleTarget: resolvedTarget,
    ),
  ];
}

int trailingMatchIndexOf(List<Rule> rules) {
  for (var i = rules.length - 1; i >= 0; i--) {
    if (rules[i].ruleAction == RuleAction.MATCH) {
      return i;
    }
  }
  return -1;
}

List<Rule> upsertRuleBeforeMatch(List<Rule> rules, Rule rule) {
  for (var i = 0; i < rules.length; i++) {
    if (rules[i].id == rule.id) {
      final next = List<Rule>.of(rules);
      next[i] = rule;
      return next;
    }
  }
  final matchIndex = trailingMatchIndexOf(rules);
  if (rule.ruleAction == RuleAction.MATCH) {
    if (matchIndex >= 0) {
      final next = List<Rule>.of(rules);
      next[matchIndex] = rule;
      return next;
    }
    return [...rules, rule];
  }
  if (matchIndex >= 0) {
    return [
      ...rules.sublist(0, matchIndex),
      rule,
      ...rules.sublist(matchIndex),
    ];
  }
  return [...rules, rule];
}

List<Rule> insertRulesBeforeMatch(List<Rule> rules, List<Rule> added) {
  if (added.isEmpty) {
    return rules;
  }
  final nonMatch = <Rule>[];
  Rule? lastMatch;
  for (final rule in added) {
    if (rule.ruleAction == RuleAction.MATCH) {
      lastMatch = rule;
    } else {
      nonMatch.add(rule);
    }
  }
  final matchIndex = trailingMatchIndexOf(rules);
  final next = matchIndex >= 0
      ? [
          ...rules.sublist(0, matchIndex),
          ...nonMatch,
          ...rules.sublist(matchIndex),
        ]
      : [...rules, ...nonMatch];
  if (lastMatch == null) {
    return next;
  }
  final nextMatchIndex = trailingMatchIndexOf(next);
  if (nextMatchIndex >= 0) {
    next[nextMatchIndex] = lastMatch;
  } else {
    next.add(lastMatch);
  }
  return next;
}

int ruleSetBindingCountOf(List<Rule> rules, String providerName) {
  var count = 0;
  for (final rule in rules) {
    if (rule.ruleAction == RuleAction.RULE_SET &&
        rule.ruleProvider == providerName) {
      count++;
    }
  }
  return count;
}

String? boundRuleSetTargetOf(List<Rule> rules, String providerName) {
  String? target;
  for (final rule in rules) {
    if (rule.ruleAction != RuleAction.RULE_SET ||
        rule.ruleProvider != providerName) {
      continue;
    }
    final ruleTarget = rule.ruleTarget;
    if (ruleTarget == null) {
      return null;
    }
    if (target == null) {
      target = ruleTarget;
    } else if (target != ruleTarget) {
      return null;
    }
  }
  return target;
}

List<Rule> bindRuleSetRule(
  List<Rule> rules, {
  required String providerName,
  required String target,
  bool noResolve = false,
}) {
  for (var i = 0; i < rules.length; i++) {
    final rule = rules[i];
    if (rule.ruleAction == RuleAction.RULE_SET &&
        rule.ruleProvider == providerName) {
      if (rule.ruleTarget == target && rule.noResolve == noResolve) {
        return rules;
      }
      final next = List<Rule>.of(rules);
      next[i] = rule.copyWith(ruleTarget: target, noResolve: noResolve);
      return next;
    }
  }
  return upsertRuleBeforeMatch(
    rules,
    Rule(
      id: snowflake.id,
      ruleAction: RuleAction.RULE_SET,
      ruleProvider: providerName,
      ruleTarget: target,
      noResolve: noResolve,
    ),
  );
}

List<Rule> unbindRuleSetRules(List<Rule> rules, String providerName) {
  final next = [
    for (final rule in rules)
      if (rule.ruleAction != RuleAction.RULE_SET ||
          rule.ruleProvider != providerName)
        rule,
  ];
  return next.length == rules.length ? rules : next;
}

bool _matchesAppProcessRule(Rule rule, String normalizedApp) =>
    rule.ruleAction == RuleAction.PROCESS_NAME &&
    (rule.content ?? '').trim().toLowerCase() == normalizedApp;

String? boundAppPolicyTargetOf(List<Rule> rules, String appName) {
  final normalized = appName.trim().toLowerCase();
  if (normalized.isEmpty) {
    return null;
  }
  for (final rule in rules) {
    if (_matchesAppProcessRule(rule, normalized)) {
      final target = rule.realTarget?.trim();
      return target == null || target.isEmpty ? null : target;
    }
  }
  return null;
}

List<Rule> bindAppPolicyRule(
  List<Rule> rules, {
  required String appName,
  required String target,
}) {
  final trimmedApp = appName.trim();
  final trimmedTarget = target.trim();
  if (trimmedApp.isEmpty || trimmedTarget.isEmpty) {
    return rules;
  }
  final normalized = trimmedApp.toLowerCase();
  var firstIndex = -1;
  var duplicateCount = 0;
  for (var i = 0; i < rules.length; i++) {
    if (_matchesAppProcessRule(rules[i], normalized)) {
      if (firstIndex < 0) {
        firstIndex = i;
      } else {
        duplicateCount++;
      }
    }
  }
  if (firstIndex >= 0) {
    final existing = rules[firstIndex];
    if (existing.ruleTarget == trimmedTarget &&
        !existing.customExit &&
        duplicateCount == 0) {
      return rules;
    }
    return [
      for (var i = 0; i < rules.length; i++)
        if (i == firstIndex)
          existing.copyWith(ruleTarget: trimmedTarget, customExit: false)
        else if (!_matchesAppProcessRule(rules[i], normalized))
          rules[i],
    ];
  }
  return [
    Rule(
      id: snowflake.id,
      ruleAction: RuleAction.PROCESS_NAME,
      content: trimmedApp,
      ruleTarget: trimmedTarget,
    ),
    ...rules,
  ];
}

List<Rule> unbindAppPolicyRules(List<Rule> rules, String appName) {
  final normalized = appName.trim().toLowerCase();
  if (normalized.isEmpty) {
    return rules;
  }
  final next = [
    for (final rule in rules)
      if (!_matchesAppProcessRule(rule, normalized)) rule,
  ];
  return next.length == rules.length ? rules : next;
}

List<Rule> reorderRuleList(List<Rule> rules, int oldIndex, int newIndex) {
  if (oldIndex < 0 ||
      oldIndex >= rules.length ||
      newIndex < 0 ||
      newIndex >= rules.length ||
      oldIndex == newIndex) {
    return rules;
  }
  final next = List<Rule>.of(rules);
  final moved = next.removeAt(oldIndex);
  next.insert(newIndex, moved);
  return next;
}

List<Rule> duplicateRuleInList(List<Rule> rules, int ruleId) {
  final index = rules.indexWhere((rule) => rule.id == ruleId);
  if (index < 0) {
    return rules;
  }
  final next = List<Rule>.of(rules);
  next.insert(index + 1, rules[index].copyWith(id: snowflake.id, order: null));
  return next;
}

bool _isLegacyServiceDomainRule(Rule rule) {
  if (rule.ruleAction != RuleAction.DOMAIN_SUFFIX) {
    return false;
  }
  final target = rule.ruleTarget;
  final content = rule.content;
  if (target == null || content == null) {
    return false;
  }
  return _legacyServiceDomainsByTarget[target]?.contains(content) ?? false;
}

bool needsLoopDirectRulesUpgrade(List<Rule> rules) {
  if (rules.isEmpty) {
    return false;
  }
  for (final rule in rules) {
    if (rule.ruleAction != RuleAction.MATCH &&
        !_isLegacyServiceDomainRule(rule)) {
      return false;
    }
  }
  return true;
}

List<Rule> upgradeLoopDirectRules(List<Rule> rules) {
  if (!needsLoopDirectRulesUpgrade(rules)) {
    return rules;
  }
  final nonMatchRules = <Rule>[];
  final matchRules = <Rule>[];
  var lastTelegramIndex = -1;
  var hasTelegramCidr = false;
  for (final rule in rules) {
    if (rule.ruleAction == RuleAction.MATCH) {
      matchRules.add(rule);
      continue;
    }
    if (rule.ruleTarget == _telegramTarget) {
      lastTelegramIndex = nonMatchRules.length;
      if (rule.ruleAction == RuleAction.IP_CIDR ||
          rule.ruleAction == RuleAction.IP_CIDR6) {
        hasTelegramCidr = true;
      }
    }
    nonMatchRules.add(rule);
  }
  final serviceRules = lastTelegramIndex >= 0 && !hasTelegramCidr
      ? [
          ...nonMatchRules.sublist(0, lastTelegramIndex + 1),
          ..._buildTelegramCidrRules(),
          ...nonMatchRules.sublist(lastTelegramIndex + 1),
        ]
      : nonMatchRules;
  return [
    ...buildLoopPreResolveDirectRules(),
    ...serviceRules,
    ...buildLoopPostResolveDirectRules(),
    ...matchRules,
  ];
}
