import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'theme_color.dart';

class ThemeUiScaleItem extends ConsumerStatefulWidget {
  const ThemeUiScaleItem({super.key});

  @override
  ConsumerState<ThemeUiScaleItem> createState() => _ThemeUiScaleItemState();
}

class _ThemeUiScaleItemState extends ConsumerState<ThemeUiScaleItem> {
  double? _draft;

  void _update(double value) {
    final normalized = normalizeUiScale(value);
    setState(() => _draft = null);
    ref
        .read(themeSettingProvider.notifier)
        .update((state) => state.copyWith(uiScale: normalized));
  }

  Widget _buildPreviewRow(
    BuildContext context, {
    required double scale,
    required String percent,
    required SurfaceLevel level,
  }) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final chipColor = level.next.colorOf(colorScheme);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: 12,
          children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AnimatedScale(
                    scale: scale,
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: ShapeDecoration(
                        color: chipColor,
                        shape: AppShape.sm,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 6,
                        children: [
                          GlyphIcon(
                            AppGlyphs.dashboard,
                            size: 16,
                            color: colorScheme.primary,
                          ),
                          Text('Aa', style: AppTextStyle.footnote.of(context)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: ShapeDecoration(
                color: chipColor,
                shape: AppShape.full,
              ),
              child: Text(
                percent,
                style: AppTextStyle.subheadline
                    .of(context, emphasized: true)
                    .copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
            ),
          ],
        ),
        Text(
          appLocalizations.uiScalePreview,
          style: AppTextStyle.subheadline
              .of(context)
              .copyWith(color: colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _buildSliderRow(
    BuildContext context, {
    required double scale,
    required String percent,
    required int divisions,
  }) {
    final colorScheme = context.colorScheme;
    return MediaQuery.withNoTextScaling(
      child: Row(
        spacing: 12,
        children: [
          ExcludeSemantics(
            child: GlyphIcon(
              AppGlyphs.remove,
              size: 18,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          Expanded(
            child: Slider(
              min: minUiScale,
              max: maxUiScale,
              divisions: divisions,
              value: scale,
              label: percent,
              onChanged: (value) => setState(() => _draft = value),
              onChangeEnd: _update,
            ),
          ),
          ExcludeSemantics(
            child: GlyphIcon(
              AppGlyphs.add,
              size: 18,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final uiScale = normalizeUiScale(
      ref.watch(themeSettingProvider.select((state) => state.uiScale)),
    );
    final scale = _draft == null ? uiScale : normalizeUiScale(_draft!);
    final percent = scale.percentText;
    final level = context.raisedSurfaceLevel;
    final divisions = ((maxUiScale - minUiScale) / uiScaleStep).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InfoHeader(
          info: Info(label: appLocalizations.uiScale, glyph: AppGlyphs.devices),
          actions: [
            if (uiScale != 1)
              themeResetAction(context, onPressed: () => _update(1)),
          ],
        ),
        Padding(
          padding: context.listInsets.page(top: infoSectionContentGap),
          child: Container(
            padding: EdgeInsets.all(
              context.listInsets.leading,
            ).copyWith(bottom: infoSectionContentGap),
            decoration: ShapeDecoration(
              color: level.colorOf(colorScheme),
              shape: AppShape.lg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildPreviewRow(
                  context,
                  scale: scale,
                  percent: percent,
                  level: level,
                ),
                const SizedBox(height: 8),
                _buildSliderRow(
                  context,
                  scale: scale,
                  percent: percent,
                  divisions: divisions,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
