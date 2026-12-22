import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/loop/loop_rules.dart';
import 'package:fl_clash/loop/loop_rules_action.dart';
import 'package:fl_clash/loop/loop_workspace.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/editor.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _unbindSentinel = '__loop_unbind_rule_set__';
const _ruleSetBasicTargets = ['DIRECT', 'REJECT', 'REJECT-DROP'];

String? validateLoopRule(BuildContext context, Rule rule) {
  final l10n = context.appLocalizations;
  if (rule.ruleAction == RuleAction.SUB_RULE) {
    return l10n.invalidSubRule(rule.subRule ?? '');
  }
  final payloadError = rule.payloadError;
  if (payloadError != null) return payloadError.getMessage(context);
  if (rule.ruleAction != RuleAction.MATCH &&
      rule.realContent?.isNotEmpty != true) {
    return rule.ruleAction == RuleAction.RULE_SET
        ? l10n.emptyTip(l10n.ruleSet)
        : l10n.contentNotEmpty;
  }
  return rule.realTarget?.isNotEmpty != true
      ? l10n.splitStrategyNotEmpty
      : null;
}

Future<bool> confirmLoopDestructive(String message, String confirmText) async {
  final res = await dialogs.showMessage(
    message: TextSpan(text: message),
    destructive: true,
    confirmText: confirmText,
  );
  return res == true;
}

Future<void> showLoopDefaultPolicySheet(
  BuildContext context,
  WidgetRef ref, {
  required int profileId,
}) async {
  final selected = await showNestedSheet<String>(
    context,
    builder: (context) => Consumer(
      builder: (_, ref, _) {
        final groups = ref.watch(proxyGroupsProvider(profileId)).value ?? [];
        final seen = <String>{};
        final options = [
          for (final g in groups)
            if (g.name.isNotEmpty && seen.add(g.name)) g.name,
          if (seen.add('DIRECT')) 'DIRECT',
          if (seen.add('REJECT')) 'REJECT',
        ];
        return SelectionSheet<String>(
          title: context.appLocalizations.defaultStrategy,
          sections: [SelectionSection(items: options)],
          labelBuilder: (item) => item,
          selectedOf: (ref) => ref.watch(loopDefaultPolicyProvider(profileId)),
          onSelected: (item) => Navigator.of(context).pop(item),
        );
      },
    ),
  );
  if (selected == null) return;
  await ref
      .read(loopWorkspaceActionProvider.notifier)
      .setDefaultPolicy(profileId, selected);
}

Future<void> showLoopRuleSetBindSheet(
  BuildContext context,
  WidgetRef ref, {
  required int profileId,
  required String providerName,
}) async {
  final selected = await showNestedSheet<String>(
    context,
    builder: (context) => Consumer(
      builder: (_, ref, _) {
        final l10n = context.appLocalizations;
        final groups = ref.watch(proxyGroupsProvider(profileId)).value ?? [];
        final rules = ref.watch(profileRulesProvider(profileId)).value ?? [];
        final seen = <String>{};
        final groupNames = [
          for (final g in groups)
            if (g.name.isNotEmpty && seen.add(g.name)) g.name,
        ];
        final basicTargets = [
          for (final name in [
            ..._ruleSetBasicTargets,
            ...ref.watch(meshOutboundsProvider),
          ])
            if (name.isNotEmpty && seen.add(name)) name,
        ];
        final isBound = ruleSetBindingCountOf(rules, providerName) > 0;
        return SelectionSheet<String>(
          title: providerName,
          sections: [
            if (groupNames.isNotEmpty)
              SelectionSection(label: l10n.proxyGroup, items: groupNames),
            SelectionSection(label: l10n.basicStrategy, items: basicTargets),
            if (isBound) const SelectionSection(items: [_unbindSentinel]),
          ],
          labelBuilder: (item) =>
              item == _unbindSentinel ? l10n.unbindRuleSet : item,
          selectedOf: (ref) => boundRuleSetTargetOf(
            ref.watch(profileRulesProvider(profileId)).value ?? const [],
            providerName,
          ),
          onSelected: (item) => Navigator.of(context).pop(item),
        );
      },
    ),
  );
  if (selected == null) return;
  final rulesAction = ref.read(loopRulesActionProvider.notifier);
  if (selected == _unbindSentinel) {
    await rulesAction.unbindRuleProvider(profileId, providerName);
  } else {
    await rulesAction.bindRuleProvider(
      profileId,
      providerName: providerName,
      target: selected,
    );
  }
}

