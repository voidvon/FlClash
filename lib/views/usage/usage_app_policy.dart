import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/loop_mode.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/database/usage.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/loop/loop_defaults.dart';
import 'package:fl_clash/loop/loop_rules_action.dart';
import 'package:fl_clash/loop/loop_workspace.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _followRulesSentinel = '__usage_app_follow_rules__';
const _appPolicyBasicTargets = ['DIRECT', 'REJECT', 'REJECT-DROP'];
const _recentConnectionScanLimit = 200;
const _observedGroupSeparator = '\u0000';

bool canBindAppPolicy(String appName) =>
    appName.trim().isNotEmpty && !appName.contains(',');

List<String> observedAppPolicyGroups(ConnectionLog log, String appName) {
  final normalized = appName.trim().toLowerCase();
  if (normalized.isEmpty) {
    return const [];
  }
  final seen = <String>{};
  final groups = <String>[];
  for (final info in log.recentReversed(_recentConnectionScanLimit)) {
    if (info.metadata.process.trim().toLowerCase() != normalized) {
      continue;
    }
    final target = info.chains.lastOrNull?.trim();
    if (target != null && target.isNotEmpty && seen.add(target)) {
      groups.add(target);
    }
  }
  return groups;
}

Profile? _targetProfileOf(WidgetRef ref) {
  if (loopFocusedMode) {
    return ref.watch(loopWorkspaceProfileProvider) ??
        ref.watch(currentProfileProvider);
  }
  final profileId = ref.watch(currentProfileIdProvider);
  if (profileId == null) {
    return null;
  }
  return ref.watch(
    profilesProvider.select((state) => state.getProfile(profileId)),
  );
}

String? _boundTargetOf(WidgetRef ref, Profile? profile, String appName) {
  if (profile == null) {
    return null;
  }
  final profileRules =
      ref.watch(profileRulesProvider(profile.id)).value ?? const <Rule>[];
  final ownTarget = boundAppPolicyTargetOf(profileRules, appName);
  if (ownTarget != null || profile.type == ProfileType.custom) {
    return ownTarget;
  }
  final globalRules = ref.watch(globalRulesProvider).value ?? const <Rule>[];
  final disabled =
      (ref.watch(profileDisabledRuleIdsProvider(profile.id)).value ??
              const <int>[])
          .toSet();
  return boundAppPolicyTargetOf([
    for (final rule in globalRules)
      if (!disabled.contains(rule.id)) rule,
  ], appName);
}

String? _defaultTargetOf(WidgetRef ref, Profile? profile) {
  if (profile == null || profile.type != ProfileType.custom) {
    return null;
  }
  final rules = ref.watch(profileRulesProvider(profile.id)).value;
  return rules == null ? null : defaultPolicyTargetOf(rules);
}

Map<String, String> _policyGroupTypesOf(WidgetRef ref, Profile profile) {
  final groupTypes = <String, String>{};
  if (profile.type == ProfileType.custom) {
    final groups =
        ref.watch(proxyGroupsProvider(profile.id)).value ??
        const <ProxyGroup>[];
    for (final group in groups) {
      if (group.name.isNotEmpty) {
        groupTypes.putIfAbsent(group.name, () => group.type.name);
      }
    }
    return groupTypes;
  }
  final liveGroups = ref.watch(groupsProvider);
  if (liveGroups.isNotEmpty) {
    for (final group in liveGroups) {
      if (group.name.isNotEmpty && group.name != GroupName.GLOBAL.name) {
        groupTypes.putIfAbsent(group.name, () => group.type.name);
      }
    }
    return groupTypes;
  }
  final configGroups =
      ref.watch(clashConfigProvider(profile.id)).value?.proxyGroups ??
      const <ProxyGroup>[];
  for (final group in configGroups) {
    if (group.name.isNotEmpty && group.name != GroupName.GLOBAL.name) {
      groupTypes.putIfAbsent(group.name, () => group.type.name);
    }
  }
  return groupTypes;
}

