import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/loop/loop_workspace.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/scan.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/custom/custom_proxies.dart';
import 'package:fl_clash/views/profiles/custom/custom_proxy_edit.dart';
import 'package:fl_clash/views/profiles/custom/dialers.dart';
import 'package:fl_clash/views/profiles/edit.dart';
import 'package:fl_clash/views/profiles/preview.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class LoopNodesView extends ConsumerStatefulWidget {
  const LoopNodesView({super.key});

  @override
  ConsumerState<LoopNodesView> createState() => _LoopNodesViewState();
}

class _LoopNodesViewState extends ConsumerState<LoopNodesView> {
  final _subscriptionSearchTexts = Expando<String>();
  final _proxySearchTexts = Expando<String>();
  var _query = SearchQuery('');

  void _handleSearch(String query) {
    setState(() {
      _query = SearchQuery(query);
    });
  }

  Set<int> _subscriptionIds() => {
    for (final profile in ref.read(loopSubscriptionsProvider)) profile.id,
  };

  Map<int, String> _manualProxiesById() => {
    for (final proxy
        in ref.read(customProxiesProvider).value ?? const <CustomProxy>[])
      if (proxy.name.isNotEmpty) proxy.id: proxy.name,
  };

  Future<void> _syncNewSubscriptions(Set<int> previousIds) async {
    final addedLabels = [
      for (final profile in ref.read(loopSubscriptionsProvider))
        if (!previousIds.contains(profile.id)) profile.realLabel,
    ];
    if (addedLabels.isEmpty) {
      return;
    }
    await ref
        .read(loopWorkspaceActionProvider.notifier)
        .syncAddedSources(providers: addedLabels);
  }

  Future<void> _syncManualNodeChanges(Map<int, String> previousById) async {
    final currentById = _manualProxiesById();
    final previousNames = previousById.values.toSet();
    final currentNames = currentById.values.toSet();
    final addedNames = currentNames.difference(previousNames);
    final removedNames = {
      for (final MapEntry(:key, :value) in previousById.entries)
        if (!currentById.containsKey(key) && !currentNames.contains(value))
          value,
    };
    final workspaceAction = ref.read(loopWorkspaceActionProvider.notifier);
    if (removedNames.isNotEmpty) {
      await workspaceAction.cleanupRemovedSources(proxies: removedNames);
    }
    if (addedNames.isNotEmpty) {
      await workspaceAction.syncAddedSources(proxies: addedNames);
    }
  }

  Future<void> _updateSubscriptions() =>
      ref.read(profilesActionProvider.notifier).updateProfiles();

  Future<void> _openDialers() async {
    final workspaceId = await ref
        .read(loopWorkspaceActionProvider.notifier)
        .ensureWorkspace(activate: true);
    if (!mounted) {
      return;
    }
    final dialersSub = ref.listenManual(
      proxyDialersProvider(workspaceId),
      (_, _) {},
    );
    try {
      await ref.read(proxyDialersProvider(workspaceId).future);
      if (!mounted) {
        return;
      }
      final before = Map<int, String>.of(
        ref.read(proxyDialersProvider(workspaceId)).value ?? const {},
      );
      await BaseNavigator.push<void>(
        context,
        CustomProxyDialersView(workspaceId),
      );
      if (!mounted) {
        return;
      }
      final after =
          ref.read(proxyDialersProvider(workspaceId)).value ?? const {};
      if (!const MapEquality<int, String>().equals(before, after)) {
        ref
            .read(loopWorkspaceActionProvider.notifier)
            .applyWorkspace(workspaceId);
      }
    } finally {
      dialersSub.close();
    }
  }

