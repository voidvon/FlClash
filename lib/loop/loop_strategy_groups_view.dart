import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/loop/loop_workspace.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/custom/dialers.dart';
import 'package:fl_clash/views/profiles/custom/groups.dart';
import 'package:fl_clash/views/profiles/custom/rules.dart';
import 'package:fl_clash/views/profiles/preview.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Future<void> showLoopStrategyGroups(BuildContext context, WidgetRef ref) async {
  final profileId = await ref
      .read(loopWorkspaceActionProvider.notifier)
      .ensureWorkspace(activate: true);
  if (!context.mounted) {
    return;
  }
  await BaseNavigator.push<void>(
    context,
    LoopStrategyGroupsView(profileId: profileId),
  );
}

void showLoopStrategyGroupsSheet(BuildContext context, int profileId) {
  showNestedSheet<void>(
    context,
    builder: (_) => LoopStrategyGroupsView(profileId: profileId),
  );
}

Widget _overviewRow(
  BuildContext context, {
  required Glyph glyph,
  required String title,
  required Widget trailing,
  required VoidCallback onTap,
}) {
  return ListItem(
    leading: GlyphIcon(glyph),
    title: Text(title),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Flexible(
          child: DefaultTextStyle.merge(
            style: context.listTitleStyle.copyWith(
              color: context.colorScheme.onSurfaceVariant,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            child: trailing,
          ),
        ),
        const GlyphIcon(AppGlyphs.chevronForward),
      ],
    ),
    onTap: onTap,
  );
}

class LoopStrategyGroupsView extends ConsumerStatefulWidget {
  const LoopStrategyGroupsView({super.key, required this.profileId});

  final int profileId;

  @override
  ConsumerState<LoopStrategyGroupsView> createState() =>
      _LoopStrategyGroupsViewState();
}