({String value, String? subtitle}) _resolvePolicyDisplay(
  AppLocalizations l10n, {
  required String? boundTarget,
  required List<String> observedGroups,
  required String? defaultTarget,
  required Mode mode,
  required UsageSum sum,
}) {
  if (boundTarget != null) {
    return (value: boundTarget, subtitle: l10n.usageAppPolicyRuleMatched);
  }
  if (observedGroups.length == 1) {
    return (
      value: observedGroups.first,
      subtitle: l10n.usageAppPolicyFollowRules,
    );
  }
  if (observedGroups.length > 1) {
    return (
      value: l10n.usageAppPolicyMultiple(
        observedGroups.first,
        observedGroups.length,
      ),
      subtitle: l10n.usageAppPolicyFollowRules,
    );
  }
  if (mode == Mode.direct) {
    return (value: 'DIRECT', subtitle: l10n.usageAppPolicyFollowRules);
  }
  if (mode == Mode.global) {
    return (
      value: GroupName.GLOBAL.name,
      subtitle: l10n.usageAppPolicyFollowRules,
    );
  }
  if (sum.proxy == 0 && sum.direct > 0) {
    return (value: 'DIRECT', subtitle: l10n.usageAppPolicyFollowRules);
  }
  return (
    value: l10n.usageAppPolicyFollowRules,
    subtitle: defaultTarget == null
        ? null
        : l10n.usageAppPolicyDefault(defaultTarget),
  );
}

Future<void> _saveNonCustomAppPolicy(
  WidgetRef ref, {
  required int profileId,
  required String appName,
  required String selected,
}) async {
  final current = await database.rulesDao.queryProfileRules(profileId).get();
  if (selected == _followRulesSentinel) {
    final next = unbindAppPolicyRules(current, appName);
    var changed = !identical(next, current);
    if (changed) {
      await database.batch(
        (b) => database.rulesDao.setProfileRulesWithBatch(profileId, b, next),
      );
    }
    final globalRules = await database.rulesDao.queryGlobalRules().get();
    final disabled =
        (await database.rulesDao.queryDisabledRuleIds(profileId).get()).toSet();
    final normalized = appName.trim().toLowerCase();
    for (final rule in globalRules) {
      if (!disabled.contains(rule.id) &&
          rule.ruleAction == RuleAction.PROCESS_NAME &&
          (rule.content ?? '').trim().toLowerCase() == normalized) {
        await database.rulesDao.putDisabled(profileId, rule.id);
        changed = true;
      }
    }
    if (changed) {
      ref
          .read(setupActionProvider.notifier)
          .applyProfileDebounce(silence: true);
    }
    return;
  }
  final next = bindAppPolicyRule(current, appName: appName, target: selected);
  if (identical(next, current)) {
    return;
  }
  await database.batch(
    (b) => database.rulesDao.setProfileRulesWithBatch(profileId, b, next),
  );
  ref.read(setupActionProvider.notifier).applyProfileDebounce(silence: true);
}

