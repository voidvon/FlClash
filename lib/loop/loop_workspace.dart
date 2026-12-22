import 'package:fl_clash/common/indexing.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/loop/loop_defaults.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/providers/tailnet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final loopWorkspaceProfileProvider = Provider<Profile?>((ref) {
  final current = ref.watch(currentProfileProvider);
  if (current != null && current.type == ProfileType.custom) {
    return current;
  }
  final profiles = ref.watch(profilesProvider);
  for (final profile in profiles) {
    if (profile.type == ProfileType.custom) {
      return profile;
    }
  }
  return null;
});

final loopSubscriptionsProvider = Provider<List<Profile>>((ref) {
  final profiles = ref.watch(profilesProvider);
  return [
    for (final profile in profiles)
      if (profile.type != ProfileType.custom) profile,
  ];
});

final loopDefaultPolicyProvider = Provider.family<String?, int>((
  ref,
  profileId,
) {
  final rules = ref.watch(profileRulesProvider(profileId)).value;
  if (rules == null) {
    return null;
  }
  return defaultPolicyTargetOf(rules);
});

final loopWorkspaceActionProvider = NotifierProvider<LoopWorkspaceAction, void>(
  LoopWorkspaceAction.new,
);

bool _sameList<T>(List<T> a, List<T> b) {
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

bool _sameMap<K, V>(Map<K, V> a, Map<K, V> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (final MapEntry(:key, :value) in a.entries) {
    if (!b.containsKey(key) || b[key] != value) {
      return false;
    }
  }
  return true;
}

List<ProxyGroup> _syncBootstrapPool(
  List<ProxyGroup> groups, {
  required List<String> manualProxies,
  required List<String> providers,
}) {
  final pool = findLoopPoolGroup(groups);
  if (pool == null ||
      !isBootstrapOnlyPoolGroup(pool) ||
      (manualProxies.isEmpty && providers.isEmpty)) {
    return groups;
  }
  final updatedPool = syncPoolGroupMembers(
    pool,
    allManualProxies: manualProxies,
    allProviders: providers,
    includeAllExisting: true,
  );
  if (updatedPool == pool) {
    return groups;
  }
  return [
    for (final group in groups) group.id == pool.id ? updatedPool : group,
  ];
}

class LoopWorkspaceAction extends Notifier<void> {
  Future<int>? _ensuring;
  Future<void> _queue = Future<void>.value();

  @override
  void build() {}

  Future<T> _enqueue<T>(Future<T> Function() task) {
    final run = _queue.then((_) => task());
    _queue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<T> runSerialized<T>(Future<T> Function() task) => _enqueue(task);

  void applyWorkspace(int profileId) => _touchAndApply(profileId);

  Set<String> _extraBaseTargets() => ref.read(meshOutboundsProvider).toSet();

  void _activateIfNeeded(int profileId) {
    final current = ref.read(currentProfileProvider);
    if (current == null || current.type != ProfileType.custom) {
      ref.read(currentProfileIdProvider.notifier).value = profileId;
    }
  }

  Future<List<String>> _readManualProxyNames() async {
    if (ref.read(customProxiesProvider.exists)) {
      final loaded = ref.read(customProxiesProvider).value;
      if (loaded != null) {
        return [for (final proxy in loaded) proxy.name];
      }
    }
    final proxies = await database.customProxiesDao.query().get();
    return [for (final proxy in proxies) proxy.name];
  }

  List<String> _readProviderLabels() => [
    for (final profile in ref.read(loopSubscriptionsProvider))
      profile.realLabel,
  ];

  List<ProxyGroup> _keyedGroups(int profileId, List<ProxyGroup> groups) {
    final orders = indexing.generateNKeys(groups.length);
    return [
      for (final (index, group) in groups.indexed)
        group.copyWith(profileId: profileId, order: orders[index]),
    ];
  }

  Future<void> _writeGroups(int profileId, List<ProxyGroup> groups) {
    final keyed = _keyedGroups(profileId, groups);
    return database.batch(
      (b) => database.proxyGroupsDao.setProfileGroupsWithBatch(
        profileId,
        b,
        keyed,
      ),
    );
  }

  Future<void> _writeRules(int profileId, List<Rule> rules) {
    return database.batch(
      (b) => database.rulesDao.setProfileRulesWithBatch(profileId, b, rules),
    );
  }

  void _touchAndApply(int profileId) {
    ref.read(profilesActionProvider.notifier).touchProfile(profileId);
    ref.read(setupActionProvider.notifier).autoApplyProfile();
  }

  Future<int> ensureWorkspace({bool activate = true, bool apply = true}) async {
    final inFlight = _ensuring;
    if (inFlight != null) {
      final id = await inFlight;
      if (activate) {
        _activateIfNeeded(id);
      }
      return id;
    }
    final future = _ensureWorkspace(activate: activate, apply: apply);
    _ensuring = future;
    try {
      return await future;
    } finally {
      if (identical(_ensuring, future)) {
        _ensuring = null;
      }
    }
  }

  Future<int> _ensureWorkspace({
    required bool activate,
    required bool apply,
  }) async {
    final existing = ref.read(loopWorkspaceProfileProvider);
    if (existing != null) {
      if (activate) {
        _activateIfNeeded(existing.id);
      }
      final repaired = await _ensureWorkspaceDefaults(existing);
      if (repaired && apply) {
        _touchAndApply(existing.id);
      }
      return existing.id;
    }
    final manualProxies = await _readManualProxyNames();
    final afterRead = ref.read(loopWorkspaceProfileProvider);
    if (afterRead != null) {
      if (activate) {
        _activateIfNeeded(afterRead.id);
      }
      final repaired = await _ensureWorkspaceDefaults(afterRead);
      if (repaired && apply) {
        _touchAndApply(afterRead.id);
      }
      return afterRead.id;
    }
    final providers = _readProviderLabels();
    final profile = ref
        .read(profilesProvider.notifier)
        .labeled(Profile.custom(label: loopWorkspaceLabel));
    final groups = _keyedGroups(
      profile.id,
      buildLoopDefaultGroups(
        manualProxies: manualProxies,
        providers: providers,
      ),
    );
    final rules = buildLoopDefaultRules();
    await database.transaction(() async {
      await database.profiles.put(profile.toCompanion());
      await database.batch((b) {
        database.proxyGroupsDao.setProfileGroupsWithBatch(
          profile.id,
          b,
          groups,
        );
        database.rulesDao.setProfileRulesWithBatch(profile.id, b, rules);
      });
    });
    ref.read(profilesProvider.notifier).put(profile);
    if (activate || ref.read(currentProfileIdProvider) == null) {
      ref.read(currentProfileIdProvider.notifier).value = profile.id;
    }
    if (apply) {
      ref.read(setupActionProvider.notifier).autoApplyProfile();
    }
    return profile.id;
  }

  Future<bool> _reconcileWorkspaceInDb(
    int profileId, {
    Set<int> deletedGroupIds = const {},
    Set<String> removedProxies = const {},
    Set<String> removedProviders = const {},
    Set<String> removedNames = const {},
    Set<String> removedRuleProviders = const {},
    bool pruneMissingProviders = false,
    bool syncBootstrapPool = false,
    bool upgradeLegacyDirectRules = false,
  }) async {
    final loadedManualProxies = await _readManualProxyNames();
    final manualProxies = removedProxies.isEmpty
        ? loadedManualProxies
        : [
            for (final name in loadedManualProxies)
              if (!removedProxies.contains(name)) name,
          ];
    final providers = _readProviderLabels();
    final extraBaseTargets = _extraBaseTargets();
    final profile = ref.read(profilesProvider).getProfile(profileId);
    late Map<String, String> nextSelectedMap;
    var dbChanged = false;
    await database.transaction(() async {
      if (deletedGroupIds.isNotEmpty) {
        await database.proxyGroupsDao.delAll(deletedGroupIds);
      }
      final groups = await database.proxyGroupsDao.query(profileId).get();
      final rules = await database.rulesDao.queryProfileRules(profileId).get();
      final dialerRows = await database.proxyDialersDao.query(profileId).get();
      final dialers = {for (final row in dialerRows) row.proxyId: row.target};
      var baseGroups = syncBootstrapPool
          ? _syncBootstrapPool(
              groups,
              manualProxies: manualProxies,
              providers: providers,
            )
          : groups;
      if (removedProviders.isNotEmpty) {
        baseGroups = pruneRemovedSources(
          baseGroups,
          removedProviders: removedProviders,
        );
      }
      final reconciled = reconcileLoopWorkspaceReferences(
        groups: baseGroups,
        rules: rules,
        dialers: dialers,
        selectedMap: profile?.selectedMap ?? const {},
        manualProxies: manualProxies,
        providers: providers,
        extraBaseTargets: extraBaseTargets,
        removedNames: removedNames,
        removedRuleProviders: removedRuleProviders,
        pruneMissingProviders: pruneMissingProviders,
      );
      final candidateRules = groups.isNotEmpty && reconciled.rules.isEmpty
          ? withDefaultPolicyTarget(
              const [],
              findLoopPoolGroup(reconciled.groups)?.name ??
                  loopDefaultPolicyName,
            )
          : reconciled.rules;
      final nextRules =
          upgradeLegacyDirectRules &&
              needsLoopDirectRulesUpgrade(candidateRules)
          ? upgradeLoopDirectRules(candidateRules)
          : candidateRules;
      nextSelectedMap = reconciled.selectedMap;
      final groupsChanged = !_sameList(groups, reconciled.groups);
      final rulesChanged = !_sameList(rules, nextRules);
      final dialersChanged = !_sameMap(dialers, reconciled.dialers);
      if (!groupsChanged && !rulesChanged && !dialersChanged) {
        return;
      }
      dbChanged = true;
      final keyedGroups = groupsChanged
          ? _keyedGroups(profileId, reconciled.groups)
          : null;
      await database.batch((b) {
        if (keyedGroups != null) {
          database.proxyGroupsDao.setProfileGroupsWithBatch(
            profileId,
            b,
            keyedGroups,
          );
        }
        if (rulesChanged) {
          database.rulesDao.setProfileRulesWithBatch(profileId, b, nextRules);
        }
        if (dialersChanged) {
          database.proxyDialersDao.setProfileDialersWithBatch(
            profileId,
            b,
            reconciled.dialers,
          );
        }
      });
    });
    final selectedMapChanged =
        profile != null && !_sameMap(profile.selectedMap, nextSelectedMap);
    if (selectedMapChanged) {
      ref
          .read(profilesProvider.notifier)
          .put(profile.copyWith(selectedMap: nextSelectedMap));
    }
    return dbChanged || selectedMapChanged;
  }

  Future<bool> _ensureWorkspaceDefaults(Profile workspace) async {
    final groups = await database.proxyGroupsDao.query(workspace.id).get();
    if (groups.isEmpty) {
      final rules = await database.rulesDao
          .queryProfileRules(workspace.id)
          .get();
      final manualProxies = await _readManualProxyNames();
      final providers = _readProviderLabels();
      final nextGroups = _keyedGroups(
        workspace.id,
        buildLoopDefaultGroups(
          manualProxies: manualProxies,
          providers: providers,
        ),
      );
      final nextRules = rules.isEmpty
          ? buildLoopDefaultRules()
          : mergeMissingLoopDefaults(
              existingGroups: nextGroups,
              existingRules: rules,
            ).rules;
      final writeRules = !_sameList(rules, nextRules);
      await database.transaction(() async {
        await database.profiles.put(workspace.toCompanion());
        await database.batch((b) {
          database.proxyGroupsDao.setProfileGroupsWithBatch(
            workspace.id,
            b,
            nextGroups,
          );
          if (writeRules) {
            database.rulesDao.setProfileRulesWithBatch(
              workspace.id,
              b,
              nextRules,
            );
          }
        });
      });
      return true;
    }
    return _enqueue(
      () => _reconcileWorkspaceInDb(
        workspace.id,
        syncBootstrapPool: true,
        upgradeLegacyDirectRules: true,
      ),
    );
  }

  Future<void> _syncPool(
    int profileId, {
    bool includeAllExisting = false,
    Set<String> addedProxies = const {},
    Set<String> addedProviders = const {},
  }) async {
    final manualProxies = await _readManualProxyNames();
    final providers = _readProviderLabels();
    final groups = await database.proxyGroupsDao.query(profileId).get();
    final pool = findLoopPoolGroup(groups);
    if (pool == null) {
      return;
    }
    final updatedPool = syncPoolGroupMembers(
      pool,
      allManualProxies: manualProxies,
      allProviders: providers,
      includeAllExisting: includeAllExisting,
      addedProxies: addedProxies,
      addedProviders: addedProviders,
    );
    if (updatedPool == pool) {
      return;
    }
    final nextGroups = [
      for (final group in groups) group.id == pool.id ? updatedPool : group,
    ];
    await _writeGroups(profileId, nextGroups);
    _touchAndApply(profileId);
  }

  Future<void> syncAllSources(int profileId) =>
      _syncPool(profileId, includeAllExisting: true);

  Future<void> syncAddedSources({
    Iterable<String> proxies = const [],
    Iterable<String> providers = const [],
  }) async {
    final profileId = await ensureWorkspace(activate: true);
    await _syncPool(
      profileId,
      addedProxies: proxies.toSet(),
      addedProviders: providers.toSet(),
    );
  }

  Future<void> cleanupDeletedGroups(
    int profileId, {
    required Set<int> deletedIds,
    required Set<String> removedNames,
  }) => _enqueue(
    () => _reconcileWorkspaceInDb(
      profileId,
      deletedGroupIds: deletedIds,
      removedNames: removedNames,
    ),
  );

  Future<void> finishEditing(int profileId) => _enqueue(() async {
    await _reconcileWorkspaceInDb(profileId);
    _touchAndApply(profileId);
  });

  Future<void> cleanupRemovedSources({
    Iterable<String> proxies = const [],
    Iterable<String> providers = const [],
  }) async {
    final removedProxies = proxies.toSet();
    final removedProviders = providers.toSet();
    if (removedProxies.isEmpty && removedProviders.isEmpty) {
      return;
    }
    final workspace = ref.read(loopWorkspaceProfileProvider);
    if (workspace == null) {
      return;
    }
    await _enqueue(() async {
      final changed = await _reconcileWorkspaceInDb(
        workspace.id,
        removedProxies: removedProxies,
        removedProviders: removedProviders,
        removedNames: removedProxies,
      );
      if (changed) {
        _touchAndApply(workspace.id);
      }
    });
  }

  Future<void> cleanupRemovedRuleProviders(Iterable<String> labels) async {
    final removed = {
      for (final label in labels)
        if (label.isNotEmpty) label,
    };
    if (removed.isEmpty) {
      return;
    }
    final workspace = ref.read(loopWorkspaceProfileProvider);
    if (workspace == null) {
      return;
    }
    await _enqueue(() async {
      final changed = await _reconcileWorkspaceInDb(
        workspace.id,
        removedRuleProviders: removed,
      );
      if (changed) {
        _touchAndApply(workspace.id);
      }
    });
  }

  Future<void> setDefaultPolicy(int profileId, String target) async {
    final rules = await database.rulesDao.queryProfileRules(profileId).get();
    final nextRules = withDefaultPolicyTarget(rules, target);
    if (_sameList(rules, nextRules)) {
      return;
    }
    await _writeRules(profileId, nextRules);
    _touchAndApply(profileId);
  }

  Future<void> seedDefaultGroups(int profileId) async {
    final manualProxies = await _readManualProxyNames();
    final providers = _readProviderLabels();
    final groups = await database.proxyGroupsDao.query(profileId).get();
    final rules = await database.rulesDao.queryProfileRules(profileId).get();
    final merged = mergeMissingLoopDefaults(
      existingGroups: groups,
      existingRules: rules,
      manualProxies: manualProxies,
      providers: providers,
    );
    final groupsChanged = !_sameList(groups, merged.groups);
    final nextRules = rules.isEmpty ? buildLoopDefaultRules() : merged.rules;
    final rulesChanged = !_sameList(rules, nextRules);
    if (!groupsChanged && !rulesChanged) {
      return;
    }
    final keyedGroups = groupsChanged
        ? _keyedGroups(profileId, merged.groups)
        : null;
    await database.batch((b) {
      if (keyedGroups != null) {
        database.proxyGroupsDao.setProfileGroupsWithBatch(
          profileId,
          b,
          keyedGroups,
        );
      }
      if (rulesChanged) {
        database.rulesDao.setProfileRulesWithBatch(profileId, b, nextRules);
      }
    });
    _touchAndApply(profileId);
  }
}
