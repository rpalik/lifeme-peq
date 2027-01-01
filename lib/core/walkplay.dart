/// Device protocol (Lifeme HID), ported from logic/eqloader.py.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../hid/hid.dart';
import 'band.dart';
import 'dsp.dart';

const walkplayVendorId = 0x3302;
const meizuHs1ProProductId = 0x43D7;
const meizuHs1ProductId = 0x43D8;
const lifemeProductIds = {meizuHs1ProProductId, meizuHs1ProductId};

bool isLifemeDeviceName(String? productName) =>
    productName != null && productName.toLowerCase().contains('lifeme');

bool isProDeviceName(String? productName) =>
    productName != null && productName.toLowerCase().contains('pro');

bool isLifemeDevice({int? productId, String? productName}) =>
    (productId != null && lifemeProductIds.contains(productId)) ||
    isLifemeDeviceName(productName);

const reportId = 0x4B;
const _read = 0x80;
const _write = 0x01;
const _end = 0x00;
const reportLength = 64;

const cmdFlashEq = 0x01;
const cmdGlobalGain = 0x03;
const cmdCommit = 0x04;
const cmdPeqValues = 0x09;
const cmdTempWrite = 0x0A;
const cmdVersion = 0x0C;
const cmdDacFilter = 0x11;
const cmdBalance = 0x16;
const cmdLed = 0x18;
const cmdGainMode = 0x19;
const defaultDacReconfigSettle = Duration(milliseconds: 700);
const maxBalanceSteps = 12;

/// Hardware DAC digital interpolation filters, in UI display order.
enum DacFilter {
  fastLl(1, 'FAST-LL'),
  fastPc(2, 'FAST-PC'),
  slowLl(3, 'SLOW-LL'),
  slowPc(4, 'SLOW-PC'),
  nonOs(5, 'NON OS');

  final int code;
  final String label;
  const DacFilter(this.code, this.label);

  static DacFilter? fromCode(int code) {
    for (final f in values) {
      if (f.code == code) return f;
    }
    return null;
  }
}

/// Hardware DAC output gain levels. Devices with "Pro" in their name support
/// Low, Medium, High (0, 1, 2); non-Pro devices support Low, High (0, 1).
enum DacGain {
  low('Low'),
  medium('Medium'),
  high('High');

  final String label;
  const DacGain(this.label);

  static List<DacGain> optionsFor(String? productName) =>
      isProDeviceName(productName)
      ? const [low, medium, high]
      : const [low, high];

  int codeFor(String? productName) => switch (this) {
    low => 0,
    medium => 1,
    high => isProDeviceName(productName) ? 2 : 1,
  };

  static DacGain? fromCode(int code, String? productName) {
    if (isProDeviceName(productName)) {
      return switch (code) {
        0 => low,
        1 => medium,
        2 => high,
        _ => null,
      };
    }
    // Non-Pro HS1 firmware can report High as either 1 or 2 (matching Pro's
    // high code when initialized from the vendor app).
    return switch (code) {
      0 => low,
      1 || 2 => high,
      _ => null,
    };
  }
}

