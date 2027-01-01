import 'package:flutter/material.dart';

import '../../core/band.dart';
import '../../core/walkplay.dart';
import '../../hid/hid.dart';
import '../../state/device_controller.dart';
import '../../state/profile_library.dart';
import '../dialogs.dart';
import '../format.dart';
import '../task_host.dart';
import '../theme.dart';

/// Talking to the dongle, with the confirmations and error reporting around
/// it. Pushes and pulls are recorded in the library's slot map.
class DeviceCommands {
  final TaskHost host;
  final DeviceController device;
  final ProfileLibrary library;
  bool _dacControlsVisible = false;
  bool _volumeWriteRunning = false;
  int? _queuedVolume;
  bool _balanceWriteRunning = false;
  int? _queuedBalance;

  DeviceCommands(this.host, this.device, this.library);

  void _log(String s) => host.model.log(s);

  void setDacControlsVisible(bool visible) {
    _dacControlsVisible = visible;
  }

  Future<void> refresh() async {
    await host.runTask(device.refresh);
    if (device.devices.isNotEmpty) {
      if (_dacControlsVisible) {
        await loadFilterAndGain();
      }
      await loadActivePreset();
      await loadVolume();
    }
  }

  Future<void> selectDevice(HidDeviceInfo d) async {
    device.select(d);
    if (_dacControlsVisible) {
      await loadFilterAndGain();
    }
    await loadActivePreset();
    await loadVolume();
  }

  Future<void> connect() async {
    await host.runTask(device.requestAccess);
    await refresh();
  }

  /// Read the firmware version and active slot, and show them.
  Future<void> getSlot() async {
    final result = await host.runTask(
      () => device.withDevice((dev, d) async => (await dev.getInfo(), d)),
      error: ('Device Info', 'Could not read the device'),
    );
    if (result == null || !host.context.mounted) return;
    final (info, d) = result;
    final preset = EqPreset.fromTag(info.slot);
    final slot = info.slot < 0
        ? 'unknown'
        : '${info.slot}${preset != null ? ' (${preset.label})' : ''}';
    final lines = [
      'Device: ${d.product.isEmpty ? 'unnamed' : d.product} '
          '(0x${hex4(d.vendorId)}:0x${hex4(d.productId)})',
      'Firmware version: ${info.version.isEmpty ? 'unknown' : info.version}',
      'Active EQ slot: $slot',
    ];
    if (info.slot >= 0) {
      for (final (s, record) in library.slotsOf(DeviceController.keyOf(d))) {
        if (s != info.slot) continue;
        lines.add(
          'Last written/read: ${record.profile ?? 'an unsaved EQ'} '
          '(${formatWhen(record.at)})',
        );
      }
    }
    await showInfo(host.context, 'Device Info', lines.join('\n'));
  }

  Future<void> loadFromDevice() async {
    final model = host.model;
    if (!await askYesNo(
      host.context,
      'Load EQ from Device',
      'Load EQ from device? This will replace all current filters.',
    )) {
      return;
    }
    final max = host.settings.maxFilters;
    final buffer = host.settings.bufferDb;
    final pulled = await host.runTask(
      () => device.withDevice(
        (dev, info) async => (
          await dev.pull(
            max,
            slotHint: await dev.getCurrentSlot(),
            bufferDb: buffer,
          ),
          info,
        ),
      ),
    );
    if (pulled == null) return;
    final (result, info) = pulled;
    final deviceKey = DeviceController.keyOf(info);
    model.setFilters(result.filters, result.preamp);
    if (result.volume != null) {
      device.setText(volume: '${sanitizeVolume(result.volume)}');
    }
    final detected = EqPreset.detect(result.currentSlot, result.filters);
    device.updateDacState(
      preset: detected,
      clearPreset: detected == null,
      productName: info.product,
    );
    if (detected == EqPreset.user) {
      device.cacheUserBands(deviceKey, result.filters);
    }
    if (result.currentSlot >= 0) {
      final saved = library.matching(
        model.preampDb,
        model.filters,
        asStored: true,
      );
      library.recordSlot(deviceKey, result.currentSlot, saved?.name);
      if (saved != null) {
        _log('Slot ${result.currentSlot} holds "${saved.name}"');
      }
    }
  }

