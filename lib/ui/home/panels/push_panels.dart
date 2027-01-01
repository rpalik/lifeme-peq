import 'package:flutter/material.dart';

import '../../../core/walkplay.dart';
import '../../theme.dart';
import '../../widgets/section.dart';
import '../../widgets/stepped_slider.dart';
import '../home_controller.dart';

/// Narrow preset selector buttons (`FLAT`..`USER`), laid out in [columns]
/// equal-width slots per row.
class EqPresetButtons extends StatelessWidget {
  final int columns;

  const EqPresetButtons({super.key, required this.columns});

  @override
  Widget build(BuildContext context) {
    final home = HomeScope.of(context);
    final device = home.device;
    final commands = home.deviceCommands;
    return ListenableBuilder(
      listenable: device,
      builder: (context, _) {
        final active = device.activePreset;
        final presets = EqPreset.values;
        final rows = <Widget>[];
        for (var i = 0; i < presets.length; i += columns) {
          final slice = presets.skip(i).take(columns).toList();
          if (rows.isNotEmpty) rows.add(const SizedBox(height: 6));
          rows.add(
            Row(
              children: [
                for (var j = 0; j < slice.length; j++) ...[
                  if (j > 0) const SizedBox(width: 4),
                  Expanded(
                    child: _EqPresetButton(
                      preset: slice[j],
                      selected: slice[j] == active,
                      onPressed: () => commands.setEqPreset(slice[j]),
                    ),
                  ),
                ],
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }
}

class _EqPresetButton extends StatelessWidget {
  final EqPreset preset;
  final bool selected;
  final VoidCallback onPressed;

  const _EqPresetButton({
    required this.preset,
    required this.selected,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final base = styleFor(selected ? ButtonKind.accent : ButtonKind.normal);
    final compact = FilledButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
      minimumSize: const Size(0, 38),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    final style = base == null ? compact : compact.merge(base);
    return FilledButton(
      style: style,
      onPressed: onPressed,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          preset.label,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

/// Hardware Volume slider groupbox (all platforms): full-width 0-100
/// slider with ticks every 10, emphasized 50 mark, `-`/`+` step buttons, and
/// live numeric readout. Dragging writes only on release; `-`/`+` write right away.
class VolumeSliderPanel extends StatelessWidget {
  const VolumeSliderPanel({super.key});

  static const _ticks = [0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100];
  static const _tickLabels = {0: '0', 50: '50', 100: '100'};

  @override
  Widget build(BuildContext context) {
    final home = HomeScope.of(context);
    final device = home.device;
    final commands = home.deviceCommands;
    return ListenableBuilder(
      listenable: device,
      builder: (context, _) => SteppedSliderSection(
        title: 'Volume',
        value: device.volume,
        min: 0,
        max: 100,
        emphasizedValue: 50,
        tickValues: _ticks,
        tickLabels: _tickLabels,
        valueLabel: (v) => '$v',
        busy: device.volumeBusy,
        decreaseTooltip: 'Decrease volume',
        increaseTooltip: 'Increase volume',
        onCommit: commands.setVolume,
      ),
    );
  }
}

/// Hardware Volume and EQ preset panels. Side-by-side at 1/3 Volume and
/// 2/3 EQ when wide enough for a comfortable slider; drops EQ below Volume
/// when narrower so the slider remains easy to operate.
class EqVolumePanel extends StatelessWidget {
  const EqVolumePanel({super.key});

  static const _sideBySideMinWidth = 660.0;
  static const _singleRowEqMinWidth = 460.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth >= _sideBySideMinWidth) {
        return const IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 1, child: VolumeSliderPanel()),
              SizedBox(width: 8),
              Expanded(flex: 2, child: EqPresetsPanel(columns: 8)),
            ],
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const VolumeSliderPanel(),
          const SizedBox(height: 8),
          EqPresetsPanel(
            columns: constraints.maxWidth >= _singleRowEqMinWidth ? 8 : 4,
          ),
        ],
      );
    },
  );
}

/// Hardware EQ preset buttons ([columns] per row: 8 on desktop, 4 on phones).
class EqPresetsPanel extends StatelessWidget {
  final int columns;

  const EqPresetsPanel({super.key, this.columns = 4});

  @override
  Widget build(BuildContext context) {
    final device = HomeScope.of(context).device;
    return ListenableBuilder(
      listenable: device,
      builder: (context, _) => Section(
        title: 'EQ',
        trailing: device.eqBusy
            ? const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 1.8),
              )
            : null,
        child: EqPresetButtons(columns: columns),
      ),
    );
  }
}
