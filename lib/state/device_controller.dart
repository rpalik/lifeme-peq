import 'package:flutter/foundation.dart';

import '../core/walkplay.dart';
import '../hid/hid.dart';
import 'eq_model.dart';
import 'settings.dart';

/// The dongle side: device list, which device to talk to, and the slot
/// fields. Errors are thrown to the caller, which reports them.
class DeviceController extends ChangeNotifier {
  final HidBackend backend;
  final void Function(String) log;
  final Settings? _settings;

  DeviceController(this.backend, this.log, {Settings? settings})
    : _settings = settings,
      volumeText = '${settings?.volume ?? defaultVolume}';

  List<HidDeviceInfo> devices = [];
  HidDeviceInfo? selected;

  /// The device the last action ran on (it may have been found by VID/PID
  /// rather than selected).
  HidDeviceInfo? lastUsed;
  bool loaded = false;

  // Kept as typed text, parsed at use (hex VID/PID accepted).
  String vidText = '0x${hex4(walkplayVendorId)}';
  String pidText = '';
  String pushSlotText = '0';
  String enableSlotText = '0';
  String volumeText;

  /// Active DAC filter and gain read from (or written to) the device. Null
  /// means unknown or a failed read/write, so no marker is displayed.
  DacFilter? activeFilter;
  DacGain? activeGain;
  String? _dacProductName;
  bool dacBusy = false;

  int get pushSlot => parseIntText(pushSlotText, 0)!;
  int get enableSlot => parseIntText(enableSlotText, 0)!;

  /// Parsed integer volume 0..100, falling back to [defaultVolume] (50) on any invalid value.
  int get volume => parseValidVolume(volumeText);

  /// Product name of the target device, used to determine 2 vs 3 gain levels.
  String? get activeProductName =>
      selected?.product ??
      _dacProductName ??
      lastUsed?.product ??
      (devices.length == 1 ? devices.first.product : null);

  List<DacGain> get gainOptions => DacGain.optionsFor(activeProductName);

  /// Null when HID works here, else why it doesn't.
  String? get unavailableReason => backend.unavailableReason;

  /// "VID:PID" of the device the slot fields refer to: the selected one,
  /// else the typed VID/PID, else the last one used; null while unknown.
  String? get deviceKey {
    final d = selected;
    if (d != null) return keyOf(d);
    final pid = parseIntText(pidText);
    if (pid != null) {
      return '${hex4(parseIntText(vidText, walkplayVendorId)!)}:${hex4(pid)}';
    }
    final used = lastUsed;
    return used != null ? keyOf(used) : null;
  }

  static String keyOf(HidDeviceInfo d) =>
      '${hex4(d.vendorId)}:${hex4(d.productId)}';

  void setText({
    String? vid,
    String? pid,
    String? pushSlot,
    String? enableSlot,
    String? volume,
  }) {
    vidText = vid ?? vidText;
    pidText = pid ?? pidText;
    pushSlotText = pushSlot ?? pushSlotText;
    enableSlotText = enableSlot ?? enableSlotText;
    if (volume != null) {
      volumeText = volume;
      _settings?.update(volume: this.volume);
    }
    notifyListeners();
  }

  /// Validate [volumeText] (0..100, fallback 50), normalize the field if
  /// needed, and persist the value to settings.
  int normalizeVolume() {
    final valid = volume;
    final text = '$valid';
    if (volumeText != text) {
      volumeText = text;
      notifyListeners();
    }
    _settings?.update(volume: valid);
    return valid;
  }

  Future<void> refresh() async {
    selected = null; // the old pick may be unplugged by now
    devices = [];
    loaded = false;
    notifyListeners();
    try {
      if (unavailableReason == null) {
        devices = (await backend.enumerate())
            .where((d) => isLifemeDeviceName(d.product))
            .toList();
      }
      if (devices.isEmpty) {
        activeFilter = null;
        activeGain = null;
        _dacProductName = null;
      }
    } finally {
      loaded = true;
      notifyListeners();
    }
  }

  /// Browsers: let the user pick the dongle, which grants access to it.
  Future<void> requestAccess() => backend.requestAccess(walkplayVendorId);

  void select(HidDeviceInfo d) {
    final changed = selected?.path != d.path;
    selected = d;
    vidText = '0x${hex4(d.vendorId)}';
    pidText = '0x${hex4(d.productId)}';
    if (changed) {
      activeFilter = null;
      activeGain = null;
      _dacProductName = d.product;
    }
    notifyListeners();
  }

  void setDacBusy(bool busy) {
    if (dacBusy == busy) return;
    dacBusy = busy;
    notifyListeners();
  }

  void updateDacState({
    DacFilter? filter,
    bool clearFilter = false,
    DacGain? gain,
    bool clearGain = false,
    String? productName,
  }) {
    if (clearFilter) {
      activeFilter = null;
    } else if (filter != null) {
      activeFilter = filter;
    }
    if (clearGain) {
      activeGain = null;
    } else if (gain != null) {
      activeGain = gain;
    }
    if (productName != null && productName.isNotEmpty) {
      _dacProductName = productName;
    }
    notifyListeners();
  }

  /// Open the selected device (else by VID/PID, else the first with the
  /// VID), run [action] on it and close it again.
  Future<T> withDevice<T>(
    Future<T> Function(WalkplayDevice dev, HidDeviceInfo info) action,
  ) async {
    final reason = unavailableReason;
    if (reason != null) throw StateError(reason);
    final info =
        selected ??
        await _find(
          parseIntText(vidText, walkplayVendorId)!,
          parseIntText(pidText),
        );
    final conn = await backend.open(info);
    if (!identical(lastUsed, info)) {
      lastUsed = info;
      notifyListeners();
    }
    try {
      return await action(
        WalkplayDevice(
          conn,
          log,
          productId: info.productId,
          productName: info.product,
        ),
        info,
      );
    } finally {
      await conn.close();
    }
  }

  Future<HidDeviceInfo> _find(int vid, int? pid) async {
    final all = (await backend.enumerate())
        .where((d) => isLifemeDeviceName(d.product))
        .toList();
    var candidates = all
        .where((d) => d.vendorId == vid && (pid == null || d.productId == pid))
        .toList();
    if (candidates.isEmpty && vid == walkplayVendorId && pid == null) {
      candidates = all;
    }
    if (candidates.isEmpty) {
      throw StateError(
        'No Lifeme HID device found with vendor id 0x${hex4(vid)}'
        '${pid != null ? ' and product id 0x${hex4(pid)}' : ''}. '
        '${backend.needsAccessRequest ? 'Click Connect Device to choose it' : 'Refresh the device list, or set VID/PID manually'}.',
      );
    }
    if (candidates.length > 1 && pid == null) {
      final names = candidates
          .map((d) => '0x${hex4(d.productId)} (${d.product})')
          .join(', ');
      log(
        'Warning: multiple Lifeme devices/interfaces found ($names). '
        'Using the first one. Select a specific device in the list, or set PID.',
      );
    }
    return candidates.first;
  }
}
