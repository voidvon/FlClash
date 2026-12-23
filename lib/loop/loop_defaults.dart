import 'package:fl_clash/common/snowflake.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/loop/loop_rules.dart';
import 'package:fl_clash/models/clash_config.dart';
import 'package:fl_clash/models/custom_proxy_names.dart';
import 'package:fl_clash/models/dialer_target.dart';

export 'package:fl_clash/loop/loop_rules.dart';

const loopWorkspaceLabel = 'Vane';

const loopRegionGroups = <(String, String)>[
  ('HK', r'(?i)香港|hong.?kong|\bHK\b|🇭🇰'),
  ('TW', r'(?i)台湾|台灣|taiwan|\bTW\b|🇹🇼'),
  ('SG', r'(?i)新加坡|狮城|singapore|\bSG\b|🇸🇬'),
  ('JP', r'(?i)日本|东京|大阪|japan|\bJP\b|🇯🇵'),
  ('KR', r'(?i)韩国|韓國|首尔|korea|\bKR\b|🇰🇷'),
  ('US', r'(?i)美国|美國|united.?states|\bUSA?\b|🇺🇸'),
];

List<String> _dedupe(Iterable<String> items) {
  final seen = <String>{};
  return [
    for (final item in items)
      if (item.isNotEmpty && seen.add(item)) item,
  ];
}

Map<String, int>? _filterUsePosition(
  Map<String, int>? positions,
  List<String> keptProviders,
) {
  if (positions == null || positions.isEmpty) {
    return null;
  }
  final kept = keptProviders.toSet();
  final filtered = {
    for (final MapEntry(:key, :value) in positions.entries)
      if (kept.contains(key)) key: value,
  };
  return filtered.isEmpty ? null : filtered;
}

bool _hasImplicitSource(ProxyGroup group) =>
    group.includeAllProxies == true || group.includeAllProviders == true;

bool isBootstrapOnlyPoolGroup(ProxyGroup group) {
  final proxies = group.proxies ?? const <String>[];
  final use = group.use ?? const <String>[];
  return proxies.length == 1 &&
      proxies.first == loopDirectTarget &&
      use.isEmpty &&
      !_hasImplicitSource(group);
}

List<ProxyGroup> buildLoopDefaultGroups({
  List<String> manualProxies = const [],
  List<String> providers = const [],
}) {
  final uniqueProxies = _dedupe(manualProxies);
  final uniqueProviders = _dedupe(providers);
  final poolProxies = uniqueProxies.isEmpty && uniqueProviders.isEmpty
      ? const [loopDirectTarget]
      : uniqueProxies;
  final regionNames = [for (final (name, _) in loopRegionGroups) name];
  return [
    ProxyGroup(
      id: snowflake.id,
      name: loopDefaultPolicyName,
      type: GroupType.Selector,
      proxies: poolProxies.isEmpty ? null : poolProxies,
      use: uniqueProviders.isEmpty ? null : uniqueProviders,
      emptyFallback: loopDirectTarget,
    ),
    for (final (name, _) in loopServiceRuleDomains)
      ProxyGroup(
        id: snowflake.id,
        name: name,
        type: GroupType.Selector,
        proxies: [loopDefaultPolicyName, ...regionNames],
        includeAllProxies: true,
        includeAllProviders: true,
        emptyFallback: loopDirectTarget,
      ),
    for (final (name, filter) in loopRegionGroups)
      ProxyGroup(
        id: snowflake.id,
        name: name,
        type: GroupType.Selector,
        filter: filter,
        includeAllProxies: true,
        includeAllProviders: true,
        emptyFallback: loopDirectTarget,
      ),
  ];
}

ProxyGroup? findLoopPoolGroup(List<ProxyGroup> groups) {
  for (final group in groups) {
    if (group.name == loopDefaultPolicyName) {
      return group;
    }
  }
  for (final group in groups) {
    if (group.type == GroupType.Selector) {
      return group;
    }
  }
  return null;
}