  Future<void> _selectDialerForNode(CustomProxy proxy) async {
    final workspaceId = await ref
        .read(loopWorkspaceActionProvider.notifier)
        .ensureWorkspace(activate: true);
    if (!mounted) {
      return;
    }
    final dialersSub = ref.listenManual(
      proxyDialersProvider(workspaceId),
      (_, _) {},
    );
    final groupsSub = ref.listenManual(
      proxyGroupsProvider(workspaceId),
      (_, _) {},
    );
    try {
      await ref.read(proxyDialersProvider(workspaceId).future);
      if (!mounted) {
        return;
      }
      final before = ref
          .read(proxyDialersProvider(workspaceId))
          .value?[proxy.id];
      final res = await showProxyDialerPicker(
        context,
        profileId: workspaceId,
        proxy: proxy,
      );
      if (!mounted || res == null) {
        return;
      }
      final target = res.isEmpty ? null : res;
      if (target != null && proxy.name.isNotEmpty) {
        final groups = await ref.read(proxyGroupsProvider(workspaceId).future);
        if (!mounted) {
          return;
        }
        if (!groups.any(
          (group) => group.proxies?.contains(proxy.name) ?? false,
        )) {
          await ref
              .read(loopWorkspaceActionProvider.notifier)
              .syncAddedSources(proxies: [proxy.name]);
          if (!mounted) {
            return;
          }
        }
      }
      ref
          .read(proxyDialersProvider(workspaceId).notifier)
          .set(proxy.id, target);
      if (before != target) {
        ref
            .read(loopWorkspaceActionProvider.notifier)
            .applyWorkspace(workspaceId);
      }
    } finally {
      dialersSub.close();
      groupsSub.close();
    }
  }

  Future<void> _handleAddSubscription() async {
    final profilesAction = ref.read(profilesActionProvider.notifier);
    final appLocalizations = context.appLocalizations;
    final previousIds = _subscriptionIds();
    final res = await showNamedUrlsForm(
      context,
      title: appLocalizations.importFromLink,
      urlLabel: appLocalizations.link,
      batchTip: appLocalizations.batchLinkInputTip,
      urlValidator: (value) {
        if (value == null || value.isEmpty) {
          return appLocalizations.emptyTip(appLocalizations.link);
        }
        if (!value.isUrl && !value.isShareLink) {
          return appLocalizations.invalidLinkTip;
        }
        return null;
      },
      existingUrls: {
        for (final profile in ref.read(profilesProvider))
          if (profile.url.isNotEmpty) profile.url,
      },
      withAgeSecretKey: true,
    );
    switch (res) {
      case null:
        return;
      case final NamedUrl single:
        await profilesAction.addProfileFromLink(
          single.url,
          label: single.label,
          ageSecretKey: single.ageSecretKey,
        );
      case UrlBatch(:final urls):
        await profilesAction.addProfilesFromLinks(urls);
    }
    if (!mounted) {
      return;
    }
    await _syncNewSubscriptions(previousIds);
  }

  Future<void> _handleImportFile() async {
    final previousIds = _subscriptionIds();
    await ref.read(profilesActionProvider.notifier).addProfileFormFile();
    if (!mounted) {
      return;
    }
    await _syncNewSubscriptions(previousIds);
  }

  Future<void> _handleScanQrCode() async {
    final profilesAction = ref.read(profilesActionProvider.notifier);
    final previousIds = _subscriptionIds();
    final String? url;
    if (system.isDesktop) {
      url = await globalState.safeRun<String?>(picker.pickerConfigQRCode);
    } else {
      url = await BaseNavigator.push(context, const ScanPage());
      if (url != null && mounted) {
        await whenRouteSettled(context);
      }
    }
    if (url == null || !mounted) {
      return;
    }
    await profilesAction.addProfileFromLink(url);
    if (!mounted) {
      return;
    }
    await _syncNewSubscriptions(previousIds);
  }

  Future<void> _handleAddOrEditManualNode([CustomProxy? proxy]) async {
    final previousById = _manualProxiesById();
    await showNestedFormSheet<CustomProxy>(
      context: context,
      profileId: null,
      overrides: [
        customProxyProvider.overrideWithBuild(
          (_, _) =>
              proxy ??
              const CustomProxy(id: -1, definition: {'name': '', 'type': 'ss'}),
        ),
      ],
      currentOf: (ref) => ref.read(customProxyProvider),
      formBuilder: (_) => const EditCustomProxyView(),
    );
    if (!mounted) {
      return;
    }
    await _syncManualNodeChanges(previousById);
  }

  Future<void> _openManualNodes() async {
    final previousById = _manualProxiesById();
    await BaseNavigator.push<void>(context, const CustomProxiesView());
    if (!mounted) {
      return;
    }
    await _syncManualNodeChanges(previousById);
  }

  Future<void> _handleDeleteSubscription(Profile profile) async {
    final profilesAction = ref.read(profilesActionProvider.notifier);
    final workspaceAction = ref.read(loopWorkspaceActionProvider.notifier);
    final appLocalizations = context.appLocalizations;
    final users = await profilesAction.providerUsers(profile);
    if (!mounted) {
      return;
    }
    final res = await dialogs.showMessage(
      title: appLocalizations.tip,
      message: TextSpan(
        text: users.isEmpty
            ? appLocalizations.deleteTip(appLocalizations.profile)
            : appLocalizations.providerInUse(
                profile.realLabel,
                users.map((item) => item.realLabel).join(', '),
              ),
      ),
      destructive: true,
      confirmText: appLocalizations.delete,
    );
    if (res != true) {
      return;
    }
    await profilesAction.deleteProfile(profile.id);
    await workspaceAction.cleanupRemovedSources(providers: [profile.realLabel]);
  }

