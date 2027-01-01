import 'package:flutter/material.dart';

import '../../../core/walkplay.dart';
import '../../../state/device_controller.dart';
import '../../commands/device_commands.dart';
import '../../theme.dart';
import '../../widgets/section.dart';
import '../../widgets/stepped_slider.dart';
import '../home_controller.dart';

/// Desktop screen for switching hardware DAC filters and gain levels.
class FiltersGainPage extends StatefulWidget {
  final DeviceController device;
  final DeviceCommands commands;

  const FiltersGainPage({
    super.key,
    required this.device,
    required this.commands,
  });

  @override
  State<FiltersGainPage> createState() => _FiltersGainPageState();
}

class _FiltersGainPageState extends State<FiltersGainPage> {
  @override
  void initState() {
    super.initState();
    widget.commands.setDacControlsVisible(true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.commands.loadFilterAndGain();
    });
  }

  @override
  void dispose() {
    widget.commands.setDacControlsVisible(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Filters & Gain')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            FiltersSection(device: widget.device, commands: widget.commands),
            const SizedBox(height: 12),
            GainSection(device: widget.device, commands: widget.commands),
            const SizedBox(height: 12),
            BalanceSection(device: widget.device, commands: widget.commands),
            const SizedBox(height: 12),
            LedSection(device: widget.device, commands: widget.commands),
          ],
        ),
      ),
    ),
  );
}

/// Groupbox for selecting the DAC reconstruction filter.
class FiltersSection extends StatelessWidget {
  final DeviceController? device;
  final DeviceCommands? commands;

  const FiltersSection({super.key, this.device, this.commands});

  @override
  Widget build(BuildContext context) {
    final home = device == null || commands == null
        ? HomeScope.of(context)
        : null;
    final dev = device ?? home!.device;
    final cmd = commands ?? home!.deviceCommands;
    return _OptionGroupSection<DacFilter>(
      title: 'Filters',
      device: dev,
      optionsOf: (_) => DacFilter.values,
      activeOf: (d) => d.activeFilter,
      labelOf: (f) => f.label,
      onSelect: cmd.setDacFilter,
    );
  }
}

/// Groupbox for selecting the DAC output gain level.
class GainSection extends StatelessWidget {
  final DeviceController? device;
  final DeviceCommands? commands;

  const GainSection({super.key, this.device, this.commands});

  @override
  Widget build(BuildContext context) {
    final home = device == null || commands == null
        ? HomeScope.of(context)
        : null;
    final dev = device ?? home!.device;
    final cmd = commands ?? home!.deviceCommands;
    return _OptionGroupSection<DacGain>(
      title: 'Gain',
      device: dev,
      optionsOf: (d) => d.gainOptions,
      activeOf: (d) => d.activeGain,
      labelOf: (g) => g.label,
      onSelect: cmd.setDacGain,
    );
  }
}

/// Groupbox for adjusting L/R DAC channel balance (-12 = L12 .. 0 .. +12 = R12).
/// Dragging writes only on release; `-`/`+` step immediately.
class BalanceSection extends StatelessWidget {
  final DeviceController? device;
  final DeviceCommands? commands;

  const BalanceSection({super.key, this.device, this.commands});

  static const _ticks = [-12, -9, -6, -3, 0, 3, 6, 9, 12];
  static const _tickLabels = {
    -maxBalanceSteps: 'L$maxBalanceSteps',
    0: '0',
    maxBalanceSteps: 'R$maxBalanceSteps',
  };

  @override
  Widget build(BuildContext context) {
    final home = device == null || commands == null
        ? HomeScope.of(context)
        : null;
    final dev = device ?? home!.device;
    final cmd = commands ?? home!.deviceCommands;
    return ListenableBuilder(
      listenable: dev,
      builder: (context, _) {
        final active = dev.activeBalance;
        return SteppedSliderSection(
          title: 'Channel Balance',
          value: active ?? 0,
          min: -maxBalanceSteps,
          max: maxBalanceSteps,
          emphasizedValue: 0,
          tickValues: _ticks,
          tickLabels: _tickLabels,
          valueLabel: formatBalance,
          valueKnown: active != null,
          busy: dev.dacBusy || dev.balanceBusy,
          decreaseTooltip: 'Shift balance left',
          increaseTooltip: 'Shift balance right',
          onCommit: cmd.setBalance,
        );
      },
    );
  }
}

/// Groupbox for toggling the DAC LED indicator.
class LedSection extends StatelessWidget {
  final DeviceController? device;
  final DeviceCommands? commands;

  const LedSection({super.key, this.device, this.commands});

  @override
  Widget build(BuildContext context) {
    final home = device == null || commands == null
        ? HomeScope.of(context)
        : null;
    final dev = device ?? home!.device;
    final cmd = commands ?? home!.deviceCommands;
    return ListenableBuilder(
      listenable: dev,
      builder: (context, _) {
        final active = dev.activeLed;
        final busy = dev.dacBusy;
        return Section(
          title: 'LED',
          padding: EdgeInsets.zero,
          trailing: busy
              ? const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                )
              : null,
          child: SwitchListTile(
            title: const Text('LED indicator'),
            subtitle: active == null ? const Text('Status unknown') : null,
            value: active ?? false,
            onChanged: busy ? null : cmd.setLedEnabled,
          ),
        );
      },
    );
  }
}

class _OptionGroupSection<T> extends StatelessWidget {
  final String title;
  final DeviceController device;
  final List<T> Function(DeviceController) optionsOf;
  final T? Function(DeviceController) activeOf;
  final String Function(T) labelOf;
  final void Function(T) onSelect;

  const _OptionGroupSection({
    required this.title,
    required this.device,
    required this.optionsOf,
    required this.activeOf,
    required this.labelOf,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: device,
    builder: (context, _) {
      final options = optionsOf(device);
      final active = activeOf(device);
      final busy = device.dacBusy;
      return Section(
        title: title,
        padding: const EdgeInsets.symmetric(vertical: 4),
        trailing: busy
            ? const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 1.8),
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final option in options)
              _OptionRow(
                label: labelOf(option),
                selected: option == active,
                enabled: !busy,
                onTap: () => onSelect(option),
              ),
          ],
        ),
      );
    },
  );
}

class _OptionRow extends StatelessWidget {
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _OptionRow({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: enabled ? onTap : null,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: selected
                ? const Icon(Icons.check, size: 16, color: Palette.accent)
                : null,
          ),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: selected ? Palette.accent : Palette.ink,
                fontWeight: selected ? FontWeight.w600 : null,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
