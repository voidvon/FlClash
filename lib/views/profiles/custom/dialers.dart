import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/custom_profile_issues.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final providerDialerNodesProvider = FutureProvider.autoDispose
    .family<List<OutboundRef>, int>((ref, profileId) async {
      final (type, _) = ref.watch(
        profileProvider(profileId).select((p) => (p?.type, p?.lastUpdateDate)),
      );
      if (type == null || type == ProfileType.custom) {
        return const [];
      }
      final core = ref.read(coreHandlerProvider);
      final path = await appPath.getProfilePath(profileId.toString());
      if (!ref.mounted || !await File(path).exists() || !ref.mounted) {
        return const [];
      }
      final preview = await core.previewProfile(Recipe(source: path));
      return preview.proxies;
    });

List<SelectionSection<String>> _providerSections(
  WidgetRef ref,
  int profileId,
  List<ProxyGroup> groups,
) {
  final usedProviders = {for (final group in groups) ...?group.use};
  final subscriptions = [
    for (final profile in ref.watch(profilesProvider))
      if (profile.type != ProfileType.custom) profile,
  ];
  final orderedSubscriptions = [
    for (final sub in subscriptions)
      if (usedProviders.contains(sub.realLabel)) sub,
    for (final sub in subscriptions)
      if (!usedProviders.contains(sub.realLabel)) sub,
  ];
  final providerOverrides = ref.watch(
    profileProvider(profileId).select(
      (p) =>
          p?.overrides.proxyProviders ?? const <String, ProxyProviderOptions>{},
    ),
  );
  final sections = <SelectionSection<String>>[];
  for (final sub in orderedSubscriptions) {
    final label = sub.realLabel;
    final rawNodes =
        ref.watch(providerDialerNodesProvider(sub.id)).value ??
        const <OutboundRef>[];
    if (rawNodes.isEmpty) {
      continue;
    }
    final proxyOverride = providerOverrides[label]?.proxyOverride;
    final prefix = proxyOverride?.additionalPrefix ?? '';
    final suffix = proxyOverride?.additionalSuffix ?? '';
    final seen = <String>{};
    final types = <String, String>{};
    final items = <String>[];
    for (final node in rawNodes) {
      final name = '$prefix${node.name}$suffix';
      if (name.isEmpty || !seen.add(name)) {
        continue;
      }
      final encoded = encodeProviderDialerTarget(label, name);
      types[encoded] = node.type;
      items.add(encoded);
    }
    if (items.isNotEmpty) {
      sections.add(
        SelectionSection(
          label: label,
          items: items,
          subtitleBuilder: (_, item) => types[item],
        ),
      );
    }
  }
  return sections;
}

Future<String?> showProxyDialerPicker(
  BuildContext context, {
  required int profileId,
  required CustomProxy proxy,
}) {
  return showNestedSheet<String>(
    context,
    builder: (context) => Consumer(
      builder: (_, ref, _) {
        final appLocalizations = context.appLocalizations;
        final profileData = ref.watch(customProfileDataProvider(profileId));
        final named = profileData?.namedProxies ?? const <String>{};
        final groups = profileData?.proxyGroups ?? const <ProxyGroup>[];
        final loopOf = dialerLoopsOf(
          groups,
          proxy: proxy.name,
          dialers: profileData?.dialers ?? const {},
        );
        bool loops(String target) => loopOf(target).isNotEmpty;
        final nodeTypes = {
          for (final item
              in ref.watch(customProxiesProvider).value ??
                  const <CustomProxy>[])
            if (named.contains(item.name) && !loops(item.name))
              item.name: item.type,
        };
        final groupTypes = {
          for (final group in groups)
            if (!loops(group.name)) group.name: group.type.name,
        };
        return SelectionSheet<String>(
          title: appLocalizations.dialerProxy,
          sections: [
            const SelectionSection(items: ['']),
            SelectionSection(
              label: appLocalizations.localProxies,
              items: nodeTypes.keys.toList(),
              subtitleBuilder: (_, name) => nodeTypes[name],
            ),
            ..._providerSections(ref, profileId, groups),
            SelectionSection(
              label: appLocalizations.proxyGroup,
              items: groupTypes.keys.toList(),
              subtitleBuilder: (_, name) => groupTypes[name],
            ),
          ],
          labelBuilder: (item) {
            if (item.isEmpty) {
              return appLocalizations.none;
            }
            return parseProviderDialerTarget(item)?.node ?? item;
          },
          selectedOf: (ref) => ref.watch(
            proxyDialersProvider(
              profileId,
            ).select((state) => state.value?[proxy.id] ?? ''),
          ),
          onSelected: (item) => Navigator.of(context).pop(item),
        );
      },
    ),
  );
}

class CustomProxyDialersView extends ConsumerWidget {
  final int profileId;

  const CustomProxyDialersView(this.profileId, {super.key});

  Future<void> _handleSelect(
    BuildContext context,
    WidgetRef ref,
    CustomProxy proxy,
  ) async {
    final res = await showProxyDialerPicker(
      context,
      profileId: profileId,
      proxy: proxy,
    );
    if (res == null) {
      return;
    }
    ref
        .read(proxyDialersProvider(profileId).notifier)
        .set(proxy.id, res.isEmpty ? null : res);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final all = ref.watch(customProxiesProvider).value;
    final named = ref.watch(
      customProfileDataProvider(profileId).select(
        (state) => state == null ? null : SelectValue(state.namedProxies),
      ),
    );
    final proxies = all == null || named == null
        ? null
        : [
            for (final proxy in all)
              if (named.value.contains(proxy.name)) proxy,
          ];
    return Scaffold(
      title: appLocalizations.dialerProxy,
      body: NullStatusSwitcher(
        isLoading: proxies == null,
        isEmpty: proxies?.isEmpty ?? true,
        isSearching: false,
        nullStatus: NullStatus(
          label: appLocalizations.appProxiesEmpty,
          illustration: NullStatusIllustration.data,
        ),
        child: PrismListView(
          padding: EdgeInsets.fromLTRB(
            16,
            context.contentTopPadding,
            16,
            24 + context.bottomInset,
          ),
          itemCount: proxies?.length ?? 0,
          itemBuilder: (_, index) {
            final proxy = proxies![index];
            return ItemPositionProvider(
              key: ValueKey(proxy.id),
              position: ItemPosition.get(index, proxies.length),
              child: _ProxyDialerItem(
                profileId: profileId,
                proxy: proxy,
                onPressed: () => _handleSelect(context, ref, proxy),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ProxyDialerItem extends ConsumerWidget {
  final int profileId;
  final CustomProxy proxy;
  final VoidCallback onPressed;

  const _ProxyDialerItem({
    required this.profileId,
    required this.proxy,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = ref.watch(
      proxyDialersProvider(profileId).select((state) => state.value?[proxy.id]),
    );
    final issues = ref
        .watch(
          customProfileIssuesProvider(profileId).select(
            (state) =>
                SelectValue(state.dialers[proxy.id] ?? const <CustomIssue>[]),
          ),
        )
        .value;
    return DecorationListItem(
      invalid: issues.isNotEmpty,
      onPressed: onPressed,
      contentPadding: EdgeInsetsDirectional.only(
        start: context.listInsets.leading,
        end: issues.isEmpty
            ? context.listInsets.leading
            : context.listInsets.trailing -
                  MinIconButtonTheme.edgeInsetOf(context),
      ),
      title: TooltipText(
        text: Text(proxy.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      subtitle: target == null
          ? null
          : Text(
              formatDialerTarget(target),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      trailing: issues.isEmpty ? null : CustomIssueButton(issues: issues),
    );
  }
}