  Future<void> _handleCopyLink(Profile profile) async {
    await Clipboard.setData(ClipboardData(text: profile.url));
    if (mounted) {
      dialogs.showBanner(
        context.appLocalizations.copySuccess,
        level: BannerLevel.success,
      );
    }
  }

  Future<void> _handleDeleteManualNode(CustomProxy proxy) async {
    final appLocalizations = context.appLocalizations;
    final proxiesNotifier = ref.read(customProxiesProvider.notifier);
    final workspaceAction = ref.read(loopWorkspaceActionProvider.notifier);
    final message = await customProxyDeleteMessage(ref, {
      proxy.id,
    }, appLocalizations.deleteTip(appLocalizations.proxies));
    if (!mounted) {
      return;
    }
    final res = await dialogs.showMessage(
      message: TextSpan(text: message),
      destructive: true,
      confirmText: appLocalizations.delete,
    );
    if (res != true) {
      return;
    }
    proxiesNotifier.delAll([proxy.id]);
    await workspaceAction.cleanupRemovedSources(proxies: [proxy.name]);
  }

  PopupMenu _buildAddMenu() {
    final appLocalizations = context.appLocalizations;
    return PopupMenu(
      items: [
        PopupMenuItem(
          glyph: AppGlyphs.cloudDownload,
          label: appLocalizations.addSubscription,
          onPressed: _handleAddSubscription,
        ),
        PopupMenuItem(
          glyph: AppGlyphs.importFile,
          label: appLocalizations.importFile,
          onPressed: _handleImportFile,
        ),
        PopupMenuItem(
          glyph: AppGlyphs.qrCode,
          label: appLocalizations.qrcode,
          onPressed: _handleScanQrCode,
        ),
        PopupMenuItem(
          section: const PopupMenuSection(),
          glyph: AppGlyphs.addCircle,
          label: appLocalizations.addManualNode,
          onPressed: _handleAddOrEditManualNode,
        ),
        PopupMenuItem(
          glyph: AppGlyphs.proxies,
          label: appLocalizations.manageManualNodes,
          onPressed: _openManualNodes,
        ),
      ],
    );
  }

