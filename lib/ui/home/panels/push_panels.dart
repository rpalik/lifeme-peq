import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/walkplay.dart';
import '../../theme.dart';
import '../../widgets/fields.dart';
import '../../widgets/section.dart';
import '../home_controller.dart';

/// Hardware DAC volume (0-100) for devices that store volume in cmd 0x03.
class VolumeField extends StatelessWidget {
  const VolumeField({super.key});

  @override
  Widget build(BuildContext context) {
    final device = HomeScope.of(context).device;
    return ListenableBuilder(
      listenable: device,
      builder: (context, _) => SmallField(
        label: 'Volume',
        text: device.volumeText,
        width: 90,
        intOnly: true,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          const IntRangeFormatter(0, 100),
        ],
        onChanged: (t) => device.setText(volume: t),
      ),
    );
  }
}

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

/// Hardware Volume groupbox.
class VolumePanel extends StatelessWidget {
  const VolumePanel({super.key});

  @override
  Widget build(BuildContext context) =>
      const Section(title: 'Volume', child: VolumeField());
}

/// Side-by-side Volume and full-width EQ preset panels (desktop and tablet).
class EqVolumePanel extends StatelessWidget {
  const EqVolumePanel({super.key});

  @override
  Widget build(BuildContext context) => const IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 110, child: VolumePanel()),
        SizedBox(width: 8),
        Expanded(child: EqPresetsPanel(columns: 8)),
      ],
    ),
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