  /// Push the EQ; true after a successful push. [confirm] false when the
  /// user already chose to push (the quit dialog).
  Future<bool> push({bool confirm = true}) async {
    final model = host.model;
    final context = host.context;
    if (model.filters.isEmpty) {
      await showInfo(context, 'No Filters', 'Add at least one EQ band first.');
      return false;
    }
    final slot = EqPreset.user.tag;
    if (confirm &&
        !await askYesNo(
          context,
          'Push EQ to Device',
          'Switch device to USER and push ${model.filters.length} band(s)? '
              'This overwrites the USER EQ on the device.',
        )) {
      return false;
    }
    if (!context.mounted) return false;
    final preamp = model.preampDb;
    final buffer = host.settings.bufferDb;
    final max = host.settings.maxFilters;
    final count = model.filters.length;

    if (count > max &&
        await askChoice<String>(
              context,
              'Too Many Bands',
              'You have $count EQ bands, but the device is set to support '
                  'only $max filter slot(s) (Settings → Max filters).\n\n'
                  'Only the first $max band(s) would be written to the device '
                  '— the rest would be silently dropped.\n\n'
                  'Reduce your EQ to $max band(s), correct \'Max filters\' to '
                  'match your device, or push anyway (will break your EQ).',
              [
                ('Cancel', null, ButtonKind.normal),
                ('Push Anyway', 'push', ButtonKind.danger),
              ],
              focus: 'Cancel',
            ) !=
            'push') {
      return false;
    }

    final saved = library.matching(preamp, model.filters);
    final trimmed = model.filters.length > max ? model.filters.sublist(0, max) : model.filters;
    final filters = padForPush(trimmed, max);
    final volume = device.normalizeVolume();
    final product = await host.runTask(
      () => device.withDevice((dev, info) async {
        final current = await dev.getCurrentSlot();
        if (current != slot) {
          await dev.enablePeq(true, slot);
          _log('Switched device to USER (tag $slot) before pushing EQ');
        }
        await dev.push(
          slot,
          preamp,
          filters,
          bufferDb: buffer,
          volume: volume,
          activateSlot: true,
        );
        final key = DeviceController.keyOf(info);
        device.cacheUserBands(key, filters);
        _log(
          'EQ pushed to USER (slot $slot, ${filters.length} slots)'
          '${saved != null ? ': "${saved.name}"' : ''}',
        );
        library.recordSlot(key, slot, saved?.name);
        return info.product;
      }),
    );
    if (product != null) {
      device.updateDacState(preset: EqPreset.user, productName: product);
      return true;
    }
    return false;
  }

  /// Read the active EQ preset silently (clearing highlight if unknown).
  Future<void> loadActivePreset() async {
    if (device.eqBusy) return;
    device.setEqBusy(true);
    try {
      final max = host.settings.maxFilters;
      final read = await device.withDevice((dev, info) async {
        final preset = await dev.readEqPreset(maxFilters: max);
        return (preset: preset, product: info.product);
      });
      if (read.preset != null) {
        _log('Active EQ preset: ${read.preset!.label}');
      }
      device.updateDacState(
        preset: read.preset,
        clearPreset: read.preset == null,
        productName: read.product,
      );
    } catch (e) {
      _log('Could not read active EQ preset: ${errorText(e)}');
      device.updateDacState(clearPreset: true);
    } finally {
      device.setEqBusy(false);
    }
  }

  /// Switch only the active EQ preset on the device without altering volume,
  /// DAC filter, or DAC gain. Caches USER bands before switching away.
  Future<void> setEqPreset(EqPreset preset) async {
    if (device.eqBusy) return;
    device.setEqBusy(true);
    try {
      final max = host.settings.maxFilters;
      final buffer = host.settings.bufferDb;
      final product = await device.withDevice((dev, info) async {
        final key = DeviceController.keyOf(info);
        if (preset != EqPreset.user &&
            device.cachedUserBandsFor(key) == null &&
            (await dev.getCurrentSlot()) == EqPreset.user.tag) {
          final currentUser = await dev.pull(
            max,
            slotHint: EqPreset.user.tag,
            bufferDb: buffer,
          );
          device.cacheUserBands(key, currentUser.filters);
        }
        await dev.writeEqPreset(
          preset,
          userBands: device.cachedUserBandsFor(key),
          maxFilters: max,
        );
        return info.product;
      });
      _log('Active EQ preset set to ${preset.label}');
      device.updateDacState(preset: preset, productName: product);
    } catch (e) {
      final text = errorText(e);
      _log('ERROR: $text');
      device.updateDacState(clearPreset: true);
      if (host.context.mounted) {
        ScaffoldMessenger.of(
          host.context,
        ).showSnackBar(SnackBar(content: Text(text)));
      }
    } finally {
      device.setEqBusy(false);
    }
  }

