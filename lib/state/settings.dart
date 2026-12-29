import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/walkplay.dart';
import 'store.dart';

/// User preferences, persisted as one JSON object.
class Settings extends ChangeNotifier {
  static const _key = 'settings';

  final KeyValueStore _store;

  /// Draw the flat (EQ bypassed) reference line on the graph.
  bool showFlatReference = true;

  /// Show and edit Q as bandwidth in octaves.
  bool qAsBandwidth = false;

  /// Filter slots the device has; pushes are padded to this many.
  int maxFilters = defaultMaxFilters;

  /// Headroom the device's gain register keeps below the preamp.
  double bufferDb = defaultGlobalGainBuffer;

  /// Hardware DAC volume (0-100) for devices using cmd 0x03 as volume.
  int volume = defaultVolume;

  /// Android: offer to open the app automatically when a supported USB DAC is
  /// plugged in (off by default).
  bool openOnDevicePlug = false;

  Settings(this._store) {
    var shouldSave = false;
    try {
      final raw = _store.getString(_key);
      final j = raw == null ? null : jsonDecode(raw);
      if (j is Map) {
        showFlatReference = _read(j['showFlatReference'], showFlatReference);
        qAsBandwidth = _read(j['qAsBandwidth'], qAsBandwidth);
        final rawMax = j['maxFilters'];
        if (rawMax is int && rawMax >= 1 && rawMax <= defaultMaxFilters) {
          maxFilters = rawMax;
        } else {
          maxFilters = defaultMaxFilters;
          shouldSave = true;
        }
        bufferDb = _read<num>(j['bufferDb'], bufferDb).toDouble();
        openOnDevicePlug = _read(j['openOnDevicePlug'], openOnDevicePlug);
        final rawVol = j['volume'];
        final validVol = rawVol is int
            ? sanitizeVolume(rawVol, fallback: -1)
            : -1;
        if (validVol >= 0) {
          volume = validVol;
        } else {
          volume = defaultVolume;
          shouldSave = true;
        }
      } else {
        shouldSave = true;
      }
    } catch (_) {
      shouldSave = true;
    }
    if (shouldSave) _save();
  }

  static int sanitizeMaxFilters(int value) =>
      value >= 1 && value <= defaultMaxFilters ? value : defaultMaxFilters;

  static T _read<T>(Object? value, T fallback) => value is T ? value : fallback;

  void _save() => _store.setString(
    _key,
    jsonEncode({
      'showFlatReference': showFlatReference,
      'qAsBandwidth': qAsBandwidth,
      'maxFilters': maxFilters,
      'bufferDb': bufferDb,
      'volume': volume,
      'openOnDevicePlug': openOnDevicePlug,
    }),
  );

  void update({
    bool? showFlatReference,
    bool? qAsBandwidth,
    int? maxFilters,
    double? bufferDb,
    int? volume,
    bool? openOnDevicePlug,
  }) {
    this.showFlatReference = showFlatReference ?? this.showFlatReference;
    this.qAsBandwidth = qAsBandwidth ?? this.qAsBandwidth;
    if (maxFilters != null) {
      this.maxFilters = sanitizeMaxFilters(maxFilters);
    }
    this.bufferDb = bufferDb ?? this.bufferDb;
    if (volume != null) {
      this.volume = sanitizeVolume(volume);
    }
    this.openOnDevicePlug = openOnDevicePlug ?? this.openOnDevicePlug;
    _save();
    notifyListeners();
  }
}