/// Hardware EQ preset modes on Lifeme HS1 / HS1 Pro (stored in cmd 0x09 tag).
/// Tag 0x05 is unused on tested firmware; USER is writable at tag 0x08.
enum EqPreset {
  flat(0x00, 'FLAT', [
    (50.0, 0.75, 0.0),
    (200.0, 0.75, 0.0),
    (500.0, 0.75, 0.0),
    (1000.0, 0.75, 0.0),
    (2000.0, 0.75, 0.0),
    (4000.0, 0.75, 0.0),
    (8000.0, 0.75, 0.0),
    (16000.0, 0.75, 0.0),
  ]),
  pop(0x01, 'POP', [
    (50.0, 0.65, 6.0),
    (125.0, 0.75, -3.0),
    (250.0, 0.75, -2.0),
    (500.0, 0.75, 5.0),
    (1000.0, 0.75, 4.0),
    (2000.0, 0.75, -4.0),
    (4000.0, 0.75, -3.0),
    (10000.0, 0.60, 8.0),
  ]),
  rock(0x02, 'ROCK', [
    (50.0, 0.65, 6.0),
    (125.0, 0.75, 2.0),
    (250.0, 0.75, 1.0),
    (500.0, 0.75, -3.0),
    (1000.0, 0.75, -4.0),
    (2000.0, 0.75, 2.0),
    (4000.0, 0.75, 1.0),
    (10000.0, 0.60, 6.0),
  ]),
  voice(0x03, 'VOICE', [
    (50.0, 0.65, -6.0),
    (125.0, 0.75, -4.0),
    (250.0, 0.75, -3.0),
    (500.0, 0.75, 3.0),
    (1000.0, 0.75, 4.0),
    (2000.0, 0.75, 5.0),
    (4000.0, 0.75, 4.0),
    (10000.0, 0.60, -5.0),
  ]),
  bass(0x04, 'BASS', [
    (31.0, 0.75, 3.0),
    (62.0, 0.75, 3.0),
    (125.0, 0.75, 5.0),
    (250.0, 0.75, 3.0),
    (500.0, 0.75, 0.0),
    (1000.0, 0.75, -1.0),
    (2000.0, 0.75, -1.0),
    (4000.0, 0.75, -1.0),
  ]),
  movie(0x06, 'MOVIE', [
    (50.0, 0.65, 3.0),
    (125.0, 0.75, 4.0),
    (250.0, 0.60, 5.0),
    (500.0, 0.75, 2.0),
    (1000.0, 0.75, 0.0),
    (4000.0, 0.75, 4.0),
    (6000.0, 0.12, 2.0),
    (8000.0, 0.60, 4.8),
  ]),
  game(0x07, 'GAME', [
    (50.0, 0.60, -7.0),
    (125.0, 0.75, 5.0),
    (250.0, 0.75, 4.0),
    (500.0, 0.75, 3.0),
    (1000.0, 0.75, 4.0),
    (2000.0, 0.75, 4.0),
    (4000.0, 0.75, 4.0),
    (8000.0, 0.75, 4.0),
  ]),
  user(0x08, 'USER', [
    (50.0, 0.75, 0.0),
    (200.0, 0.75, 0.0),
    (500.0, 0.75, 0.0),
    (1000.0, 0.75, 0.0),
    (2000.0, 0.75, 0.0),
    (4000.0, 0.75, 0.0),
    (8000.0, 0.75, 0.0),
    (16000.0, 0.75, 0.0),
  ]);

  final int tag;
  final String label;
  final List<(double, double, double)> _specs;
  const EqPreset(this.tag, this.label, this._specs);

  List<Band> get bands => [
    for (final (freq, q, gain) in _specs)
      Band(type: 'PK', freq: freq, gain: gain, q: q),
  ];

  static EqPreset? fromTag(int tag) {
    for (final p in values) {
      if (p.tag == tag) return p;
    }
    return null;
  }

  /// Resolve the active preset from hardware [tag] and optional [bands].
  /// Because legacy tools push custom EQs with tag 0, [flat] is only reported
  /// when pulled [bands] are also all flat (0 dB or disabled).
  static EqPreset? detect(int tag, [List<Band>? bands]) {
    final candidate = fromTag(tag);
    if (candidate != flat || bands == null) return candidate;
    final allFlat = bands.every(
      (b) => b.disabled == true || b.gain.abs() < 0.05,
    );
    return allFlat ? flat : null;
  }
}

const filterTypeToByte = {'LSQ': 1, 'PK': 2, 'HSQ': 3, 'LP': 4, 'HP': 5};
final byteToFilterType = {
  for (final e in filterTypeToByte.entries) e.value: e.key,
};

const defaultGlobalGainBuffer = -5.0;
const defaultMaxFilters = 8;
const defaultVolume = 50;

