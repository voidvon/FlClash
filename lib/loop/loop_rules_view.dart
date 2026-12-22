import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/loop/loop_rule_editor.dart';
import 'package:fl_clash/loop/loop_rules.dart';
import 'package:fl_clash/loop/loop_rules_action.dart';
import 'package:fl_clash/loop/loop_workspace.dart';
import 'package:fl_clash/models/custom_profile_issues.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/editor.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/config/providers.dart';
import 'package:fl_clash/views/profiles/custom/rules.dart';
import 'package:fl_clash/views/profiles/preview.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class LoopRulesView extends ConsumerStatefulWidget {
  const LoopRulesView({super.key});

  @override
  ConsumerState<LoopRulesView> createState() => _LoopRulesViewState();
}

class _LoopRulesViewState extends ConsumerState<LoopRulesView> {
  final _providerSearchTexts = Expando<String>();
  final _ruleSearchTexts = Expando<String>();
  var _query = SearchQuery('');

  LoopRulesAction get _rulesAction =>
      ref.read(loopRulesActionProvider.notifier);

  @override
  void initState() {
    super.initState();
    if (ref.read(loopWorkspaceProfileProvider) == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ref.read(loopWorkspaceProfileProvider) == null) {
          unawaited(
            ref
                .read(loopWorkspaceActionProvider.notifier)
                .ensureWorkspace(activate: true, apply: false),
          );
        }
      });
    }
  }

  void _handleSearch(String query) =>
      setState(() => _query = SearchQuery(query));

  Map<int, String> _providerLabelsById() => {
    for (final item in ref.read(clashProvidersProvider).value ?? const [])
      item.id: item.label,
  };

  void _openRuleEditor(int workspaceId, [Rule? rule]) => unawaited(
    showLoopRuleEditor(context, ref, profileId: workspaceId, rule: rule),
  );

  Future<void> _handleQuickEdit(int workspaceId) async {
    final l10n = context.appLocalizations;
    final previous = ref.read(profileRulesProvider(workspaceId)).value;
    if (previous == null) return;
    await showQuickEdit(
      context,
      title: l10n.rule,
      content: encodeRuleList(previous),
      schema: EditorSchema.rules,
      invalidMessage: l10n.ruleListInvalid,
      apply: (content) async {
        final rules = <Rule>[];
        try {
          final decoded = await decodeRuleList(content, previous: previous);
          if (!mounted) throw const QuickEditCancelled();
          for (final (:line, :rule) in decoded) {
            if (rule.ruleAction == RuleAction.SUB_RULE) continue;
            final error = validateLoopRule(context, rule);
            if (error != null) {
              throw MessageException(l10n.lineIssueTip(line, error));
            }
            rules.add(rule);
          }
        } on RuleLineException catch (error) {
          throw MessageException(
            l10n.lineIssueTip(error.line, l10n.ruleTextInvalid),
          );
        }
        await _rulesAction.replaceRules(workspaceId, rules);
      },
    );
  }

  Future<void> _handleManageRules(int workspaceId) async {
    await BaseNavigator.push<void>(context, CustomRulesView(workspaceId));
    if (!mounted) return;
    await ref
        .read(loopWorkspaceActionProvider.notifier)
        .finishEditing(workspaceId);
  }

  Future<void> _handleManageRuleSets() async {
    final previous = _providerLabelsById();
    await BaseNavigator.push<void>(context, const ClashProvidersView());
    if (!mounted) return;
    final current = _providerLabelsById();
    final labels = current.values.toSet();
    final removed = {
      for (final MapEntry(:key, :value) in previous.entries)
        if (!current.containsKey(key) && !labels.contains(value)) value,
    };
    if (removed.isNotEmpty) {
      await _rulesAction.cleanupRemovedRuleProviders(removed);
    }
  }

  Future<void> _handleResetDefaultRules(int workspaceId) async {
    final l10n = context.appLocalizations;
    final ok = await confirmLoopDestructive(
      l10n.resetDefaultRulesTip,
      l10n.resetDefaultRules,
    );
    if (ok && mounted) {
      await _rulesAction.resetDefaultRules(workspaceId);
    }
  }

  Future<void> _handleDeleteRule(int workspaceId, Rule rule) async {
    final l10n = context.appLocalizations;
    final ok = await confirmLoopDestructive(
      l10n.deleteTip(l10n.rule),
      l10n.delete,
    );
    if (ok && mounted) {
      await _rulesAction.deleteRules(workspaceId, {rule.id});
    }
  }

  PopupMenu _buildAddMenu(int workspaceId) {
    final l10n = context.appLocalizations;
    return PopupMenu(
      items: [
        PopupMenuItem(
          glyph: AppGlyphs.add,
          label: l10n.addRule,
          onPressed: () => _openRuleEditor(workspaceId),
        ),
        PopupMenuItem(
          glyph: AppGlyphs.rulePresets,
          label: l10n.quickActions,
          onPressed: () => unawaited(
            showNestedSheet<void>(
              context,
              builder: (_) => RulePresetSheet(
                onAdd: (rules) =>
                    unawaited(_rulesAction.insertRules(workspaceId, rules)),
              ),
            ),
          ),
        ),
        PopupMenuItem(
          section: const PopupMenuSection(),
          glyph: AppGlyphs.cloudDownload,
          label: l10n.importUrl,
          onPressed: () => unawaited(
            importLoopRuleSetFromUrl(context, ref, profileId: workspaceId),
          ),
        ),
        PopupMenuItem(
          glyph: AppGlyphs.importFile,
          label: l10n.importFile,
          onPressed: () => unawaited(
            importLoopRuleSetFromFile(context, ref, profileId: workspaceId),
          ),
        ),
        PopupMenuItem(
          glyph: AppGlyphs.compose,
          label: l10n.startFromScratch,
          onPressed: () => openLoopRuleSetEditor(context, ref),
        ),
      ],
    );
  }

  List<PopupMenuItem> _buildMenuItems(Profile? workspace) {
    if (workspace == null) return const [];
    final l10n = context.appLocalizations;
    final id = workspace.id;
    return [
      PopupMenuItem(
        glyph: AppGlyphs.code,
        label: l10n.quickEdit,
        onPressed: () => unawaited(_handleQuickEdit(id)),
      ),
      PopupMenuItem(
        glyph: AppGlyphs.sort,
        label: l10n.manageRules,
        onPressed: () => unawaited(_handleManageRules(id)),
      ),
      PopupMenuItem(
        glyph: AppGlyphs.resources,
        label: l10n.manageRuleSets,
        onPressed: () => unawaited(_handleManageRuleSets()),
      ),
      PopupMenuItem(
        glyph: AppGlyphs.reset,
        label: l10n.resetDefaultRules,
        onPressed: () => unawaited(_handleResetDefaultRules(id)),
      ),
      PopupMenuItem(
        glyph: AppGlyphs.eye,
        label: l10n.runtimeConfig,
        onPressed: () => unawaited(
          BaseNavigator.push<void>(
            context,
            PreviewProfileView(profile: workspace),
          ),
        ),
      ),
    ];
  }

  List<PopupMenuItem> _ruleMenuItems(int id, int index, int total, Rule rule) {
    final l10n = context.appLocalizations;
    return [
      PopupMenuItem(
        glyph: AppGlyphs.edit,
        label: l10n.edit,
        onPressed: () => _openRuleEditor(id, rule),
      ),
      if (_query.isEmpty && index > 0)
        PopupMenuItem(
          glyph: AppGlyphs.arrowUp,
          label: l10n.moveUp,
          onPressed: () =>
              unawaited(_rulesAction.moveRule(id, index, index - 1)),
        ),
      if (_query.isEmpty && index + 1 < total)
        PopupMenuItem(
          glyph: AppGlyphs.arrowDown,
          label: l10n.moveDown,
          onPressed: () =>
              unawaited(_rulesAction.moveRule(id, index, index + 1)),
        ),
      PopupMenuItem(
        glyph: AppGlyphs.copy,
        label: l10n.copy,
        onPressed: () => unawaited(_rulesAction.duplicateRule(id, rule.id)),
      ),
      PopupMenuItem(
        danger: true,
        glyph: AppGlyphs.delete,
        label: l10n.delete,
        onPressed: () => unawaited(_handleDeleteRule(id, rule)),
      ),
    ];
  }

  Widget _buildOverviewSliver(int workspaceId, String? defaultPolicy) {
    final l10n = context.appLocalizations;
    return SliverToBoxAdapter(
      child: generateSection(
        items: [
          ListItem(
            leading: const GlyphIcon(AppGlyphs.split),
            title: Text(l10n.defaultStrategy),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Flexible(
                  child: Text(
                    defaultPolicy ?? l10n.none,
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
              showLoopDefaultPolicySheet(context, ref, profileId: workspaceId),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProvidersSliver(
    int workspaceId,
    List<ClashProvider> visibleProviders,
    List<Rule> rules,
  ) {
    final l10n = context.appLocalizations;
    void importUrl() => unawaited(
      importLoopRuleSetFromUrl(context, ref, profileId: workspaceId),
    );
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListHeader(
            title: l10n.ruleProviders,
            actions: [
              IconButtonData(
                glyph: AppGlyphs.cloudDownload,
                tooltip: l10n.importUrl,
                onPressed: importUrl,
              ),
            ],
          ),
        ),
        if (visibleProviders.isEmpty)
          SliverToBoxAdapter(
            child: ItemPositionProvider(
              position: ItemPosition.get(0, 1),
              child: DecorationListItem(
                leading: const GlyphIcon(AppGlyphs.cloudDownload),
                title: Text(l10n.importUrl),
                trailing: const GlyphIcon(AppGlyphs.chevronForward),
                onPressed: importUrl,
              ),
            ),
          )
        else
          SliverPrismList(
            itemCount: visibleProviders.length,
            itemBuilder: (_, index) {
              final provider = visibleProviders[index];
              return ItemPositionProvider(
                position: ItemPosition.get(index, visibleProviders.length),
                child: _RuleProviderItem(
                  provider: provider,
                  rules: rules,
                  onBind: () => unawaited(
                    showLoopRuleSetBindSheet(
                      context,
                      ref,
                      profileId: workspaceId,
                      providerName: provider.label,
                    ),
                  ),
                  onSync: () => unawaited(
                    globalState.loadingRun(
                      () => ref
                          .read(clashProvidersActionProvider.notifier)
                          .refreshProvider(provider),
                      title: provider.label,
                      tag: LoadingTag.ruleProviders,
                    ),
                  ),
                  onEdit: () => openLoopRuleSetEditor(context, ref, provider),
                  onPreview: () =>
                      openLoopRuleSetPreview(context, ref, provider),
                  onDelete: () =>
                      unawaited(deleteLoopRuleSet(context, ref, provider)),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildRulesSliver(
    int workspaceId,
    int totalRules,
    List<(int, Rule)> visibleRules,
    CustomProfileData? profileData,
    List<String> meshOutbounds,
  ) {
    final l10n = context.appLocalizations;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListHeader(
            title: l10n.rule,
            actions: [
              IconButtonData(
                glyph: AppGlyphs.addCircle,
                tooltip: l10n.addRule,
                onPressed: () => _openRuleEditor(workspaceId),
              ),
            ],
          ),
        ),
        if (visibleRules.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: NullStatus(
                illustration: NullStatusIllustration.rules,
                label: l10n.ruleEmpty,
              ),
            ),
          )
        else
          SliverPrismList(
            itemCount: visibleRules.length,
            itemBuilder: (_, index) {
              final (actualIndex, rule) = visibleRules[index];
              final position = ItemPosition.get(index, visibleRules.length);
              return MemoBuilder(
                key: ValueKey('loop-rule-${rule.id}'),
                inputs: [
                  rule,
                  position,
                  actualIndex,
                  totalRules,
                  _query.isEmpty,
                  profileData,
                  meshOutbounds,
                  l10n,
                ],
                builder: (_) => ItemPositionProvider(
                  position: position,
                  child: ContextMenuRegion(
                    menuItems: _ruleMenuItems(
                      workspaceId,
                      actualIndex,
                      totalRules,
                      rule,
                    ),
                    child: RuleItem(
                      rule: rule,
                      meshOutbounds: meshOutbounds,
                      invalidMessageOf: (target) {
                        if (profileData == null) return null;
                        final issues = customRuleIssues(target, profileData);
                        return issues.isEmpty
                            ? null
                            : issues.getMessage(context);
                      },
                      onEdit: (target) => _openRuleEditor(workspaceId, target),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildBody(Profile? workspace) {
    if (workspace == null) {
      return const NullStatusSwitcher(isLoading: true, child: SizedBox());
    }
    final l10n = context.appLocalizations;
    final id = workspace.id;
    final rulesAsync = ref.watch(profileRulesProvider(id));
    final providers = ref.watch(clashProvidersProvider).value ?? const [];
    final rules = rulesAsync.value ?? const <Rule>[];
    final issueCount = ref.watch(
      customProfileIssuesProvider(id).select((s) => s.rules.length),
    );
    final visibleProviders = providers
        .whereMatches(
          _query,
          (p) => [
            p.label,
            p.url,
            p.behavior.name,
            boundRuleSetTargetOf(rules, p.label) ?? '',
          ],
          texts: _providerSearchTexts,
        )
        .toList();
    final visibleRules = [
      for (final (i, rule) in rules.indexed)
        if (_query.isEmpty ||
            [rule]
                .whereMatches(
                  _query,
                  (r) => r.searchFields,
                  texts: _ruleSearchTexts,
                )
                .isNotEmpty)
          (i, rule),
    ];
    if (_query.isNotEmpty && visibleProviders.isEmpty && visibleRules.isEmpty) {
      return NullStatus(
        illustration: NullStatusIllustration.rules,
        label: l10n.ruleEmpty,
      );
    }
    return NullStatusSwitcher(
      isLoading: rulesAsync.isLoading && !rulesAsync.hasValue,
      child: Builder(
        builder: (context) => ArrivalCacheExtentBuilder(
          builder: (cacheExtent) => CustomScrollView(
            scrollCacheExtent: cacheExtent,
            slivers: [
              SliverSections(
                bottom: 24,
                slivers: [
                  if (issueCount > 0)
                    SliverToBoxAdapter(
                      child: ErrorBanner(
                        message: l10n.customIssuesSummary(issueCount),
                      ),
                    ),
                  if (_query.isEmpty)
                    _buildOverviewSliver(
                      id,
                      ref.watch(loopDefaultPolicyProvider(id)),
                    ),
                  if (visibleProviders.isNotEmpty || _query.isEmpty)
                    _buildProvidersSliver(id, visibleProviders, rules),
                  if (visibleRules.isNotEmpty || _query.isEmpty)
                    _buildRulesSliver(
                      id,
                      rules.length,
                      visibleRules,
                      ref.watch(customProfileDataProvider(id)),
                      ref.watch(meshOutboundsProvider),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final workspace = ref.watch(loopWorkspaceProfileProvider);
    final providers = ref.watch(clashProvidersProvider).value ?? const [];
    final isMobile =
        getViewMode(MediaQuery.sizeOf(context).width) == ViewMode.mobile;
    return Scaffold(
      title: l10n.rule,
      isLoading: ref.watch(loadingProvider(LoadingTag.ruleProviders)),
      searchState: AppBarSearchState(onSearch: _handleSearch),
      iconActions: [
        if (providers.any((item) => item.isRemote))
          IconButtonData(
            glyph: AppGlyphs.sync,
            tooltip: l10n.sync,
            onPressed: () => unawaited(syncAllLoopRuleSets(ref, providers)),
          ),
      ],
      actions: [
        if (workspace != null)
          PopupAnchor(
            targetBuilder: (open) => IconButton(
              tooltip: l10n.add,
              onPressed: open,
              icon: GlyphIcon(isMobile ? AppGlyphs.add : AppGlyphs.addCircle),
            ),
            popupBuilder: (_) => _buildAddMenu(workspace.id),
          ),
      ],
      menuItems: _buildMenuItems(workspace),
      body: _buildBody(workspace),
    );
  }
}

class _RuleProviderItem extends StatelessWidget {
  const _RuleProviderItem({
    required this.provider,
    required this.rules,
    required this.onBind,
    required this.onSync,
    required this.onEdit,
    required this.onPreview,
    required this.onDelete,
  });

  final ClashProvider provider;
  final List<Rule> rules;
  final VoidCallback onBind;
  final VoidCallback onSync;
  final VoidCallback onEdit;
  final VoidCallback onPreview;
  final VoidCallback onDelete;

  String _subtitle(BuildContext context) {
    final l10n = context.appLocalizations;
    final source = provider.isRemote ? l10n.remote : l10n.local;
    final bindCount = ruleSetBindingCountOf(rules, provider.label);
    if (bindCount == 0) return '$source · ${l10n.unbound}';
    final target = boundRuleSetTargetOf(rules, provider.label);
    return target != null
        ? '$source · → $target'
        : '$source · ${l10n.rulesCount(bindCount, bindCount)}';
  }

  List<PopupMenuItem> _menuItems(BuildContext context) {
    final l10n = context.appLocalizations;
    final isLocalText = !provider.isRemote && provider.isTextContent;
    return [
      PopupMenuItem(
        glyph: AppGlyphs.split,
        label: l10n.bind,
        onPressed: onBind,
      ),
      if (provider.isRemote)
        PopupMenuItem(
          glyph: AppGlyphs.sync,
          label: l10n.sync,
          onPressed: onSync,
        ),
      isLocalText
          ? PopupMenuItem(
              glyph: AppGlyphs.compose,
              label: l10n.edit,
              onPressed: onEdit,
            )
          : PopupMenuItem(
              glyph: AppGlyphs.eye,
              label: l10n.preview,
              onPressed: onPreview,
            ),
      PopupMenuItem(
        danger: true,
        glyph: AppGlyphs.delete,
        label: l10n.delete,
        onPressed: onDelete,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ContextMenuRegion(
      menuBuilder: _menuItems,
      child: DecorationListItem(
        onPressed: onBind,
        title: ChipTitle(title: provider.label, chip: provider.behavior.name),
        subtitle: Text(
          _subtitle(context),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const GlyphIcon(AppGlyphs.chevronForward),
      ),
    );
  }
}