Future<void> _showAppPolicySheet(
  BuildContext context,
  WidgetRef ref, {
  required String appName,
  required Profile? initialProfile,
}) async {
  var profile = initialProfile;
  if (profile == null && loopFocusedMode) {
    final id = await ref
        .read(loopWorkspaceActionProvider.notifier)
        .ensureWorkspace(activate: true, apply: false);
    if (!context.mounted) {
      return;
    }
    profile = ref.read(profileProvider(id));
  }
  if (profile == null || !context.mounted) {
    return;
  }
  final targetProfile = profile;
  final selected = await showNestedSheet<String>(
    context,
    builder: (context) => Consumer(
      builder: (_, ref, _) {
        final l10n = context.appLocalizations;
        final bound = _boundTargetOf(ref, targetProfile, appName);
        final defaultTarget = _defaultTargetOf(ref, targetProfile);
        final groupTypes = _policyGroupTypesOf(ref, targetProfile);
        final seen = <String>{...groupTypes.keys};
        final basicTargets = [
          for (final name in [
            ..._appPolicyBasicTargets,
            ...ref.watch(meshOutboundsProvider),
          ])
            if (name.isNotEmpty && seen.add(name)) name,
          if (bound != null && seen.add(bound)) bound,
        ];
        return SelectionSheet<String>(
          title: l10n.proxyGroup,
          sections: [
            SelectionSection(
              items: const [_followRulesSentinel],
              subtitleBuilder: (_, _) => defaultTarget == null
                  ? null
                  : l10n.usageAppPolicyDefault(defaultTarget),
            ),
            if (groupTypes.isNotEmpty)
              SelectionSection(
                label: l10n.proxyGroup,
                items: groupTypes.keys.toList(),
                subtitleBuilder: (_, name) => groupTypes[name],
              ),
            SelectionSection(label: l10n.basicStrategy, items: basicTargets),
          ],
          labelBuilder: (item) => item == _followRulesSentinel
              ? l10n.usageAppPolicyFollowRules
              : item,
          selectedOf: (ref) =>
              _boundTargetOf(ref, targetProfile, appName) ??
              _followRulesSentinel,
          onSelected: (item) => Navigator.of(context).pop(item),
        );
      },
    ),
  );
  if (selected == null) {
    return;
  }
  await globalState.safeRun(() async {
    if (targetProfile.type == ProfileType.custom) {
      final rulesAction = ref.read(loopRulesActionProvider.notifier);
      if (selected == _followRulesSentinel) {
        await rulesAction.unbindAppPolicy(targetProfile.id, appName);
      } else {
        await rulesAction.bindAppPolicy(
          targetProfile.id,
          appName: appName,
          target: selected,
        );
      }
      return;
    }
    await _saveNonCustomAppPolicy(
      ref,
      profileId: targetProfile.id,
      appName: appName,
      selected: selected,
    );
  }, title: 'update app policy');
}

class UsageAppPolicySection extends ConsumerWidget {
  const UsageAppPolicySection({
    super.key,
    required this.appName,
    required this.sum,
  });

  final String appName;
  final UsageSum sum;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!canBindAppPolicy(appName)) {
      return const SizedBox.shrink();
    }
    final profile = _targetProfileOf(ref);
    if (profile == null && !loopFocusedMode) {
      return const SizedBox.shrink();
    }
    final boundTarget = _boundTargetOf(ref, profile, appName);
    final defaultTarget = _defaultTargetOf(ref, profile);
    final mode = ref.watch(
      patchClashConfigProvider.select((state) => state.mode),
    );
    final observedKey = ref.watch(
      requestsProvider.select(
        (log) =>
            observedAppPolicyGroups(log, appName).join(_observedGroupSeparator),
      ),
    );
    final observedGroups = observedKey.isEmpty
        ? const <String>[]
        : observedKey.split(_observedGroupSeparator);
    final display = _resolvePolicyDisplay(
      context.appLocalizations,
      boundTarget: boundTarget,
      observedGroups: observedGroups,
      defaultTarget: defaultTarget,
      mode: mode,
      sum: sum,
    );
    return generateSection(
      items: [
        ListItem(
          leading: const GlyphIcon(AppGlyphs.split),
          title: Text(context.appLocalizations.proxyGroup),
          subtitle: display.subtitle == null ? null : Text(display.subtitle!),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Flexible(
                child: Text(
                  display.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.listTitleStyle.copyWith(
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const GlyphIcon(AppGlyphs.chevronForward),
            ],
          ),
          onTap: () => unawaited(
            _showAppPolicySheet(
              context,
              ref,
              appName: appName,
              initialProfile: profile,
            ),
          ),
        ),
      ],
    );
  }
}