class _LoopStrategyGroupsViewState
    extends ConsumerState<LoopStrategyGroupsView> {
  late final LoopWorkspaceAction _workspaceAction;
  late final _groups = CustomProxyGroupsSection(widget.profileId);
  var _loaded = false;
  List<Object?>? _loadedInputs;
  var _groupsDeleted = false;
  var _edited = false;

  @override
  void initState() {
    super.initState();
    _workspaceAction = ref.read(loopWorkspaceActionProvider.notifier);
    ref.listenManual(proxyGroupsProvider(widget.profileId), _onGroupsChanged);
  }

  void _onGroupsChanged(
    AsyncValue<List<ProxyGroup>>? previous,
    AsyncValue<List<ProxyGroup>> next,
  ) {
    final previousGroups = previous?.value;
    final nextGroups = next.value;
    if (previousGroups == null || nextGroups == null) {
      return;
    }
    final nextIds = {for (final group in nextGroups) group.id};
    final deletedIds = {
      for (final group in previousGroups)
        if (!nextIds.contains(group.id)) group.id,
    };
    if (deletedIds.isEmpty) {
      return;
    }
    final nextNames = {for (final group in nextGroups) group.name};
    final removedNames = {
      for (final group in previousGroups)
        if (deletedIds.contains(group.id) && !nextNames.contains(group.name))
          group.name,
    };
    _groupsDeleted = true;
    final profileId = widget.profileId;
    scheduleMicrotask(
      () => unawaited(
        _workspaceAction.cleanupDeletedGroups(
          profileId,
          deletedIds: deletedIds,
          removedNames: removedNames,
        ),
      ),
    );
  }

  List<Object?> get _inputs {
    final profileId = widget.profileId;
    return [
      ref.read(profileProvider(profileId)),
      ref.read(customProfileDataProvider(profileId)),
      ref.read(profileRulesProvider(profileId)).value,
    ];
  }

  Future<void> _handleSeedDefaults() async {
    final appLocalizations = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      message: TextSpan(text: appLocalizations.seedDefaultGroupsTip),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await ref
        .read(loopWorkspaceActionProvider.notifier)
        .seedDefaultGroups(widget.profileId);
  }

  void _handlePreview() {
    final profile = ref.read(profileProvider(widget.profileId));
    if (profile != null) {
      unawaited(
        pushNestedPage<void>(context, PreviewProfileView(profile: profile)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final profileId = widget.profileId;
    _loaded =
        _loaded ||
        (ref.watch(
              customProfileDataProvider(
                profileId,
              ).select((state) => state != null),
            ) &&
            !ref.watch(
              profileRulesProvider(
                profileId,
              ).select((state) => state.isLoading),
            ));
    if (_loaded) {
      _loadedInputs ??= _inputs;
    }
    return ProfileIdProvider(
      profileId: profileId,
      child: Scaffold(
        title: appLocalizations.manageStrategyGroups,
        titleMenuItems: [
          PopupMenuItem(
            glyph: AppGlyphs.customize,
            label: appLocalizations.seedDefaultGroups,
            onPressed: _handleSeedDefaults,
          ),
          PopupMenuItem(
            glyph: AppGlyphs.eye,
            label: appLocalizations.runtimeConfig,
            onPressed: _handlePreview,
          ),
        ],
        body: NullStatusSwitcher(
          isLoading: !_loaded,
          child: ScrollConfiguration(
            behavior: const ShowBarScrollBehavior(),
            child: ArrivalCacheExtentBuilder(
              builder: (cacheExtent) => CustomScrollView(
                scrollCacheExtent: cacheExtent,
                slivers: [
                  SliverSections(
                    bottom: 24,
                    slivers: [
                      SliverToBoxAdapter(
                        child: _StrategyOverview(profileId: profileId),
                      ),
                      NextFrame.sliver(child: _groups),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void deactivate() {
    _edited =
        _groupsDeleted ||
        (_loadedInputs != null &&
            !const DeepCollectionEquality().equals(_loadedInputs, _inputs));
    super.deactivate();
  }

  @override
  void dispose() {
    if (_edited) {
      final profileId = widget.profileId;
      scheduleMicrotask(() {
        unawaited(_workspaceAction.finishEditing(profileId));
      });
    }
    super.dispose();
  }
}

class _StrategyOverview extends ConsumerWidget {
  const _StrategyOverview({required this.profileId});

  final int profileId;

  Future<void> _selectDefaultStrategy(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final selected = await showNestedSheet<String>(
      context,
      builder: (context) => Consumer(
        builder: (_, ref, _) {
          final appLocalizations = context.appLocalizations;
          final groups =
              ref.watch(proxyGroupsProvider(profileId)).value ??
              const <ProxyGroup>[];
          final seen = <String>{};
          final options = [
            for (final group in groups)
              if (group.name.isNotEmpty && seen.add(group.name)) group.name,
            if (seen.add('DIRECT')) 'DIRECT',
          ];
          return SelectionSheet<String>(
            title: appLocalizations.defaultStrategy,
            sections: [SelectionSection(items: options)],
            labelBuilder: (item) => item,
            selectedOf: (ref) =>
                ref.watch(loopDefaultPolicyProvider(profileId)),
            onSelected: (item) => Navigator.of(context).pop(item),
          );
        },
      ),
    );
    if (selected == null) {
      return;
    }
    await ref
        .read(loopWorkspaceActionProvider.notifier)
        .setDefaultPolicy(profileId, selected);
  }

  Future<void> _syncSources(BuildContext context, WidgetRef ref) async {
    final appLocalizations = context.appLocalizations;
    await ref
        .read(loopWorkspaceActionProvider.notifier)
        .syncAllSources(profileId);
    if (context.mounted) {
      dialogs.showBanner(
        appLocalizations.syncAllSources,
        level: BannerLevel.success,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    ref.listen(customProfileDataProvider(profileId), (_, _) {});
    final defaultPolicy = ref.watch(loopDefaultPolicyProvider(profileId));
    final manualCount = ref.watch(
      customProxiesProvider.select((state) => state.value?.length ?? 0),
    );
    final subscriptionCount = ref.watch(
      loopSubscriptionsProvider.select((state) => state.length),
    );
    final dialerCount = ref.watch(
      customProfileDataProvider(profileId).select(
        (state) => state == null
            ? 0
            : state.dialers.keys.where(state.namedProxies.contains).length,
      ),
    );
    final ruleCount = ref.watch(
      profileRulesProvider(profileId).select((state) => state.value?.length),
    );
    final issueCounts = ref.watch(
      customProfileIssuesProvider(profileId).select(
        (state) => (
          proxyGroups: state.proxyGroups.length,
          rules: state.rules.length,
          dialers: state.dialers.length,
          dns: state.dns.length,
          ntp: state.ntp.length,
        ),
      ),
    );
    final issueCount =
        issueCounts.proxyGroups +
        issueCounts.rules +
        issueCounts.dialers +
        issueCounts.dns +
        issueCounts.ntp;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ErrorBanner(
          message: issueCount > 0
              ? appLocalizations.customIssuesSummary(issueCount)
              : null,
        ),
        generateSection(
          items: [
            _overviewRow(
              context,
              glyph: AppGlyphs.split,
              title: appLocalizations.defaultStrategy,
              trailing: Text(defaultPolicy ?? appLocalizations.none),
              onTap: () => unawaited(_selectDefaultStrategy(context, ref)),
            ),
            _overviewRow(
              context,
              glyph: AppGlyphs.sync,
              title: appLocalizations.syncAllSources,
              trailing: Text(
                appLocalizations.syncAllSourcesDesc(
                  manualCount,
                  subscriptionCount,
                ),
              ),
              onTap: () => unawaited(_syncSources(context, ref)),
            ),
            _overviewRow(
              context,
              glyph: AppGlyphs.link,
              title: appLocalizations.dialerProxy,
              trailing: _CountValue(
                count: dialerCount,
                issueCount: issueCounts.dialers,
              ),
              onTap: () => unawaited(
                pushNestedPage<void>(
                  context,
                  CustomProxyDialersView(profileId),
                ),
              ),
            ),
            _overviewRow(
              context,
              glyph: AppGlyphs.rules,
              title: appLocalizations.rule,
              trailing: _CountValue(
                count: ruleCount,
                issueCount: issueCounts.rules,
              ),
              onTap: () => unawaited(
                pushNestedPage<void>(context, CustomRulesView(profileId)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _CountValue extends StatelessWidget {
  const _CountValue({required this.count, this.issueCount = 0});

  final int? count;
  final int issueCount;

  @override
  Widget build(BuildContext context) {
    final value = count?.toString() ?? '';
    if (issueCount == 0) {
      return Text(value);
    }
    return Text(
      '$issueCount / $value',
      style: TextStyle(color: context.colorScheme.error),
    );
  }
}
