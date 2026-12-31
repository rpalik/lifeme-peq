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

/// Hardware Volume groupbox (desktop text entry).
class VolumePanel extends StatelessWidget {
  const VolumePanel({super.key});

  @override
  Widget build(BuildContext context) =>
      const Section(title: 'Volume', child: VolumeField());
}

/// Hardware Volume slider groupbox (Android phone EQ tab): full-width 0-100
/// slider with ticks every 10, emphasized 50 mark, `-`/`+` step buttons, and
/// live numeric readout. Dragging writes only on release; `-`/`+` write right away.
class VolumeSliderPanel extends StatefulWidget {
  const VolumeSliderPanel({super.key});

  @override
  State<VolumeSliderPanel> createState() => _VolumeSliderPanelState();
}

class _VolumeSliderPanelState extends State<VolumeSliderPanel> {
  int? _dragVolume;

  @override
  Widget build(BuildContext context) {
    final home = HomeScope.of(context);
    final device = home.device;
    final commands = home.deviceCommands;
    return ListenableBuilder(
      listenable: device,
      builder: (context, _) {
        final shownVolume = (_dragVolume ?? device.volume).clamp(0, 100);
        return Section(
          title: 'Volume',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (device.volumeBusy) ...[
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                ),
                const SizedBox(width: 8),
              ],
              Text(
                '$shownVolume',
                style: monoStyle(size: 13, color: Palette.accent),
              ),
            ],
          ),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Decrease volume',
                icon: const Icon(Icons.remove),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                onPressed: shownVolume > 0
                    ? () {
                        setState(() => _dragVolume = null);
                        commands.setVolume(shownVolume - 1);
                      }
                    : null,
              ),
              Expanded(
                child: SizedBox(
                  height: 54,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 9,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 16,
                      ),
                      tickMarkShape: SliderTickMarkShape.noTickMark,
                      trackShape: const _VolumeSliderTrackShape(),
                      activeTrackColor: Palette.accent,
                      inactiveTrackColor: Palette.line,
                      thumbColor: Palette.accent,
                    ),
                    child: Slider(
                      min: 0,
                      max: 100,
                      divisions: 100,
                      value: shownVolume.toDouble(),
                      onChanged: (v) => setState(() => _dragVolume = v.round()),
                      onChangeEnd: (v) {
                        final target = v.round().clamp(0, 100);
                        setState(() => _dragVolume = null);
                        commands.setVolume(target);
                      },
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Increase volume',
                icon: const Icon(Icons.add),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                onPressed: shownVolume < 100
                    ? () {
                        setState(() => _dragVolume = null);
                        commands.setVolume(shownVolume + 1);
                      }
                    : null,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _VolumeSliderTrackShape extends RoundedRectSliderTrackShape {
  const _VolumeSliderTrackShape();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: 0,
    );

    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final canvas = context.canvas;
    final minorPaint = Paint()
      ..color = Palette.muted
      ..strokeWidth = 1.3;
    final midPaint = Paint()
      ..color = Palette.accent
      ..strokeWidth = 2.4;

    for (var step = 0; step <= 100; step += 10) {
      final x = rect.left + (step / 100.0) * rect.width;
      final isMid = step == 50;
      canvas.drawLine(
        Offset(x, rect.bottom + (isMid ? 3 : 5)),
        Offset(x, rect.bottom + (isMid ? 13 : 9)),
        isMid ? midPaint : minorPaint,
      );
      if (step == 0 || step == 50 || step == 100) {
        final tp = TextPainter(
          text: TextSpan(
            text: '$step',
            style: TextStyle(
              color: isMid ? Palette.accent : Palette.muted,
              fontSize: 9.5,
              fontWeight: isMid ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, rect.bottom + 14));
      }
    }
  }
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