List<ClashProvider> _currentProviders(WidgetRef ref) =>
    ref.read(clashProvidersProvider).value ?? const [];

Set<String> _reservedLabels(WidgetRef ref, {ClashProvider? except}) => {
  for (final item in _currentProviders(ref))
    if (item.id != except?.id) item.label,
};

String? _validateLabel(
  BuildContext context,
  WidgetRef ref,
  String? value, {
  ClashProvider? except,
  bool optional = false,
}) {
  final l10n = context.appLocalizations;
  final label = value?.trim() ?? '';
  if (label.isEmpty) return optional ? null : l10n.emptyTip(l10n.name);
  return _reservedLabels(ref, except: except).contains(label)
      ? l10n.existsTip(l10n.name)
      : null;
}

String? _validateProviderUrl(BuildContext context, String? value) {
  final l10n = context.appLocalizations;
  final url = value?.trim() ?? '';
  if (url.isEmpty) return l10n.emptyTip(l10n.url);
  final uri = Uri.tryParse(url);
  return uri != null && (uri.isScheme('http') || uri.isScheme('https'))
      ? null
      : l10n.providerUrlTip;
}

String _uniqueLabel(
  BuildContext context,
  WidgetRef ref,
  String name, [
  Set<String>? reserved,
]) => uniqueLabelFor(
  name,
  fallback: context.appLocalizations.ruleProviders,
  taken: (reserved ?? _reservedLabels(ref)).contains,
);

Future<ClashProvider?> _putProvider(
  WidgetRef ref,
  ClashProvider provider, {
  ClashProvider? previous,
  List<int>? content,
}) => globalState.loadingRun(
  () => ref
      .read(clashProvidersActionProvider.notifier)
      .putProvider(provider, previous: previous, content: content),
  title: provider.label,
  tag: LoadingTag.ruleProviders,
);

Future<void> syncAllLoopRuleSets(
  WidgetRef ref,
  List<ClashProvider> providers,
) async {
  final remote = [
    for (final p in providers)
      if (p.isRemote) p,
  ];
  if (remote.isEmpty) return;
  await globalState.batchRun(
    remote,
    ref.read(clashProvidersActionProvider.notifier).refreshProvider,
    concurrency: maxConcurrentImports,
    tag: LoadingTag.ruleProviders,
  );
}

Future<void> importLoopRuleSetFromUrl(
  BuildContext context,
  WidgetRef ref, {
  required int profileId,
}) async {
  final res = await showNamedUrlsForm(
    context,
    title: context.appLocalizations.importUrl,
    labelValidator: (v) => _validateLabel(context, ref, v, optional: true),
    urlValidator: (v) => _validateProviderUrl(context, v),
    existingUrls: {
      for (final p in _currentProviders(ref))
        if (p.isRemote) p.url,
    },
  );
  if (res == null || !context.mounted) return;
  switch (res) {
    case NamedUrl(:final label, :final url):
      final name = label.isNotEmpty
          ? label
          : _uniqueLabel(context, ref, url.urlFileName.fileStem);
      final saved = await _putProvider(
        ref,
        ClashProvider.create(label: name, url: url),
      );
      if (saved != null && context.mounted) {
        await showLoopRuleSetBindSheet(
          context,
          ref,
          profileId: profileId,
          providerName: saved.label,
        );
      }
    case UrlBatch(:final urls):
      final reserved = _reservedLabels(ref);
      final batch = <ClashProvider>[];
      for (final url in urls) {
        final label = _uniqueLabel(
          context,
          ref,
          url.urlFileName.fileStem,
          reserved,
        );
        reserved.add(label);
        batch.add(ClashProvider.create(label: label, url: url));
      }
      await globalState.batchRun(
        batch,
        ref.read(clashProvidersActionProvider.notifier).putProvider,
        concurrency: maxConcurrentImports,
        tag: LoadingTag.ruleProviders,
      );
  }
}