ProxyGroup syncPoolGroupMembers(
  ProxyGroup group, {
  required List<String> allManualProxies,
  required List<String> allProviders,
  Set<String> removedProxies = const {},
  Set<String> removedProviders = const {},
  bool includeAllExisting = false,
  Set<String> addedProxies = const {},
  Set<String> addedProviders = const {},
}) {
  final existingProxies = group.proxies ?? const <String>[];
  final existingUse = group.use ?? const <String>[];
  final hadBootstrapDirect = isBootstrapOnlyPoolGroup(group);
  final nextProxies = _dedupe([
    for (final name in existingProxies)
      if (!removedProxies.contains(name)) name,
    for (final name in includeAllExisting ? allManualProxies : addedProxies)
      if (!removedProxies.contains(name)) name,
  ]);
  final nextUse = _dedupe([
    for (final name in existingUse)
      if (!removedProviders.contains(name)) name,
    for (final name in includeAllExisting ? allProviders : addedProviders)
      if (!removedProviders.contains(name)) name,
  ]);
  final hasRealSources =
      nextUse.isNotEmpty || nextProxies.any((name) => name != loopDirectTarget);
  final droppedBootstrap = hadBootstrapDirect && hasRealSources;
  final prunedProxies = droppedBootstrap
      ? nextProxies.where((name) => name != loopDirectTarget).toList()
      : nextProxies;
  final finalProxies =
      prunedProxies.isEmpty && nextUse.isEmpty && !_hasImplicitSource(group)
      ? const [loopDirectTarget]
      : prunedProxies;
  final clearDefaultSelected =
      removedProxies.contains(group.defaultSelected) ||
      (droppedBootstrap && group.defaultSelected == loopDirectTarget);
  return group.copyWith(
    proxies: finalProxies.isEmpty ? null : finalProxies,
    use: nextUse.isEmpty ? null : nextUse,
    usePosition: _filterUsePosition(group.usePosition, nextUse),
    defaultSelected: clearDefaultSelected ? null : group.defaultSelected,
  );
}

List<ProxyGroup> pruneRemovedSources(
  List<ProxyGroup> groups, {
  Set<String> removedProxies = const {},
  Set<String> removedProviders = const {},
}) {
  if (removedProxies.isEmpty && removedProviders.isEmpty) {
    return groups;
  }
  final poolId = findLoopPoolGroup(groups)?.id;
  return [
    for (final group in groups)
      _pruneGroupSources(
        group,
        removedProxies: removedProxies,
        removedProviders: removedProviders,
        keepPoolFallback: group.id == poolId,
      ),
  ];
}

ProxyGroup _pruneGroupSources(
  ProxyGroup group, {
  required Set<String> removedProxies,
  required Set<String> removedProviders,
  required bool keepPoolFallback,
}) {
  final existingProxies = group.proxies ?? const <String>[];
  final existingUse = group.use ?? const <String>[];
  final nextProxies = [
    for (final name in existingProxies)
      if (!removedProxies.contains(name)) name,
  ];
  final nextUse = [
    for (final name in existingUse)
      if (!removedProviders.contains(name)) name,
  ];
  final nextDefaultSelected = removedProxies.contains(group.defaultSelected)
      ? null
      : group.defaultSelected;
  final nextUsePosition = _filterUsePosition(group.usePosition, nextUse);
  final unchanged =
      nextProxies.length == existingProxies.length &&
      nextUse.length == existingUse.length &&
      nextDefaultSelected == group.defaultSelected &&
      (nextUsePosition?.length ?? 0) == (group.usePosition?.length ?? 0);
  if (unchanged) {
    return group;
  }
  // Only the pool group gets DIRECT back so emptied user groups keep failing validation.
  final finalProxies =
      keepPoolFallback &&
          nextProxies.isEmpty &&
          nextUse.isEmpty &&
          !_hasImplicitSource(group)
      ? const [loopDirectTarget]
      : nextProxies;
  return group.copyWith(
    proxies: finalProxies.isEmpty ? null : finalProxies,
    use: nextUse.isEmpty ? null : nextUse,
    usePosition: nextUsePosition,
    defaultSelected: nextDefaultSelected,
  );
}

String? defaultPolicyTargetOf(List<Rule> rules) {
  for (var i = rules.length - 1; i >= 0; i--) {
    if (rules[i].ruleAction == RuleAction.MATCH) {
      return rules[i].realTarget;
    }
  }
  return null;
}

List<Rule> withDefaultPolicyTarget(List<Rule> rules, String target) {
  for (var i = rules.length - 1; i >= 0; i--) {
    if (rules[i].ruleAction == RuleAction.MATCH) {
      if (rules[i].ruleTarget == target) {
        return rules;
      }
      final next = List<Rule>.of(rules);
      next[i] = rules[i].copyWith(ruleTarget: target);
      return next;
    }
  }
  return [
    ...rules,
    Rule(id: snowflake.id, ruleAction: RuleAction.MATCH, ruleTarget: target),
  ];
}