int sanitizeVolume(int? value, {int fallback = defaultVolume}) =>
    value != null && value >= 0 && value <= 100 ? value : fallback;

int parseValidVolume(String? text, {int fallback = defaultVolume}) =>
    sanitizeVolume(int.tryParse((text ?? '').trim()), fallback: fallback);

int sanitizeBalance(int? value, {int fallback = 0}) =>
    value != null ? value.clamp(-maxBalanceSteps, maxBalanceSteps) : fallback;

String formatBalance(int balance) {
  final v = sanitizeBalance(balance);
  if (v == 0) return '0';
  return v < 0 ? 'L${-v}' : 'R$v';
}

typedef Logger = void Function(String line);

List<int> _leBytes(num value, int length) {
  final v = pyRound(value.toDouble());
  return [for (var i = 0; i < length; i++) (v >> (8 * i)) & 0xFF];
}

/// The 20 coefficient bytes of one band, as the device expects them.
///
/// RBJ peaking biquad at [deviceSampleRate] (always a peaking design,
/// whatever the band's type, matching the vendor tool), as Q2.30 fixed point
/// words b0, b1, b2, -a1, -a2, little-endian.
List<int> computeIirFilter(double freq, double gain, double q) {
  final amp = math.sqrt(math.pow(10, gain / 20));
  final w0 = (freq * (2 * math.pi)) / deviceSampleRate;
  final alpha = math.sin(w0) / (2 * q);
  final a0 = alpha / amp + 1;
  final mid = (math.cos(w0) * -2) / a0;
  final b0 = (alpha * amp + 1) / a0;
  final b2 = (1 - alpha * amp) / a0;
  final a2 = (1 - alpha / amp) / a0;

  int q30(double x) => pyRound(x * (1 << 30));

  final words = [q30(b0), q30(mid), q30(b2), -q30(mid), -q30(a2)];
  return [
    for (final w in words)
      for (var i = 0; i < 4; i++) ((w & 0xFFFFFFFF) >> (8 * i)) & 0xFF,
  ];
}

/// PEQ_VALUES write packet for band [index] of [slot].
/// When [zeroCoefficients] is true, the 20-byte Q30 blob is zeroed like the
/// stock Lifeme app (the CB1200 DSP derives biquads from freq/Q/gain/type).
List<int> buildFilterPacket(
  int index,
  Band f,
  int slot, {
  bool zeroCoefficients = false,
}) => [
  _write, cmdPeqValues, 0x18, 0x00, index, 0x00, 0x00, //
  ...(zeroCoefficients
      ? const <int>[
          0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        ]
      : computeIirFilter(f.freq, f.gain, f.q)),
  ..._leBytes(f.freq, 2),
  ..._leBytes(pyRound(f.q * 256), 2),
  ..._leBytes(pyRound(f.gain * 256) & 0xFFFF, 2),
  filterTypeToByte[f.type] ?? 2, 0x00, slot, _end,
];

class PulledBand {
  final int index;
  final Band band;
  PulledBand(this.index, this.band);
}

PulledBand parseFilterPacket(List<int> packet) {
  final freq = (packet[27] | (packet[28] << 8)).toDouble();
  final q = pyRound((packet[29] | (packet[30] << 8)) / 256 * 100) / 100;
  var gainRaw = packet[31] | (packet[32] << 8);
  if (gainRaw > 32767) gainRaw -= 65536;
  final gain = pyRound(gainRaw / 256 * 100) / 100;
  final type = byteToFilterType[packet[33]] ?? 'PK';
  return PulledBand(
    packet[4],
    Band(
      type: type,
      freq: freq,
      gain: gain,
      q: q,
      disabled: isFilterDisabled(type, freq, gain, q),
    ),
  );
}