Future<void> importLoopRuleSetFromFile(
  BuildContext context,
  WidgetRef ref, {
  required int profileId,
}) async {
  final file = await globalState.safeRun(picker.pickerFile);
  if (file == null) return;
  final bytes = await file.readBytes();
  if (!context.mounted) return;
  final saved = await _putProvider(
    ref,
    ClashProvider.create(label: _uniqueLabel(context, ref, file.name.fileStem)),
    content: bytes,
  );
  if (saved != null && context.mounted) {
    await showLoopRuleSetBindSheet(
      context,
      ref,
      profileId: profileId,
      providerName: saved.label,
    );
  }
}

Future<EditorSaved?> _saveRuleSetEditor(
  BuildContext context,
  WidgetRef ref,
  String title,
  EditorContent content, {
  ClashProvider? provider,
}) async {
  final l10n = context.appLocalizations;
  var label = title.trim();
  if (label.isEmpty) {
    final res = await dialogs.showCommonDialog<String>(
      child: InputDialog(
        title: l10n.save,
        value: '',
        labelText: l10n.name,
        inputFormatters: TextInputLimits.limit(TextInputLimits.name),
        validator: (v) => _validateLabel(context, ref, v, except: provider),
      ),
    );
    label = res?.trim().value ?? '';
    if (label.isEmpty) return null;
  }
  if (_reservedLabels(ref, except: provider).contains(label)) {
    unawaited(
      dialogs.showAlert(message: TextSpan(text: l10n.existsTip(l10n.name))),
    );
    return null;
  }
  final next =
      provider?.copyWith(label: label) ?? ClashProvider.create(label: label);
  final saved = await _putProvider(
    ref,
    next,
    previous: provider,
    content: await content.readBytes(),
  );
  return saved == null ? null : const EditorSaved();
}

void openLoopRuleSetEditor(
  BuildContext context,
  WidgetRef ref, [
  ClashProvider? provider,
]) => unawaited(
  BaseNavigator.push<void>(
    context,
    EditorPage(
      titleEditable: true,
      title: provider?.label ?? '',
      load: () async => provider == null
          ? CodeForgeDocument.fromText('')
          : openEditorFile(await provider.path),
      schema: EditorSchema.provider,
      onSave: (title, content) =>
          _saveRuleSetEditor(context, ref, title, content, provider: provider),
    ),
  ),
);

void openLoopRuleSetPreview(
  BuildContext context,
  WidgetRef ref,
  ClashProvider provider,
) {
  final core = ref.read(coreHandlerProvider);
  unawaited(
    BaseNavigator.push<void>(
      context,
      EditorPage(
        title: provider.label,
        load: () async => provider.isTextContent
            ? openEditorFile(await provider.path)
            : CodeForgeDocument.fromText(
                await core.api.dumpRules(await provider.path),
              ),
        schema: EditorSchema.provider,
      ),
    ),
  );
}

Future<void> deleteLoopRuleSet(
  BuildContext context,
  WidgetRef ref,
  ClashProvider provider,
) async {
  final l10n = context.appLocalizations;
  final action = ref.read(clashProvidersActionProvider.notifier);
  final users = await action.profilesUsing(provider);
  if (!context.mounted) return;
  final message = users.isEmpty
      ? l10n.deleteTip(provider.label)
      : l10n.providerInUse(
          provider.label,
          users.map((p) => p.realLabel).join(', '),
        );
  if (!await confirmLoopDestructive(message, l10n.delete)) return;
  action.delProvider(provider);
  await ref.read(loopRulesActionProvider.notifier).cleanupRemovedRuleProviders([
    provider.label,
  ]);
}

Future<void> showLoopRuleEditor(
  BuildContext context,
  WidgetRef ref, {
  required int profileId,
  Rule? rule,
}) => showNestedFormSheet<Rule>(
  context: context,
  profileId: profileId,
  overrides: [ruleProvider.overrideWithBuild((_, _) => rule ?? Rule.init())],
  currentOf: (ref) => ref.read(ruleProvider),
  formBuilder: (_) => const _LoopRuleEditorView(),
);

class _LoopRuleEditorView extends ConsumerStatefulWidget {
  const _LoopRuleEditorView();

  @override
  ConsumerState<_LoopRuleEditorView> createState() =>
      _LoopRuleEditorViewState();
}

class _LoopRuleEditorViewState extends ConsumerState<_LoopRuleEditorView> {
  @override
  void initState() {
    super.initState();
    NestedFormSheet.bindSave(context, _handleSave);
  }