  Widget _buildSubscriptionsSliver(List<Profile> visible) {
    final appLocalizations = context.appLocalizations;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListHeader(
            title: appLocalizations.subscriptions,
            actions: [
              IconButtonData(
                glyph: AppGlyphs.addCircle,
                tooltip: appLocalizations.addSubscription,
                onPressed: _handleAddSubscription,
              ),
            ],
          ),
        ),
        if (visible.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: NullStatus(
                label: appLocalizations.noSubscriptionsTip,
                illustration: NullStatusIllustration.profile,
              ),
            ),
          )
        else
          SliverPrismList(
            itemCount: visible.length,
            itemBuilder: (_, index) {
              final profile = visible[index];
              final position = ItemPosition.get(index, visible.length);
              return MemoBuilder(
                key: ValueKey('sub-${profile.id}'),
                inputs: [profile, position, appLocalizations],
                builder: (_) => ItemPositionProvider(
                  position: position,
                  child: _SubscriptionItem(
                    profile: profile,
                    onEdit: () => unawaited(showEditProfile(context, profile)),
                    onSync: () => unawaited(syncProfile(ref, profile)),
                    onCopyLink: () => unawaited(_handleCopyLink(profile)),
                    onPreview: () => unawaited(
                      BaseNavigator.push<void>(
                        context,
                        PreviewProfileView(profile: profile),
                      ),
                    ),
                    onDelete: () =>
                        unawaited(_handleDeleteSubscription(profile)),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildManualNodesSliver(
    List<CustomProxy> visible, {
    required int? workspaceId,
  }) {
    final appLocalizations = context.appLocalizations;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListHeader(
            title: appLocalizations.manualNodes,
            actions: [
              IconButtonData(
                glyph: AppGlyphs.edit,
                tooltip: appLocalizations.manageManualNodes,
                onPressed: _openManualNodes,
              ),
              IconButtonData(
                glyph: AppGlyphs.addCircle,
                tooltip: appLocalizations.addManualNode,
                onPressed: _handleAddOrEditManualNode,
              ),
            ],
          ),
        ),
        if (visible.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: NullStatus(
                label: appLocalizations.nullTip(appLocalizations.manualNodes),
                illustration: NullStatusIllustration.proxies,
              ),
            ),
          )
        else
          SliverPrismList(
            itemCount: visible.length,
            itemBuilder: (_, index) {
              final proxy = visible[index];
              final position = ItemPosition.get(index, visible.length);
              return MemoBuilder(
                key: ValueKey('node-${proxy.id}'),
                inputs: [proxy, position, workspaceId, appLocalizations],
                builder: (_) => ItemPositionProvider(
                  position: position,
                  child: _ManualNodeItem(
                    proxy: proxy,
                    workspaceId: workspaceId,
                    onEdit: () => unawaited(_handleAddOrEditManualNode(proxy)),
                    onOpenDialers: () => unawaited(_selectDialerForNode(proxy)),
                    onDelete: () => unawaited(_handleDeleteManualNode(proxy)),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final subscriptions = ref.watch(loopSubscriptionsProvider);
    final manualNodes = ref.watch(customProxiesProvider).value;
    final workspaceId = ref.watch(
      loopWorkspaceProfileProvider.select((profile) => profile?.id),
    );
    final visibleSubscriptions = subscriptions
        .whereMatches(
          _query,
          (profile) => [profile.realLabel, profile.url],
          texts: _subscriptionSearchTexts,
        )
        .toList();
    final visibleManualNodes = (manualNodes ?? const <CustomProxy>[])
        .whereMatches(
          _query,
          (proxy) => proxy.searchFields,
          texts: _proxySearchTexts,
        )
        .toList();
    final isMobile =
        getViewMode(MediaQuery.sizeOf(context).width) == ViewMode.mobile;
    final isRefreshing =
        subscriptions.isNotEmpty &&
        ref.watch(loadingProvider(LoadingTag.profilesRefresh));
    final showSubscriptions = visibleSubscriptions.isNotEmpty || _query.isEmpty;
    final showManualNodes =
        visibleManualNodes.isNotEmpty ||
        (_query.isEmpty && manualNodes != null);
    return Scaffold(
      isLoading: isRefreshing,
      title: appLocalizations.nodes,
      searchState: AppBarSearchState(onSearch: _handleSearch),
      iconActions: [
        if (subscriptions.isNotEmpty)
          IconButtonData(
            glyph: AppGlyphs.sync,
            tooltip: appLocalizations.update,
            onPressed: _updateSubscriptions,
          ),
        IconButtonData(
          glyph: AppGlyphs.link,
          tooltip: appLocalizations.dialerProxy,
          onPressed: _openDialers,
        ),
      ],
      actions: [
        PopupAnchor(
          targetBuilder: (open) => IconButton(
            tooltip: appLocalizations.addNodes,
            onPressed: open,
            icon: GlyphIcon(isMobile ? AppGlyphs.add : AppGlyphs.addCircle),
          ),
          popupBuilder: (_) => _buildAddMenu(),
        ),
      ],
      body: NullStatusSwitcher(
        isLoading: manualNodes == null && subscriptions.isEmpty,
        isEmpty: visibleSubscriptions.isEmpty && visibleManualNodes.isEmpty,
        isSearching: _query.isNotEmpty,
        nullStatus: NullStatus(
          label: appLocalizations.nullTip(appLocalizations.nodes),
          description: appLocalizations.noSubscriptionsTip,
          illustration: NullStatusIllustration.proxies,
          action: PopupAnchor(
            targetBuilder: (open) => TonalButton(
              size: TonalButtonSize.bar,
              glyph: AppGlyphs.addCircle,
              label: appLocalizations.addNodes,
              onPressed: open,
            ),
            popupBuilder: (_) => _buildAddMenu(),
          ),
        ),
        child: Builder(
          builder: (context) => ArrivalCacheExtentBuilder(
            builder: (cacheExtent) => CustomScrollView(
              scrollCacheExtent: cacheExtent,
              slivers: [
                SliverSections(
                  bottom: 24,
                  slivers: [
                    if (showSubscriptions)
                      _buildSubscriptionsSliver(visibleSubscriptions),
                    if (showManualNodes)
                      _buildManualNodesSliver(
                        visibleManualNodes,
                        workspaceId: workspaceId,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SubscriptionItem extends ConsumerWidget {
  const _SubscriptionItem({
    required this.profile,
    required this.onEdit,
    required this.onSync,
    required this.onCopyLink,
    required this.onPreview,
    required this.onDelete,
  });

  final Profile profile;
  final VoidCallback onEdit;
  final VoidCallback onSync;
  final VoidCallback onCopyLink;
  final VoidCallback onPreview;
  final VoidCallback onDelete;

  String _subtitle(BuildContext context) {
    final info = profile.type == ProfileType.url
        ? profile.subscriptionInfo
        : null;
    if (info != null && info.usage != null) {
      final used = info.upload + info.download;
      return '${used.traffic.show} / ${info.total.traffic.show}';
    }
    final appLocalizations = context.appLocalizations;
    return profile.type == ProfileType.url
        ? appLocalizations.remote
        : appLocalizations.local;
  }

  List<PopupMenuItem> _menuItems(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final isUrl = profile.type == ProfileType.url;
    return [
      if (isUrl)
        PopupMenuItem(
          glyph: AppGlyphs.sync,
          label: appLocalizations.update,
          onPressed: onSync,
        ),
      PopupMenuItem(
        glyph: AppGlyphs.edit,
        label: appLocalizations.edit,
        onPressed: onEdit,
      ),
      if (isUrl)
        PopupMenuItem(
          glyph: AppGlyphs.copy,
          label: appLocalizations.copyLink,
          onPressed: onCopyLink,
        ),
      PopupMenuItem(
        glyph: AppGlyphs.eye,
        label: appLocalizations.runtimeConfig,
        onPressed: onPreview,
      ),
      PopupMenuItem(
        danger: true,
        glyph: AppGlyphs.delete,
        label: appLocalizations.delete,
        onPressed: onDelete,
      ),
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isUpdating = ref.watch(isUpdatingProvider(profile.updatingKey));
    return ContextMenuRegion(
      menuBuilder: isUpdating ? null : _menuItems,
      child: DecorationListItem(
        onPressed: onEdit,
        title: EmojiText(
          profile.realLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          _subtitle(context),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: isUpdating
            ? const RepaintBoundary(child: ActivityIndicator(size: 20))
            : LastUpdateTimeText(
                lastUpdateDate: profile.lastUpdateDate,
                style: AppTextStyle.footnote.of(context).toLighter,
                compact: true,
              ),
      ),
    );
  }
}

class _ManualNodeItem extends ConsumerWidget {
  const _ManualNodeItem({
    required this.proxy,
    required this.workspaceId,
    required this.onEdit,
    required this.onOpenDialers,
    required this.onDelete,
  });

  final CustomProxy proxy;
  final int? workspaceId;
  final VoidCallback onEdit;
  final VoidCallback onOpenDialers;
  final VoidCallback onDelete;

  List<PopupMenuItem> _menuItems(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return [
      PopupMenuItem(
        glyph: AppGlyphs.edit,
        label: appLocalizations.edit,
        onPressed: onEdit,
      ),
      PopupMenuItem(
        glyph: AppGlyphs.link,
        label: appLocalizations.dialerProxy,
        onPressed: onOpenDialers,
      ),
      PopupMenuItem(
        danger: true,
        glyph: AppGlyphs.delete,
        label: appLocalizations.delete,
        onPressed: onDelete,
      ),
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final issues = ref
        .watch(
          customProxyListIssuesProvider.select(
            (state) => SelectValue(state[proxy.id] ?? const <CustomIssue>[]),
          ),
        )
        .value;
    final dialer = workspaceId == null
        ? null
        : ref.watch(
            proxyDialersProvider(
              workspaceId!,
            ).select((state) => state.value?[proxy.id]),
          );
    final subtitle = dialer == null || dialer.isEmpty
        ? proxy.type
        : '${proxy.type} · ${formatDialerTarget(dialer)}';
    return ContextMenuRegion(
      menuBuilder: _menuItems,
      child: DecorationListItem(
        invalid: issues.isNotEmpty,
        onPressed: onEdit,
        contentPadding: EdgeInsetsDirectional.only(
          start: context.listInsets.leading,
          end: issues.isEmpty
              ? context.listInsets.leading
              : context.listInsets.trailing -
                    MinIconButtonTheme.edgeInsetOf(context),
        ),
        title: EmojiText(
          proxy.name.isEmpty ? '-' : proxy.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: issues.isEmpty ? null : CustomIssueButton(issues: issues),
      ),
    );
  }
}
