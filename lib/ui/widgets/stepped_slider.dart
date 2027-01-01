import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/section.dart';

/// A titled section containing a discrete integer slider (`[min]..[max]`)
/// with `-`/`+` instant-step buttons, scale ticks, an emphasized reference
/// mark, and a live readout. Dragging applies [onCommit] only on release;
/// `-`/`+` apply immediately.
class SteppedSliderSection extends StatefulWidget {
  final String title;
  final int value;
  final int min;
  final int max;
  final int emphasizedValue;
  final List<int> tickValues;
  final Map<int, String> tickLabels;
  final String Function(int value) valueLabel;
  final bool valueKnown;
  final bool busy;
  final String decreaseTooltip;
  final String increaseTooltip;
  final ValueChanged<int> onCommit;

  const SteppedSliderSection({
    super.key,
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.emphasizedValue,
    required this.tickValues,
    required this.tickLabels,
    required this.valueLabel,
    this.valueKnown = true,
    this.busy = false,
    required this.decreaseTooltip,
    required this.increaseTooltip,
    required this.onCommit,
  });

  @override
  State<SteppedSliderSection> createState() => _SteppedSliderSectionState();
}

class _SteppedSliderSectionState extends State<SteppedSliderSection> {
  int? _dragValue;

  void _stepTo(int target) {
    setState(() => _dragValue = null);
    widget.onCommit(target.clamp(widget.min, widget.max));
  }

  @override
  Widget build(BuildContext context) {
    final shown = (_dragValue ?? widget.value).clamp(widget.min, widget.max);
    final known = _dragValue != null || widget.valueKnown;
    return Section(
      title: widget.title,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.busy) ...[
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.8),
            ),
            const SizedBox(width: 8),
          ],
          Text(
            known ? widget.valueLabel(shown) : '--',
            style: monoStyle(
              size: 13,
              color: known ? Palette.accent : Palette.muted,
            ),
          ),
        ],
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: widget.decreaseTooltip,
            icon: const Icon(Icons.remove),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            onPressed: shown > widget.min ? () => _stepTo(shown - 1) : null,
          ),
          Expanded(
            child: SizedBox(
              height: 56,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                  tickMarkShape: SliderTickMarkShape.noTickMark,
                  trackShape: _SteppedSliderTrackShape(
                    min: widget.min,
                    max: widget.max,
                    emphasizedValue: widget.emphasizedValue,
                    tickValues: widget.tickValues,
                    tickLabels: widget.tickLabels,
                  ),
                  activeTrackColor: Palette.accent,
                  inactiveTrackColor: Palette.line,
                  thumbColor: Palette.accent,
                ),
                child: Slider(
                  min: widget.min.toDouble(),
                  max: widget.max.toDouble(),
                  divisions: widget.max - widget.min,
                  value: shown.toDouble(),
                  onChanged: (v) => setState(() => _dragValue = v.round()),
                  onChangeEnd: (v) => _stepTo(v.round()),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: widget.increaseTooltip,
            icon: const Icon(Icons.add),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            onPressed: shown < widget.max ? () => _stepTo(shown + 1) : null,
          ),
        ],
      ),
    );
  }
}

class _SteppedSliderTrackShape extends RoundedRectSliderTrackShape {
  final int min;
  final int max;
  final int emphasizedValue;
  final List<int> tickValues;
  final Map<int, String> tickLabels;

  const _SteppedSliderTrackShape({
    required this.min,
    required this.max,
    required this.emphasizedValue,
    required this.tickValues,
    required this.tickLabels,
  });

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
    final span = (max - min).toDouble();

    for (final step in tickValues) {
      final fraction = span > 0 ? (step - min) / span : 0.0;
      final x = rect.left + fraction * rect.width;
      final isEmphasized = step == emphasizedValue;
      canvas.drawLine(
        Offset(x, rect.bottom + (isEmphasized ? 3 : 5)),
        Offset(x, rect.bottom + (isEmphasized ? 13 : 9)),
        isEmphasized ? midPaint : minorPaint,
      );
      final label = tickLabels[step];
      if (label != null) {
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(
              color: isEmphasized ? Palette.accent : Palette.muted,
              fontSize: 9.5,
              fontWeight: isEmphasized ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, rect.bottom + 14));
      }
    }
  }
}