/// Gain register value (whole dB, <= 0) for [preamp].
///
/// The device already attenuates by the fixed [bufferDb] (-5 dB on the
/// Protocol Micro); the register only holds attenuation beyond that.
int preampToRegister(
  double preamp, [
  double bufferDb = defaultGlobalGainBuffer,
]) => pyRound(math.min(0, preamp - bufferDb));

/// Effective preamp the device applies for a gain register value.
double registerToPreamp(
  int register, [
  double bufferDb = defaultGlobalGainBuffer,
]) => register + bufferDb;

class PullResult {
  final int currentSlot;
  final int globalGain;
  final double preamp;
  final int? volume;
  final List<Band> filters;
  PullResult(
    this.currentSlot,
    this.globalGain,
    this.preamp,
    this.filters, {
    this.volume,
  });
}

Future<void> _sleep(int ms) => Future.delayed(Duration(milliseconds: ms));

/// One open Lifeme device.
class WalkplayDevice {
  final HidConnection conn;
  final Logger log;
  final int? productId;
  final String? productName;
  final Duration dacReconfigSettle;

  WalkplayDevice(
    this.conn,
    this.log, {
    this.productId,
    this.productName,
    this.dacReconfigSettle = defaultDacReconfigSettle,
  });

  bool get _usesVolumeRegister =>
      isLifemeDevice(productId: productId, productName: productName);

  Future<void> sendReport(List<int> packet) {
    final data = Uint8List(reportLength + 1);
    data[0] = reportId;
    for (var i = 0; i < math.min(packet.length, reportLength); i++) {
      data[i + 1] = packet[i] & 0xFF;
    }
    return conn.write(data);
  }

  Future<Uint8List?> _readReport([int timeoutMs = 200]) async {
    final data = await conn.read(Duration(milliseconds: timeoutMs));
    return data == null || data.isEmpty ? null : Uint8List.sublistView(data, 1);
  }

  /// Send an idempotent read [packet] and wait up to [timeout]s for
  /// [expectedCmd], retrying the request every ~500 ms if a packet is dropped.
  Future<Uint8List> _query(
    List<int> packet,
    int expectedCmd, [
    double timeout = 2.0,
    bool Function(Uint8List data)? match,
  ]) async {
    final deadline = DateTime.now().add(
      Duration(milliseconds: (timeout * 1000).round()),
    );
    while (DateTime.now().isBefore(deadline)) {
      await sendReport(packet);
      final attemptEnd = DateTime.now().add(const Duration(milliseconds: 500));
      final stop = attemptEnd.isBefore(deadline) ? attemptEnd : deadline;
      while (DateTime.now().isBefore(stop)) {
        final remaining = stop.difference(DateTime.now()).inMilliseconds;
        final data = await _readReport(math.min(200, math.max(1, remaining)));
        if (data != null &&
            data.length > 1 &&
            data[1] == expectedCmd &&
            (match == null || match(data))) {
          return data;
        }
      }
    }
    throw TimeoutException(
      'Timeout waiting for response to cmd 0x${hex2(expectedCmd)}',
    );
  }

  Future<Uint8List> waitForResponse(
    int expectedCmd, [
    double timeout = 2.0,
  ]) async {
    final deadline = DateTime.now().add(
      Duration(milliseconds: (timeout * 1000).round()),
    );
    while (DateTime.now().isBefore(deadline)) {
      final remaining = deadline.difference(DateTime.now()).inMilliseconds;
      final data = await _readReport(math.min(200, math.max(1, remaining)));
      if (data != null && data.length > 1 && data[1] == expectedCmd) {
        return data;
      }
    }
    throw TimeoutException(
      'Timeout waiting for response to cmd 0x${hex2(expectedCmd)}',
    );
  }

  Future<int> getCurrentSlot() async => (await getInfo()).slot;

