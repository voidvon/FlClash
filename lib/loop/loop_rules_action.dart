import 'package:fl_clash/common/snowflake.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/loop/loop_defaults.dart';
import 'package:fl_clash/loop/loop_workspace.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final loopRulesActionProvider = NotifierProvider<LoopRulesAction, void>(
  LoopRulesAction.new,
);

bool _sameRules(List<Rule> a, List<Rule> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

Rule _ensureRuleId(Rule rule) =>
    rule.id == -1 ? rule.copyWith(id: snowflake.id) : rule;

class LoopRulesAction extends Notifier<void> {
  @override
  void build() {}

  Future<void> _mutate(
    int profileId,
    Future<List<Rule>> Function(List<Rule> current) transform,
  ) => ref.read(loopWorkspaceActionProvider.notifier).runSerialized(() async {
    final current = await database.rulesDao.queryProfileRules(profileId).get();
    final next = await transform(current);
    if (_sameRules(current, next)) {
      return;
    }
    await database.batch(
      (b) => database.rulesDao.setProfileRulesWithBatch(profileId, b, next),
    );
    ref.read(loopWorkspaceActionProvider.notifier).applyWorkspace(profileId);
  });

  Future<List<Rule>> _withFallbackMatchIfNeeded(
    int profileId,
    List<Rule> rules,
  ) async {
    if (rules.isNotEmpty) {
      return rules;
    }
    final groups = await database.proxyGroupsDao.query(profileId).get();
    if (groups.isEmpty) {
      return rules;
    }
    return withDefaultPolicyTarget(
      const [],
      findLoopPoolGroup(groups)?.name ?? loopDefaultPolicyName,
    );
  }

  Future<void> saveRule(int profileId, Rule rule) => _mutate(
    profileId,
    (current) async => upsertRuleBeforeMatch(current, _ensureRuleId(rule)),
  );

  Future<void> insertRules(int profileId, List<Rule> added) =>
      _mutate(profileId, (current) async {
        final normalized = [for (final rule in added) _ensureRuleId(rule)];
        return insertRulesBeforeMatch(current, normalized);
      });

  Future<void> deleteRules(int profileId, Set<int> ruleIds) {
    if (ruleIds.isEmpty) {
      return Future<void>.value();
    }
    return _mutate(profileId, (current) async {
      final filtered = [
        for (final rule in current)
          if (!ruleIds.contains(rule.id)) rule,
      ];
      if (filtered.length == current.length) {
        return current;
      }
      return _withFallbackMatchIfNeeded(profileId, filtered);
    });
  }

  Future<void> moveRule(int profileId, int oldIndex, int newIndex) => _mutate(
    profileId,
    (current) async => reorderRuleList(current, oldIndex, newIndex),
  );

  Future<void> duplicateRule(int profileId, int ruleId) => _mutate(
    profileId,
    (current) async => duplicateRuleInList(current, ruleId),
  );

  Future<void> replaceRules(int profileId, List<Rule> rules) =>
      _mutate(profileId, (_) async {
        final normalized = [for (final rule in rules) _ensureRuleId(rule)];
        return _withFallbackMatchIfNeeded(profileId, normalized);
      });

  Future<void> bindRuleProvider(
    int profileId, {
    required String providerName,
    required String target,
    bool noResolve = false,
  }) => _mutate(
    profileId,
    (current) async => bindRuleSetRule(
      current,
      providerName: providerName,
      target: target,
      noResolve: noResolve,
    ),
  );

  Future<void> unbindRuleProvider(int profileId, String providerName) =>
      _mutate(
        profileId,
        (current) async => unbindRuleSetRules(current, providerName),
      );

  Future<void> bindAppPolicy(
    int profileId, {
    required String appName,
    required String target,
  }) => _mutate(
    profileId,
    (current) async =>
        bindAppPolicyRule(current, appName: appName, target: target),
  );

  Future<void> unbindAppPolicy(int profileId, String appName) =>
      _mutate(profileId, (current) async {
        final next = unbindAppPolicyRules(current, appName);
        if (identical(next, current)) {
          return current;
        }
        return _withFallbackMatchIfNeeded(profileId, next);
      });

  Future<void> resetDefaultRules(int profileId) =>
      _mutate(profileId, (current) async {
        final groups = await database.proxyGroupsDao.query(profileId).get();
        final groupNames = [for (final group in groups) group.name];
        final validTargets = {...groupNames, ...RuleTarget.builtinTargets};
        final currentTarget = defaultPolicyTargetOf(current);
        final defaultTarget =
            currentTarget != null && validTargets.contains(currentTarget)
            ? currentTarget
            : null;
        return buildLoopDefaultRulesForGroups(
          groupNames: groupNames,
          defaultTarget: defaultTarget,
        );
      });

  Future<void> cleanupRemovedRuleProviders(Iterable<String> labels) => ref
      .read(loopWorkspaceActionProvider.notifier)
      .cleanupRemovedRuleProviders(labels);
}