ProxyGroup _reconcileGroupReferences(
  ProxyGroup group, {
  required Set<String> validGroupMembers,
  required Set<String> manualProxySet,
  required Set<String> providerSet,
  required Set<String> removedNames,
  required bool pruneMissingProviders,
  required bool isPool,
}) {
  final existingProxies = group.proxies ?? const <String>[];
  final nextProxies = [
    for (final name in existingProxies)
      if (validGroupMembers.contains(name)) name,
  ];
  final prunedProxyNames = {
    for (final name in existingProxies)
      if (!validGroupMembers.contains(name)) name,
  };
  final existingUse = group.use ?? const <String>[];
  final nextUse = pruneMissingProviders
      ? [
          for (final name in existingUse)
            if (providerSet.contains(name)) name,
        ]
      : existingUse;
  final nextUsePosition = _filterUsePosition(group.usePosition, nextUse);
  final clearDefaultSelected =
      group.defaultSelected != null &&
      (removedNames.contains(group.defaultSelected) ||
          prunedProxyNames.contains(group.defaultSelected));
  final nextDefaultSelected = clearDefaultSelected
      ? null
      : group.defaultSelected;
  final resetEmptyFallback =
      group.emptyFallback != null &&
      group.emptyFallback!.isNotEmpty &&
      !reservedProxyNames.contains(group.emptyFallback) &&
      !manualProxySet.contains(group.emptyFallback);
  final nextEmptyFallback = resetEmptyFallback
      ? loopDirectTarget
      : group.emptyFallback;
  final prunedAnyMember =
      nextProxies.length != existingProxies.length ||
      nextUse.length != existingUse.length;
  final finalProxies =
      nextProxies.isEmpty &&
          nextUse.isEmpty &&
          !_hasImplicitSource(group) &&
          (isPool || prunedAnyMember)
      ? const [loopDirectTarget]
      : nextProxies;
  final unchanged =
      !prunedAnyMember &&
      finalProxies.length == existingProxies.length &&
      (nextUsePosition?.length ?? 0) == (group.usePosition?.length ?? 0) &&
      nextDefaultSelected == group.defaultSelected &&
      nextEmptyFallback == group.emptyFallback;
  if (unchanged) {
    return group;
  }
  return group.copyWith(
    proxies: finalProxies.isEmpty ? null : finalProxies,
    use: nextUse.isEmpty ? null : nextUse,
    usePosition: nextUsePosition,
    defaultSelected: nextDefaultSelected,
    emptyFallback: nextEmptyFallback,
  );
}

List<Rule> _reconcileRules(
  List<Rule> rules, {
  required Set<String> validRuleTargets,
  required String fallbackTarget,
  Set<String> removedRuleProviders = const {},
  Set<String> ruleProviderSet = const {},
  bool pruneMissingRuleProviders = false,
}) {
  var rulesChanged = false;
  final nextRules = <Rule>[];
  for (final rule in rules) {
    if (rule.ruleAction == RuleAction.SUB_RULE) {
      nextRules.add(rule);
    } else if (rule.ruleAction == RuleAction.MATCH) {
      if (rule.realTarget != null &&
          validRuleTargets.contains(rule.realTarget)) {
        nextRules.add(rule);
      } else {
        rulesChanged = true;
        nextRules.add(rule.copyWith(ruleTarget: fallbackTarget));
      }
    } else if (rule.ruleAction == RuleAction.RULE_SET &&
        (removedRuleProviders.contains(rule.ruleProvider) ||
            (pruneMissingRuleProviders &&
                (rule.ruleProvider == null ||
                    !ruleProviderSet.contains(rule.ruleProvider))))) {
      rulesChanged = true;
    } else if (rule.realTarget != null &&
        validRuleTargets.contains(rule.realTarget)) {
      nextRules.add(rule);
    } else {
      rulesChanged = true;
    }
  }
  return rulesChanged ? nextRules : rules;
}