  /// Firmware version and the active EQ slot (-1 when not reported).
  Future<({String version, int slot})> getInfo() async {
    var resp = await _query([_read, cmdVersion, _end], cmdVersion);
    final version = String.fromCharCodes(
      resp.skip(3).takeWhile((b) => b != 0 && b < 0x80),
    );
    log("Firmware version: '$version'");

    resp = await _query([_read, cmdPeqValues, _end], cmdPeqValues);
    final slot = resp.length > 35 ? resp[35] : -1;
    log('Current EQ slot: $slot');
    return (version: version, slot: slot);
  }

  Future<void> writeGlobalGain(int valueDb) =>
      sendReport([_write, cmdGlobalGain, 0x02, 0x00, valueDb & 0xFF]);

  Future<int> readGlobalGain() async {
    final resp = await _query([_read, cmdGlobalGain, 0x00], cmdGlobalGain, 1.5);
    final raw = resp[4];
    return raw > 127 ? raw - 256 : raw;
  }

  /// Write hardware DAC volume (0..100, 16-bit LE in bytes 3..4 + commit) and
  /// verify the device accepted it, retrying if it was busy flashing.
  Future<void> writeVolume(int volume) async {
    final safe = sanitizeVolume(volume);
    final settle = dacReconfigSettle > Duration.zero;
    for (var attempt = 0; attempt < 4; attempt++) {
      await sendReport([
        _write,
        cmdGlobalGain,
        0x02,
        safe & 0xFF,
        (safe >> 8) & 0xFF,
      ]);
      if (settle) await _sleep(20);
      await sendReport([_write, cmdCommit, _end]);
      if (settle) await _sleep(50);
      try {
        if (await readVolume() == safe) return;
      } on TimeoutException {
        // Retry if the device was still busy committing flash.
      }
      if (settle) await _sleep(80);
    }
    throw TimeoutException('Device did not apply volume $safe');
  }

  /// Read hardware DAC volume (16-bit LE in response bytes 3..4).
  Future<int> readVolume() async {
    final resp = await _query([_read, cmdGlobalGain, 0x00], cmdGlobalGain, 1.5);
    return resp[3] | (resp[4] << 8);
  }

  /// Read the active DAC interpolation filter (cmd 0x11), or null if unknown.
  Future<DacFilter?> readDacFilter() async {
    final resp = await _query([_read, cmdDacFilter, _end], cmdDacFilter, 1.5);
    return resp.length > 3 ? DacFilter.fromCode(resp[3]) : null;
  }

  /// Switch the DAC interpolation filter (cmd 0x11) without touching PEQ or
  /// volume, then wait for codec settle and verify the read-back value.
  Future<void> writeDacFilter(DacFilter filter) async {
    await sendReport([_write, cmdDacFilter, 0x01, filter.code]);
    if (dacReconfigSettle > Duration.zero) {
      await Future<void>.delayed(dacReconfigSettle);
    }
    final actual = await readDacFilter();
    if (actual != filter) {
      throw StateError(
        'Device did not apply DAC filter ${filter.label} '
        '(read back ${actual?.label ?? 'unknown'})',
      );
    }
  }

  /// Read the active DAC output gain mode (cmd 0x19), or null if unknown.
  Future<DacGain?> readGainMode({String? productName}) async {
    final resp = await _query([_read, cmdGainMode, _end], cmdGainMode, 1.5);
    return resp.length > 3
        ? DacGain.fromCode(resp[3], productName ?? this.productName)
        : null;
  }

  /// Switch the DAC output gain mode (cmd 0x19) without touching PEQ or
  /// volume, then wait for codec settle and verify the read-back value.
  Future<void> writeGainMode(DacGain gain, {String? productName}) async {
    final name = productName ?? this.productName;
    await sendReport([_write, cmdGainMode, 0x01, gain.codeFor(name)]);
    if (dacReconfigSettle > Duration.zero) {
      await Future<void>.delayed(dacReconfigSettle);
    }
    final actual = await readGainMode(productName: name);
    if (actual != gain) {
      throw StateError(
        'Device did not apply DAC gain ${gain.label} '
        '(read back ${actual?.label ?? 'unknown'})',
      );
    }
  }