  Widget _valueTrailing(
    BuildContext context, {
    required String label,
    required Color color,
    String? error,
  }) => Row(
    spacing: 4,
    mainAxisSize: MainAxisSize.min,
    children: [
      if (error != null) InfoMessageButton(message: error),
      Flexible(
        child: TooltipText(
          text: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.listTitleStyle.copyWith(color: color),
          ),
        ),
      ),
      GlyphIcon(AppGlyphs.chevronForward, color: color),
    ],
  );

  Future<void> _selectType() async {
    final res = await Navigator.of(context).push<RuleAction>(
      PagedSheetRoute(
        builder: (context) => SelectionSheet<RuleAction>(
          title: context.appLocalizations.proxyType,
          sections: [
            SelectionSection(
              items: [
                for (final action in RuleAction.values)
                  if (action != RuleAction.SUB_RULE) action,
              ],
              subtitleBuilder: (context, item) => item.getDesc(context),
            ),
          ],
          labelBuilder: (item) => item.value,
          selectedOf: (ref) =>
              ref.watch(ruleProvider.select((s) => s.ruleAction)),
          onSelected: (item) => Navigator.of(context).pop(item),
        ),
      ),
    );
    if (res != null) {
      ref
          .read(ruleProvider.notifier)
          .update((s) => s.copyWith(ruleAction: res));
    }
  }

  Future<void> _selectRuleProvider() async {
    final res = await Navigator.of(context).push<String>(
      PagedSheetRoute(
        builder: (context) => Consumer(
          builder: (_, ref, _) {
            final l10n = context.appLocalizations;
            return SelectionSheet<String>(
              title: l10n.ruleSet,
              sections: [
                SelectionSection(
                  items: ref
                      .watch(appProviderNamesProvider(ProviderKind.rule))
                      .toList(),
                ),
              ],
              labelBuilder: (item) => item,
              selectedOf: (ref) =>
                  ref.watch(ruleProvider.select((s) => s.ruleProvider)),
              onSelected: (item) => Navigator.of(context).pop(item),
              emptyLabel: l10n.nullTip(l10n.ruleProviders),
            );
          },
        ),
      ),
    );
    if (res != null) {
      ref
          .read(ruleProvider.notifier)
          .update((s) => s.copyWith(ruleProvider: res));
    }
  }

  Future<void> _selectTarget(int profileId) async {
    final res = await Navigator.of(context).push<String>(
      PagedSheetRoute(
        builder: (context) => Consumer(
          builder: (_, ref, _) {
            final l10n = context.appLocalizations;
            final data = ref.watch(customProfileDataProvider(profileId));
            final groups = {
              for (final g in data?.proxyGroups ?? const <ProxyGroup>[])
                g.name: g.type.name,
            };
            final named = data?.namedProxies ?? const <String>{};
            final proxies = {
              for (final p
                  in ref.watch(customProxiesProvider).value ??
                      const <CustomProxy>[])
                if (named.contains(p.name)) p.name: p.type,
            };
            final seen = <String>{...groups.keys};
            final basic = [
              for (final n in [
                ...RuleTarget.ruleTargetNames,
                ...ref.watch(meshOutboundsProvider),
              ])
                if (seen.add(n)) n,
            ];
            return SelectionSheet<String>(
              title: l10n.splitStrategy,
              sections: [
                SelectionSection(label: l10n.basicStrategy, items: basic),
                SelectionSection(
                  label: l10n.ruleTarget,
                  items: groups.keys.toList(),
                  subtitleBuilder: (_, n) => groups[n] ?? '',
                ),
                SelectionSection(
                  label: l10n.localProxies,
                  items: proxies.keys.toList(),
                  subtitleBuilder: (_, n) => proxies[n],
                ),
              ],
              labelBuilder: (item) => item,
              selectedOf: (ref) =>
                  ref.watch(ruleProvider.select((s) => s.ruleTarget)),
              onSelected: (item) => Navigator.of(context).pop(item),
            );
          },
        ),
      ),
    );
    if (res != null) {
      ref
          .read(ruleProvider.notifier)
          .update((s) => s.copyWith(ruleTarget: res));
    }
  }

  Widget _buildContentRow(String? content) {
    final l10n = context.appLocalizations;
    final error = ref.watch(ruleProvider.select((s) => s.payloadError));
    return FormRow(
      invalid: error != null,
      title: l10n.content,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (error != null)
            InfoMessageButton(message: error.getMessage(context)),
          Flexible(
            child: FormRowTextField(
              initialValue: content,
              keyboardType: TextInputType.name,
              autocorrect: false,
              inputFormatters: TextInputLimits.limit(TextInputLimits.rule),
              onChanged: (v) => ref
                  .read(ruleProvider.notifier)
                  .update((s) => s.copyWith(content: v)),
              hintText: l10n.inputRuleContent,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handleSave() async {
    final rule = ref.read(ruleProvider);
    final error = validateLoopRule(context, rule);
    if (error != null) {
      await showSaveBlocked(context, error);
      return;
    }
    final profileId = ProfileIdProvider.of(context)!.profileId;
    await ref.read(loopRulesActionProvider.notifier).saveRule(profileId, rule);
    if (mounted) context.safeNestedPop();
  }

  Future<void> _handleDelete(int profileId) async {
    final l10n = context.appLocalizations;
    if (!await confirmLoopDestructive(l10n.deleteTip(l10n.rule), l10n.delete) ||
        !mounted) {
      return;
    }
    await ref.read(loopRulesActionProvider.notifier).deleteRules(profileId, {
      ref.read(ruleProvider).id,
    });
    if (mounted) context.safeNestedPop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.appLocalizations;
    final profileId = ProfileIdProvider.of(context)!.profileId;
    final rule = ref.watch(ruleProvider);
    final ruleSet = rule.ruleProvider;
    final ruleSetInvalid =
        ruleSet != null &&
        !ref.watch(
          customProfileRuleProviderIsValidProvider(profileId, ruleSet),
        );
    final target = rule.ruleTarget;
    final targetInvalid = !ref.watch(
      customProfileTargetIsValidProvider(profileId, target),
    );
    final muted = context.colorScheme.onSurfaceVariant;
    final errorColor = context.colorScheme.error;
    return Scaffold(
      title: rule.id == -1 ? l10n.addRule : l10n.editRule,
      confirmationAction: customSaveAction(context, onPressed: _handleSave),
      body: SectionsView(
        shrinkWrap: true,
        bottom: 20,
        children: [
          generateSection(
            title: l10n.basicInfo,
            items: [
              FormRow(
                title: l10n.proxyType,
                onPressed: _selectType,
                trailing: _valueTrailing(
                  context,
                  label: rule.ruleAction.value,
                  color: muted,
                ),
              ),
              if (rule.ruleAction != RuleAction.MATCH)
                rule.ruleAction == RuleAction.RULE_SET
                    ? FormRow(
                        invalid: ruleSetInvalid,
                        title: l10n.ruleSet,
                        onPressed: _selectRuleProvider,
                        trailing: _valueTrailing(
                          context,
                          label: ruleSet ?? l10n.selectRuleSet,
                          color: ruleSetInvalid ? errorColor : muted,
                          error: ruleSetInvalid
                              ? l10n.invalidRuleSet(ruleSet)
                              : null,
                        ),
                      )
                    : _buildContentRow(rule.content),
              FormRow(
                invalid: targetInvalid,
                title: l10n.splitStrategy,
                onPressed: () => _selectTarget(profileId),
                trailing: _valueTrailing(
                  context,
                  label: target ?? l10n.selectSplitStrategy,
                  color: targetInvalid ? errorColor : muted,
                  error: targetInvalid && target != null
                      ? l10n.invalidPolicy(target)
                      : null,
                ),
              ),
            ],
          ),
          if (rule.ruleAction.hasParams)
            generateSection(
              title: l10n.additionalParameters,
              items: [
                FormRow(
                  title: l10n.noResolveHostname,
                  trailing: Switch(
                    value: rule.noResolve || rule.src,
                    onChanged: rule.src
                        ? null
                        : (v) => ref
                              .read(ruleProvider.notifier)
                              .update((s) => s.copyWith(noResolve: v)),
                  ),
                ),
                FormRow(
                  title: l10n.matchSourceIp,
                  trailing: Switch(
                    value: rule.src,
                    onChanged: (v) => ref
                        .read(ruleProvider.notifier)
                        .update((s) => s.copyWith(src: v)),
                  ),
                ),
              ],
            ),
          if (rule.id != -1)
            generateSection(
              title: l10n.action,
              items: [
                FormRow(
                  title: l10n.delete,
                  titleStyle: TextStyle(color: errorColor),
                  onPressed: () => _handleDelete(profileId),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