  /// Read the DAC's hardware volume (0..100) silently for slider sync.
  Future<void> loadVolume() async {
    if (_volumeWriteRunning || _queuedVolume != null) return;
    try {
      final read = await device.withDevice((dev, info) async {
        if (!isLifemeDevice(
          productId: info.productId,
          productName: info.product,
        )) {
          return null;
        }
        final vol = await _readProp(dev, 'hardware volume', dev.readVolume);
        if (vol == null) return null;
        return (volume: sanitizeVolume(vol), product: info.product);
      });
      if (read == null || _volumeWriteRunning || _queuedVolume != null) return;
      _log('Hardware volume: ${read.volume}');
      device.setText(volume: '${read.volume}');
      device.updateDacState(productName: read.product);
    } catch (e) {
      _log('Could not read hardware volume: ${errorText(e)}');
    }
  }

  /// Write hardware volume (0..100) to the DAC in isolation from PEQ, EQ
  /// preset, filter, gain, and LED. Coalesces rapid +/- adjustments so the
  /// latest value is always committed.
  Future<void> setVolume(int target) async {
    final safe = sanitizeVolume(target);
    device.setText(volume: '$safe');
    _queuedVolume = safe;
    if (_volumeWriteRunning) return;
    _volumeWriteRunning = true;
    device.setVolumeBusy(true);
    try {
      while (_queuedVolume != null) {
        final next = _queuedVolume!;
        _queuedVolume = null;
        final product = await device.withDevice((dev, info) async {
          if (!isLifemeDevice(
            productId: info.productId,
            productName: info.product,
          )) {
            throw StateError('Device does not support hardware volume writes.');
          }
          await dev.writeVolume(next);
          return info.product;
        });
        _log('Hardware volume set to $next');
        device.updateDacState(productName: product);
      }
    } catch (e) {
      _queuedVolume = null;
      final text = errorText(e);
      _log('ERROR: $text');
      if (host.context.mounted) {
        ScaffoldMessenger.of(
          host.context,
        ).showSnackBar(SnackBar(content: Text(text)));
      }
    } finally {
      _volumeWriteRunning = false;
      device.setVolumeBusy(false);
    }
  }