  static const _balanceRightChannel = 0; // ch0 attenuates right (boosts left)
  static const _balanceLeftChannel = 1; // ch1 attenuates left (boosts right)

  static int? _decodeBalanceAttenuation(int raw) {
    final byte = raw & 0xFF;
    if (byte == 0) return 0;
    final att = 256 - byte;
    return att >= 1 && att <= 30 ? att : null;
  }

  Future<int?> _readBalanceChannel(int channel) async {
    final resp = await _query(
      [_read, cmdBalance, 0x02, channel, _end],
      cmdBalance,
      1.5,
      (data) => data.length > 5 && data[3] == channel,
    );
    return _decodeBalanceAttenuation(resp[5]);
  }

  Future<void> _writeBalanceChannel(int channel, int attenuation) async {
    final att = attenuation.clamp(0, maxBalanceSteps);
    final byte = att == 0 ? 0 : (256 - att) & 0xFF;
    await sendReport([_write, cmdBalance, 0x04, channel, _end, byte, _end]);
  }

  /// Read hardware L/R channel balance (`-12` = L12 .. `0` .. `+12` = R12),
  /// or null if unknown.
  Future<int?> readBalance() async {
    final attRight = await _readBalanceChannel(_balanceRightChannel);
    if (attRight == null) return null;
    if (dacReconfigSettle > Duration.zero) await _sleep(15);
    final attLeft = await _readBalanceChannel(_balanceLeftChannel);
    if (attLeft == null) return null;
    return sanitizeBalance(attLeft - attRight);
  }

  /// Write hardware L/R channel balance (`-12` = L12 .. `0` .. `+12` = R12) in
  /// isolation from PEQ, EQ preset, volume, filter, gain, and LED, then verify.
  Future<void> writeBalance(int balance) async {
    final safe = sanitizeBalance(balance);
    final attRight = safe < 0 ? -safe : 0;
    final attLeft = safe > 0 ? safe : 0;
    // Apply attenuation before clearing the opposite channel to avoid transient pan.
    if (attRight > 0) {
      await _writeBalanceChannel(_balanceRightChannel, attRight);
      if (dacReconfigSettle > Duration.zero) await _sleep(20);
      await _writeBalanceChannel(_balanceLeftChannel, 0);
    } else {
      await _writeBalanceChannel(_balanceLeftChannel, attLeft);
      if (dacReconfigSettle > Duration.zero) await _sleep(20);
      await _writeBalanceChannel(_balanceRightChannel, 0);
    }
    if (dacReconfigSettle > Duration.zero) await _sleep(40);
    final actual = await readBalance();
    if (actual != safe) {
      throw StateError(
        'Device did not apply channel balance ${formatBalance(safe)} '
        '(read back ${actual == null ? 'unknown' : formatBalance(actual)})',
      );
    }
  }

  /// Read the hardware LED indicator state (cmd 0x18), or null if unknown.
  Future<bool?> readLed() async {
    final resp = await _query([_read, cmdLed, _end], cmdLed, 1.5);
    if (resp.length <= 3) return null;
    return switch (resp[3]) {
      0x00 => false,
      0x01 => true,
      _ => null,
    };
  }

  /// Switch the LED indicator (cmd 0x18) without altering PEQ, EQ preset,
  /// volume, filter, or gain, then verify the read-back value.
  Future<void> writeLed(bool enabled) async {
    await sendReport([_write, cmdLed, 0x01, enabled ? 0x01 : 0x00]);
    if (dacReconfigSettle > Duration.zero) {
      await _sleep(50);
    }
    final actual = await readLed();
    if (actual != enabled) {
      throw StateError(
        'Device did not set LED ${enabled ? 'on' : 'off'} '
        '(read back ${actual == null ? 'unknown' : (actual ? 'on' : 'off')})',
      );
    }
  }