({
  List<ProxyGroup> groups,
  List<Rule> rules,
  Map<int, String> dialers,
  Map<String, String> selectedMap,
})
reconcileLoopWorkspaceReferences({
  required List<ProxyGroup> groups,
  required List<Rule> rules,
  Map<int, String> dialers = const {},
  Map<String, String> selectedMap = const {},
  List<String> manualProxies = const [],
  List<String> providers = const [],
  Set<String> extraBaseTargets = const {},
  Set<String> removedNames = const {},
  Set<String> removedRuleProviders = const {},
  List<String> ruleProviders = const [],
  bool pruneMissingProviders = false,
  bool pruneMissingRuleProviders = false,
}) {
  final groupNames = {for (final group in groups) group.name};
  final manualProxySet = {
    for (final name in manualProxies)
      if (name.isNotEmpty) name,
  };
  final providerSet = {
    for (final name in providers)
      if (name.isNotEmpty) name,
  };
  final ruleProviderSet = {
    for (final name in ruleProviders)
      if (name.isNotEmpty) name,
  };
  final validGroupMembers = {
    ...groupNames,
    ...manualProxySet,
    ...RuleTarget.baseTargets,
    ...reservedProxyNames,
    ...extraBaseTargets,
  };
  final poolId = findLoopPoolGroup(groups)?.id;
  var groupsChanged = false;
  final nextGroups = [
    for (final group in groups)
      () {
        final next = _reconcileGroupReferences(
          group,
          validGroupMembers: validGroupMembers,
          manualProxySet: manualProxySet,
          providerSet: providerSet,
          removedNames: removedNames,
          pruneMissingProviders: pruneMissingProviders,
          isPool: group.id == poolId,
        );
        if (!identical(next, group)) {
          groupsChanged = true;
        }
        return next;
      }(),
  ];
  final resolvedGroups = groupsChanged ? nextGroups : groups;
  final declaredManualProxies = {
    for (final group in resolvedGroups)
      for (final name in group.proxies ?? const <String>[])
        if (manualProxySet.contains(name)) name,
  };
  final validRuleTargets = {
    ...groupNames,
    ...declaredManualProxies,
    ...RuleTarget.builtinTargets,
    ...extraBaseTargets,
  };
  final fallbackTarget =
      findLoopPoolGroup(resolvedGroups)?.name ?? loopDirectTarget;
  final nextRules = _reconcileRules(
    rules,
    validRuleTargets: validRuleTargets,
    fallbackTarget: fallbackTarget,
    removedRuleProviders: removedRuleProviders,
    ruleProviderSet: ruleProviderSet,
    pruneMissingRuleProviders: pruneMissingRuleProviders,
  );
  bool keepsDialer(String value) {
    final target = parseProviderDialerTarget(value);
    return target != null
        ? providerSet.contains(target.provider)
        : validRuleTargets.contains(value);
  }

  final nextDialers = {
    for (final MapEntry(:key, :value) in dialers.entries)
      if (keepsDialer(value)) key: value,
  };
  final nextSelectedMap = {
    for (final MapEntry(:key, :value) in selectedMap.entries)
      if (groupNames.contains(key) && !removedNames.contains(value)) key: value,
  };
  return (
    groups: resolvedGroups,
    rules: nextRules,
    dialers: nextDialers.length == dialers.length ? dialers : nextDialers,
    selectedMap: nextSelectedMap.length == selectedMap.length
        ? selectedMap
        : nextSelectedMap,
  );
}

({List<ProxyGroup> groups, List<Rule> rules}) mergeMissingLoopDefaults({
  required List<ProxyGroup> existingGroups,
  required List<Rule> existingRules,
  List<String> manualProxies = const [],
  List<String> providers = const [],
}) {
  final existingNames = {for (final group in existingGroups) group.name};
  final missingGroups = [
    for (final group in buildLoopDefaultGroups(
      manualProxies: manualProxies,
      providers: providers,
    ))
      if (!existingNames.contains(group.name)) group,
  ];
  final upgradedRules = needsLoopDirectRulesUpgrade(existingRules)
      ? upgradeLoopDirectRules(existingRules)
      : existingRules;
  final hasMatch = upgradedRules.any(
    (rule) => rule.ruleAction == RuleAction.MATCH,
  );
  return (
    groups: missingGroups.isEmpty
        ? existingGroups
        : [...existingGroups, ...missingGroups],
    rules: hasMatch
        ? upgradedRules
        : [
            ...upgradedRules,
            Rule(
              id: snowflake.id,
              ruleAction: RuleAction.MATCH,
              ruleTarget: loopDefaultPolicyName,
            ),
          ],
  );
}