  Future<T?> _readProp<T>(
    WalkplayDevice dev,
    String name,
    Future<T?> Function() fn,
  ) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await fn();
      } catch (e) {
        if (attempt == 1) {
          _log('Could not read $name: ${errorText(e)}');
        } else if (dev.dacReconfigSettle > Duration.zero) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
    }
    return null;
  }

  /// Read the active DAC filter, gain mode, channel balance, and LED state
  /// silently (clearing markers/state if unavailable). Used when opening
  /// Filters & Gain or the mobile Device tab.
  Future<void> loadFilterAndGain() async {
    if (device.dacBusy) return;
    device.setDacBusy(true);
    try {
      final read = await device.withDevice((dev, info) async {
        final settle = dev.dacReconfigSettle > Duration.zero;
        final filter = await _readProp(dev, 'DAC filter', dev.readDacFilter);
        if (settle) await Future<void>.delayed(const Duration(milliseconds: 20));
        final gain = await _readProp(
          dev,
          'DAC gain',
          () => dev.readGainMode(productName: info.product),
        );
        if (settle) await Future<void>.delayed(const Duration(milliseconds: 20));
        final balance = _balanceWriteRunning || _queuedBalance != null
            ? device.activeBalance
            : await _readProp(dev, 'DAC channel balance', dev.readBalance);
        if (settle) await Future<void>.delayed(const Duration(milliseconds: 20));
        final led = await _readProp(dev, 'DAC LED state', dev.readLed);
        return (
          filter: filter,
          gain: gain,
          balance: balance,
          led: led,
          product: info.product,
        );
      });
      if (read.filter != null) {
        _log('DAC filter: ${read.filter!.label}');
      }
      if (read.gain != null) {
        _log('DAC gain: ${read.gain!.label}');
      }
      if (read.balance != null) {
        _log('DAC balance: ${formatBalance(read.balance!)}');
      }
      if (read.led != null) {
        _log('DAC LED: ${read.led! ? 'ON' : 'OFF'}');
      }
      final keepBalance = _balanceWriteRunning || _queuedBalance != null;
      device.updateDacState(
        filter: read.filter,
        clearFilter: read.filter == null,
        gain: read.gain,
        clearGain: read.gain == null,
        balance: keepBalance ? null : read.balance,
        clearBalance: !keepBalance && read.balance == null,
        led: read.led,
        clearLed: read.led == null,
        productName: read.product,
      );
    } catch (e) {
      _log('Could not read filter/gain/balance/LED: ${errorText(e)}');
      device.updateDacState(
        clearFilter: true,
        clearGain: true,
        clearBalance: !(_balanceWriteRunning || _queuedBalance != null),
        clearLed: true,
      );
    } finally {
      device.setDacBusy(false);
    }
  }

  /// Write hardware L/R channel balance (`-12` = L12 .. `0` .. `+12` = R12) in
  /// isolation from PEQ, EQ preset, volume, filter, gain, and LED. Coalesces
  /// rapid +/- adjustments so the latest target is always committed.
  Future<void> setBalance(int target) async {
    final safe = sanitizeBalance(target);
    device.updateDacState(balance: safe);
    _queuedBalance = safe;
    if (_balanceWriteRunning) return;
    _balanceWriteRunning = true;
    device.setBalanceBusy(true);
    try {
      while (_queuedBalance != null) {
        final next = _queuedBalance!;
        _queuedBalance = null;
        final product = await device.withDevice((dev, info) async {
          await dev.writeBalance(next);
          return info.product;
        });
        _log('DAC balance set to ${formatBalance(next)}');
        device.updateDacState(balance: next, productName: product);
      }
    } catch (e) {
      _queuedBalance = null;
      final text = errorText(e);
      _log('ERROR: $text');
      device.updateDacState(clearBalance: true);
      if (host.context.mounted) {
        ScaffoldMessenger.of(
          host.context,
        ).showSnackBar(SnackBar(content: Text(text)));
      }
    } finally {
      _balanceWriteRunning = false;
      device.setBalanceBusy(false);
    }
  }

  /// Switch the DAC LED indicator; updates state on success or clears on
  /// failure.
  Future<void> setLedEnabled(bool enabled) async {
    if (device.dacBusy) return;
    device.setDacBusy(true);
    try {
      final product = await device.withDevice((dev, info) async {
        await dev.writeLed(enabled);
        return info.product;
      });
      _log('DAC LED set to ${enabled ? 'ON' : 'OFF'}');
      device.updateDacState(led: enabled, productName: product);
    } catch (e) {
      final text = errorText(e);
      _log('ERROR: $text');
      device.updateDacState(clearLed: true);
      if (host.context.mounted) {
        ScaffoldMessenger.of(
          host.context,
        ).showSnackBar(SnackBar(content: Text(text)));
      }
    } finally {
      device.setDacBusy(false);
    }
  }

  /// Switch the DAC filter; moves marker on success or hides it on failure.
  Future<void> setDacFilter(DacFilter filter) async {
    if (device.dacBusy) return;
    device.setDacBusy(true);
    try {
      final product = await device.withDevice((dev, info) async {
        await dev.writeDacFilter(filter);
        return info.product;
      });
      _log('DAC filter set to ${filter.label}');
      device.updateDacState(filter: filter, productName: product);
    } catch (e) {
      final text = errorText(e);
      _log('ERROR: $text');
      device.updateDacState(clearFilter: true);
      if (host.context.mounted) {
        ScaffoldMessenger.of(
          host.context,
        ).showSnackBar(SnackBar(content: Text(text)));
      }
    } finally {
      device.setDacBusy(false);
    }
  }

  /// Switch the DAC gain mode; moves marker on success or hides it on failure.
  Future<void> setDacGain(DacGain gain) async {
    if (device.dacBusy) return;
    device.setDacBusy(true);
    try {
      final product = await device.withDevice((dev, info) async {
        await dev.writeGainMode(gain, productName: info.product);
        return info.product;
      });
      _log('DAC gain set to ${gain.label}');
      device.updateDacState(gain: gain, productName: product);
    } catch (e) {
      final text = errorText(e);
      _log('ERROR: $text');
      device.updateDacState(clearGain: true);
      if (host.context.mounted) {
        ScaffoldMessenger.of(
          host.context,
        ).showSnackBar(SnackBar(content: Text(text)));
      }
    } finally {
      device.setDacBusy(false);
    }
  }
}