  /// Read the active EQ preset (cmd 0x09 tag byte), or null if unrecognized.
  /// When tag 0 is reported, reads all bands to distinguish FLAT from legacy
  /// slot-0 custom PEQ curves.
  Future<EqPreset?> readEqPreset({int maxFilters = defaultMaxFilters}) async {
    final resp = await _query([_read, cmdPeqValues, _end], cmdPeqValues, 1.5);
    final tag = resp.length > 35 ? resp[35] : -1;
    final candidate = EqPreset.fromTag(tag);
    if (candidate != EqPreset.flat) return candidate;
    final bands = await _readBands(maxFilters, timeout: 4.0);
    return EqPreset.detect(tag, bands);
  }

  /// Switch only the active EQ preset (without altering volume, filter, or
  /// gain) and verify the tag read-back matches [preset].
  Future<void> writeEqPreset(
    EqPreset preset, {
    List<Band>? userBands,
    int maxFilters = defaultMaxFilters,
  }) async {
    final source = preset == EqPreset.user
        ? (userBands ?? preset.bands)
        : preset.bands;
    final trimmed = source.length > maxFilters
        ? source.sublist(0, maxFilters)
        : source;
    final padded = padForPush(trimmed, maxFilters);
    final zeroCoeffs = preset != EqPreset.user;
    for (var i = 0; i < padded.length; i++) {
      await sendReport(
        buildFilterPacket(
          i,
          padded[i],
          preset.tag,
          zeroCoefficients: zeroCoeffs,
        ),
      );
      await _sleep(20);
    }
    await _sleep(100);
    await sendReport([_write, cmdTempWrite, 0x04, 0x00, 0x00, 0xFF, 0xFF, _end]);
    await _sleep(100);
    await sendReport([_write, cmdFlashEq, _end]);
    await _sleep(150);

    final resp = await _query([_read, cmdPeqValues, _end], cmdPeqValues, 1.5);
    final actualTag = resp.length > 35 ? resp[35] : -1;
    if (actualTag != preset.tag) {
      throw StateError(
        'Device did not switch EQ to ${preset.label} (read tag $actualTag)',
      );
    }
  }

  /// Write [filters] to [slot], set the gain/volume register, and flash.
  Future<void> push(
    int slot,
    double globalGain,
    List<Band> filters, {
    double bufferDb = defaultGlobalGainBuffer,
    bool writeGain = true,
    int volume = defaultVolume,
    bool activateSlot = false,
  }) async {
    for (var i = 0; i < filters.length; i++) {
      await sendReport(buildFilterPacket(i, filters[i], slot));
      await _sleep(20);
    }
    await _sleep(100);

    if (_usesVolumeRegister) {
      // On Meizu Lifeme HS1 / HS1 Pro devices, 0x03 is hardware volume
      // (LE uint16 in bytes 3..4) and 0x17 resets DAC filter/gain/volume,
      // so skip 0x05/0x17, give flash/slot activation time to settle, then
      // write & verify volume.
      await sendReport([
        _write,
        cmdTempWrite,
        0x04,
        0x00,
        0x00,
        0xFF,
        0xFF,
        _end,
      ]);
      await _sleep(100);
      await sendReport([_write, cmdFlashEq, _end]);
      await _sleep(150);
      if (activateSlot) {
        await enablePeq(true, slot);
        await _sleep(50);
      }
      if (writeGain) {
        final safeVolume = sanitizeVolume(volume);
        await writeVolume(safeVolume);
        log('Set hardware volume to $safeVolume (0-100)');
        await _sleep(50);
      }
      log(
        'Pushed ${filters.length} filter(s) to slot $slot and flashed to device.',
      );
      return;
    }

    if (writeGain) {
      final gainToWrite = preampToRegister(globalGain, bufferDb);
      await writeGlobalGain(gainToWrite);
      log(
        'Set global gain register to $gainToWrite dB '
        '(preamp $globalGain dB, hardware buffer $bufferDb dB)',
      );
      await _sleep(50);
    }

    // Commit sequence as sent by the vendor tool (0x05/0x17 are undocumented).
    for (final (packet, pause) in [
      ([_write, 0x05, _end], 20),
      ([_write, 0x17, _end], 20),
      ([_write, cmdTempWrite, 0x04, 0x00, 0x00, 0xFF, 0xFF, _end], 50),
    ]) {
      await sendReport(packet);
      await _sleep(pause);
    }
    await sendReport([_write, cmdFlashEq, _end]);
    if (activateSlot) {
      await enablePeq(true, slot);
    }
    log(
      'Pushed ${filters.length} filter(s) to slot $slot and flashed to device.',
    );
  }

  Future<List<Band>> _readBands(
    int maxFilters, {
    double timeout = 10.0,
  }) async {
    for (var i = 0; i < maxFilters; i++) {
      await sendReport([_read, cmdPeqValues, 0x00, 0x00, i, _end]);
      await _sleep(50);
    }
    await _sleep(100);

    final filters = <int, Band>{};
    final deadline = DateTime.now().add(
      Duration(milliseconds: (timeout * 1000).round()),
    );
    var lastDataAt = DateTime.now();
    while (filters.length < maxFilters && DateTime.now().isBefore(deadline)) {
      final data = await _readReport(200);
      if (data == null) {
        // Re-request missing bands if the device dropped any query.
        if (DateTime.now().difference(lastDataAt).inMilliseconds >= 400) {
          for (var i = 0; i < maxFilters; i++) {
            if (!filters.containsKey(i)) {
              await sendReport([_read, cmdPeqValues, 0x00, 0x00, i, _end]);
              await _sleep(30);
            }
          }
          lastDataAt = DateTime.now();
        }
        continue;
      }
      if (data.length < 34 || data[1] != cmdPeqValues) continue;
      final parsed = parseFilterPacket(data);
      filters[parsed.index] = parsed.band;
      lastDataAt = DateTime.now();
    }
    if (filters.length < maxFilters) {
      log(
        'Warning: only received ${filters.length}/$maxFilters filters before timeout.',
      );
    }
    final keys = filters.keys.toList()..sort();
    return [for (final k in keys) filters[k]!];
  }

  /// Read [maxFilters] bands and the gain register.
  Future<PullResult> pull(
    int maxFilters, {
    int slotHint = -1,
    double timeout = 10.0,
    double bufferDb = defaultGlobalGainBuffer,
  }) async {
    final bands = await _readBands(maxFilters, timeout: timeout);

    int globalGain;
    double preamp;
    int? volume;
    if (_usesVolumeRegister) {
      globalGain = 0;
      preamp = 0;
      try {
        final rawVol = await readVolume();
        volume = sanitizeVolume(rawVol);
        log('Hardware volume: $rawVol (0-100)');
      } on TimeoutException {
        log('Warning: could not read hardware volume.');
      }
    } else {
      try {
        globalGain = await readGlobalGain();
        preamp = registerToPreamp(globalGain, bufferDb);
        log(
          'Global gain register $globalGain dB -> preamp $preamp dB '
          '(hardware buffer $bufferDb dB)',
        );
      } on TimeoutException {
        log('Warning: could not read global gain; assuming preamp 0 dB.');
        globalGain = 0;
        preamp = 0;
      }
    }

    return PullResult(slotHint, globalGain, preamp, bands, volume: volume);
  }

  Future<void> enablePeq(bool enable, [int slotId = 0]) async {
    await sendReport([
      _write,
      cmdFlashEq,
      enable ? 1 : 0,
      enable ? slotId : 0x00,
      _end,
    ]);
    await _sleep(50);
  }
}

String hex2(int v) => v.toRadixString(16).toUpperCase().padLeft(2, '0');
String hex4(int v) => v.toRadixString(16).toUpperCase().padLeft(4, '0');

class TimeoutException implements Exception {
  final String message;
  const TimeoutException(this.message);
  @override
  String toString() => message;
}
