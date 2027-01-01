import 'dart:collection';
import 'dart:typed_data';

import 'package:meizupeq/core/band.dart';
import 'package:meizupeq/core/saved_profile.dart';
import 'package:meizupeq/core/walkplay.dart';
import 'package:meizupeq/hid/hid.dart';
import 'package:meizupeq/state/device_controller.dart';
import 'package:meizupeq/state/eq_model.dart';
import 'package:meizupeq/state/profile_library.dart';
import 'package:meizupeq/state/settings.dart';
import 'package:meizupeq/state/store.dart';
import 'package:meizupeq/ui/eq_graph.dart';
import 'package:meizupeq/ui/format.dart';
import 'package:flutter_test/flutter_test.dart';

SavedProfile profile(String name, {double preamp = -3, double gain = 4}) =>
    SavedProfile(
      name: name,
      preamp: preamp,
      filters: [
        Band(type: 'LSQ', freq: 105, gain: gain, q: 0.7),
        Band(type: 'PK', freq: 3150.5, gain: -2.3, q: 1.41),
        // A 0 dB band: kept by the library, dropped by the device.
        Band(type: 'PK', freq: 1000, gain: 0, q: 1),
      ],
      saved: DateTime.utc(2026, 9, 28, 12),
    );

void main() {
  group('ProfileLibrary', () {
    test('persists profiles and slot records through the store', () {
      final store = MemoryStore();
      ProfileLibrary(store)
        ..save(profile('Zeta'))
        ..save(profile('alpha'))
        ..recordSlot('3302:4B11', 2, 'alpha', at: DateTime.utc(2026, 9, 28));

      final reloaded = ProfileLibrary(store);
      expect([for (final p in reloaded.profiles) p.name], ['alpha', 'Zeta']);
      expect(reloaded.profiles.first.filters.length, 3);
      expect(reloaded.profiles.first.filters[1].freq, 3150.5);
      final slots = reloaded.slotsOf('3302:4B11');
      expect(slots.single.$1, 2);
      expect(slots.single.$2.profile, 'alpha');
    });

    test('same name replaces, case-insensitively', () {
      final lib = ProfileLibrary(MemoryStore())
        ..save(profile('Harman'))
        ..save(profile('HARMAN', gain: 6));
      expect(lib.profiles.single.name, 'HARMAN');
      expect(lib.profiles.single.filters.first.gain, 6);
    });

    test('rename carries the slot records along', () {
      final lib = ProfileLibrary(MemoryStore())..save(profile('old'));
      lib.recordSlot('dev', 0, 'old');
      lib.recordSlot('dev', 1, null);
      lib.rename(lib.profiles.single, 'new');
      expect(lib.byName('new'), isNotNull);
      expect(lib.slotsOf('dev').map((s) => s.$2.profile), ['new', null]);
    });

    test('broken stored data is skipped, not fatal', () {
      final store = MemoryStore()
        ..setString('library.profiles', '[{"name": 3}, "x", null]')
        ..setString('library.slots', '{"dev": {"a": {}, "1": {"at": 5}}}');
      final lib = ProfileLibrary(store);
      expect(lib.profiles, isEmpty);
      expect(lib.slotsOf('dev'), isEmpty);
    });

    test('an EQ read back from the device matches its profile', () {
      final saved = profile('IEM');
      final lib = ProfileLibrary(MemoryStore())..save(saved);
      // What the device stores and returns for each band.
      final pulled = [
        for (final (i, f) in padForPush(saved.filters, 8).indexed)
          parseFilterPacket(buildFilterPacket(i, f, 0)).band,
      ];
      final m = EqModel()..setFilters(pulled, -5);
      expect(lib.matching(m.preampDb, m.filters), isNull);
      expect(lib.matching(m.preampDb, m.filters, asStored: true)?.name, 'IEM');

      m.applyField('gain', 5.0);
      expect(lib.matching(m.preampDb, m.filters, asStored: true), isNull);
    });
  });

  test('library profiles load back exactly, including 0 dB bands', () {
    final saved = profile('flat-ish');
    final m = EqModel()..setFilters(saved.filters, saved.preamp, clean: false);
    expect(saved.matches(m.preampDb, m.filters), isTrue);
    m.undo();
    expect(saved.matches(m.preampDb, m.filters), isFalse);
  });

  test('settings persist including volume with 0-100 validation and openOnDevicePlug', () {
    final store = MemoryStore();
    expect(Settings(store).volume, 50);
    expect(Settings(store).openOnDevicePlug, isFalse);

    Settings(store).update(
      showFlatReference: false,
      qAsBandwidth: true,
      maxFilters: 6,
      bufferDb: -3,
      volume: 89,
      openOnDevicePlug: true,
    );
    final s = Settings(store);
    expect(s.showFlatReference, isFalse);
    expect(s.qAsBandwidth, isTrue);
    expect(s.maxFilters, 6);
    expect(s.bufferDb, -3);
    expect(s.volume, 89);
    expect(s.openOnDevicePlug, isTrue);
    expect(Settings(MemoryStore()).maxFilters, defaultMaxFilters);

    s.update(maxFilters: 9);
    expect(s.maxFilters, defaultMaxFilters);
    s.update(maxFilters: 0);
    expect(s.maxFilters, defaultMaxFilters);

    final badStore = MemoryStore()
      ..setString(
        'settings',
        '{"volume": 150, "maxFilters": 10, "openOnDevicePlug": "yes"}',
      );
    expect(Settings(badStore).volume, 50);
    expect(Settings(badStore).maxFilters, defaultMaxFilters);
    expect(Settings(badStore).openOnDevicePlug, isFalse);

    final negStore = MemoryStore()
      ..setString('settings', '{"volume": -5, "maxFilters": 0}');
    expect(Settings(negStore).volume, 50);
    expect(Settings(negStore).maxFilters, defaultMaxFilters);
  });

  test('DeviceController validates volume and falls back to 50', () {
    final store = MemoryStore();
    final settings = Settings(store);
    final device = DeviceController(_FakeHid([]), (_) {}, settings: settings);
    expect(device.volumeText, '50');
    expect(device.volume, 50);

    device.setText(volume: '77');
    expect(device.volume, 77);
    expect(Settings(store).volume, 77);

    device.setText(volume: '999');
    expect(device.volume, 50);
    expect(device.normalizeVolume(), 50);
    expect(device.volumeText, '50');
    expect(Settings(store).volume, 50);
  });

  test('the flat reference sits opposite the preamp', () {
    expect(flatReferenceGain(-6), 6);
    expect(flatReferenceGain(0), 0);
  });

  test('slot times read short', () {
    final now = DateTime(2026, 9, 28, 18);
    expect(formatWhen(DateTime(2026, 9, 28, 9, 5), now: now), '09:05');
    expect(formatWhen(DateTime(2026, 3, 1, 14, 3), now: now), '1 Mar 14:03');
    expect(formatWhen(DateTime(2025, 12, 24, 8), now: now), '24 Dec 2025');
  });

  test('the slot map follows the device, even one found by VID/PID', () async {
    const dongle = HidDeviceInfo(
      vendorId: walkplayVendorId,
      productId: meizuHs1ProductId,
      interfaceNumber: 0,
      product: 'lifeme HS1',
      manufacturer: 'Lifeme',
      path: 'fake',
    );
    final device = DeviceController(_FakeHid([dongle]), (_) {});
    expect(device.deviceKey, isNull);
    device.setText(pid: '0x43d8');
    expect(device.deviceKey, '3302:43D8');
    device.setText(pid: '');
    await device.withDevice((dev, info) async {});
    expect(device.lastUsed, same(dongle));
    expect(device.deviceKey, '3302:43D8');
  });

  group('WalkplayDevice HS1 Pro volume handling', () {
    test('push writes specified volume and falls back to 50 if invalid', () async {
      final conn = _RecordingConnection(volumeByte: 89);
      final logs = <String>[];
      final dev = WalkplayDevice(
        conn,
        logs.add,
        productId: meizuHs1ProProductId,
      );

      final filters = padForPush([
        Band(type: 'PK', freq: 100, gain: 3.0, q: 1.0),
      ], 8);
      await dev.push(0, -2.0, filters, volume: 65, activateSlot: true);

      final cmds = [for (final p in conn.written) p[2]];
      expect(cmds, isNot(contains(0x05)));
      expect(cmds, isNot(contains(0x17)));
      expect(cmds, containsAllInOrder([cmdPeqValues, cmdTempWrite, cmdFlashEq, cmdGlobalGain, cmdCommit]));

      var volPkt = conn.written.lastWhere((p) => p[2] == cmdGlobalGain && p[1] == 0x01);
      expect(volPkt.sublist(0, 6), [reportId, 0x01, cmdGlobalGain, 0x02, 65, 0x00]);
      final commitPkt = conn.written.lastWhere((p) => p[2] == cmdCommit && p[1] == 0x01);
      expect(commitPkt.sublist(0, 4), [reportId, 0x01, cmdCommit, 0x00]);

      await dev.push(0, -2.0, filters, volume: 999);
      volPkt = conn.written.lastWhere((p) => p[2] == cmdGlobalGain && p[1] == 0x01);
      expect(volPkt.sublist(0, 6), [reportId, 0x01, cmdGlobalGain, 0x02, 50, 0x00]);

      final info = await dev.getInfo();
      expect(info.version, '1.0.0');

      final pulled = await dev.pull(8);
      expect(pulled.preamp, 0.0);
      expect(pulled.volume, 50);
      expect(logs, contains('Hardware volume: 50 (0-100)'));
    });

    test('push preserves global gain dB protocol on Protocol Micro', () async {
      final conn = _RecordingConnection(globalGainByte: -1 & 0xFF);
      final dev = WalkplayDevice(conn, (_) {}, productId: 0xC20F);

      await dev.push(0, -6.0, padForPush([Band(type: 'PK', freq: 1000, gain: 2.0, q: 1.0)], 8));
      final gainPkt = conn.written.lastWhere((p) => p[2] == cmdGlobalGain);
      expect(gainPkt.sublist(0, 6), [reportId, 0x01, cmdGlobalGain, 0x02, 0x00, 0xFF]);
      expect([for (final p in conn.written) p[2]], containsAll([0x05, 0x17, cmdTempWrite, cmdFlashEq]));

      final pulled = await dev.pull(8);
      expect(pulled.preamp, -6.0);
    });

    test('supports lifeme HS1 (0x43D8) and any device whose name contains lifeme', () async {
      expect(isLifemeDevice(productId: meizuHs1ProProductId), isTrue);
      expect(isLifemeDevice(productId: meizuHs1ProductId), isTrue);
      expect(isLifemeDevice(productId: 0x9999, productName: 'Meizu Lifeme Dongle'), isTrue);
      expect(isLifemeDevice(productId: 0xC20F, productName: 'Protocol Micro'), isFalse);

      // Test 0x43D8 (lifeme HS1) without productName
      final connHs1 = _RecordingConnection(volumeByte: 75);
      final devHs1 = WalkplayDevice(
        connHs1,
        (_) {},
        productId: meizuHs1ProductId,
      );
      await devHs1.push(
        0,
        0.0,
        padForPush([Band(type: 'PK', freq: 200, gain: 2.0, q: 1.0)], 8),
        volume: 55,
        activateSlot: true,
      );
      final volPkt = connHs1.written.lastWhere(
        (p) => p[2] == cmdGlobalGain && p[1] == 0x01,
      );
      expect(volPkt.sublist(0, 6), [reportId, 0x01, cmdGlobalGain, 0x02, 55, 0x00]);
      expect((await devHs1.pull(8)).volume, 55);

      // Test unknown PID matched via "lifeme" in product name via DeviceController
      const customLifeme = HidDeviceInfo(
        vendorId: walkplayVendorId,
        productId: 0x43FF,
        interfaceNumber: 0,
        product: 'lifeme Custom DAC',
        manufacturer: 'TTGK Technology',
        path: 'fake_lifeme',
      );
      final connCustom = _RecordingConnection(volumeByte: 80);
      final controller = DeviceController(_SingleConnHid(customLifeme, connCustom), (_) {});
      await controller.refresh();
      expect(controller.devices, hasLength(1));
      controller.select(customLifeme);
      await controller.withDevice((dev, info) async {
        await dev.push(
          0,
          0.0,
          padForPush([Band(type: 'PK', freq: 500, gain: 1.0, q: 1.0)], 8),
          volume: 42,
          activateSlot: true,
        );
      });
      final customVolPkt = connCustom.written.lastWhere(
        (p) => p[2] == cmdGlobalGain && p[1] == 0x01,
      );
      expect(customVolPkt.sublist(0, 6), [reportId, 0x01, cmdGlobalGain, 0x02, 42, 0x00]);
    });
  });

  group('Lifeme DAC filter & gain and device filtering', () {
    test('DeviceController restricts enumeration and connection to Lifeme devices', () async {
      const nonLifeme = HidDeviceInfo(
        vendorId: walkplayVendorId,
        productId: 0xC20F,
        interfaceNumber: 3,
        product: 'Protocol Micro',
        manufacturer: 'Other',
        path: 'other',
      );
      const lifeme = HidDeviceInfo(
        vendorId: walkplayVendorId,
        productId: meizuHs1ProProductId,
        interfaceNumber: 0,
        product: 'lifeme HS1 Pro',
        manufacturer: 'TTGK Technology',
        path: 'hs1pro',
      );

      final onlyOther = DeviceController(_FakeHid([nonLifeme]), (_) {});
      await onlyOther.refresh();
      expect(onlyOther.devices, isEmpty);
      await expectLater(
        onlyOther.withDevice((dev, info) async {}),
        throwsStateError,
      );

      final mixed = DeviceController(_FakeHid([nonLifeme, lifeme]), (_) {});
      await mixed.refresh();
      expect(mixed.devices, [lifeme]);
    });

    test('DacFilter & DacGain Pro vs non-Pro mapping and isolation from PEQ', () async {
      expect(
        DacFilter.values.map((f) => f.label).toList(),
        ['FAST-LL', 'FAST-PC', 'SLOW-LL', 'SLOW-PC', 'NON OS'],
      );
      expect(
        DacGain.optionsFor('lifeme HS1 Pro'),
        [DacGain.low, DacGain.medium, DacGain.high],
      );
      expect(
        DacGain.optionsFor('lifeme HS1'),
        [DacGain.low, DacGain.high],
      );

      // Pro DAC: Low=0, Medium=1, High=2.
      final proConn = _RecordingConnection(
        volumeByte: 60,
        filterCode: 3,
        gainCode: 1,
      );
      final proDev = WalkplayDevice(
        proConn,
        (_) {},
        productId: meizuHs1ProProductId,
        dacReconfigSettle: Duration.zero,
      );

      expect(await proDev.readDacFilter(), DacFilter.slowLl);
      expect(
        await proDev.readGainMode(productName: 'lifeme HS1 Pro'),
        DacGain.medium,
      );

      await proDev.writeDacFilter(DacFilter.fastLl);
      expect(proConn.filterCode, 1);
      expect(
        proConn.written.where((p) => p[1] == 0x01).map((p) => p[2]).toList(),
        [cmdDacFilter],
      );

      await proDev.writeGainMode(DacGain.high, productName: 'lifeme HS1 Pro');
      expect(proConn.gainCode, 2);
      expect(proConn.volumeByte, 60);

      // Pushing EQ must not write DAC filter or gain commands.
      proConn.written.clear();
      await proDev.push(
        0,
        -1.0,
        padForPush([Band(type: 'PK', freq: 1000, gain: 2.0, q: 1.0)], 8),
        volume: 60,
        activateSlot: true,
      );
      final pushCmds = [for (final p in proConn.written) p[2]];
      expect(pushCmds, isNot(contains(cmdDacFilter)));
      expect(pushCmds, isNot(contains(cmdGainMode)));
      expect(proConn.filterCode, 1);
      expect(proConn.gainCode, 2);

      // Write failure throws StateError when device rejects the value.
      proConn.failFilterWrite = true;
      await expectLater(
        proDev.writeDacFilter(DacFilter.nonOs),
        throwsStateError,
      );

      // Non-Pro DAC: Low=0, High=1.
      final stdConn = _RecordingConnection(filterCode: 3, gainCode: 0);
      final stdDev = WalkplayDevice(
        stdConn,
        (_) {},
        productId: meizuHs1ProductId,
        dacReconfigSettle: Duration.zero,
      );
      await stdDev.writeGainMode(DacGain.high, productName: 'lifeme HS1');
      final stdGainPkt = stdConn.written.lastWhere(
        (p) => p[1] == 0x01 && p[2] == cmdGainMode,
      );
      expect(
        stdGainPkt.sublist(0, 5),
        [reportId, 0x01, cmdGainMode, 0x01, 1],
      );
      expect(
        await stdDev.readGainMode(productName: 'lifeme HS1'),
        DacGain.high,
      );
      stdConn.gainCode = 2;
      expect(
        await stdDev.readGainMode(productName: 'lifeme HS1'),
        DacGain.high,
      );
    });

    test('EqPreset tags, detection, and isolated preset switching', () async {
      expect(
        EqPreset.values.map((p) => (p.label, p.tag)).toList(),
        [
          ('FLAT', 0x00),
          ('POP', 0x01),
          ('ROCK', 0x02),
          ('VOICE', 0x03),
          ('BASS', 0x04),
          ('MOVIE', 0x06),
          ('GAME', 0x07),
          ('USER', 0x08),
        ],
      );
      expect(EqPreset.fromTag(0x05), isNull);
      expect(EqPreset.detect(0x00, EqPreset.flat.bands), EqPreset.flat);
      expect(
        EqPreset.detect(0x00, [Band(type: 'PK', freq: 50, gain: 4, q: 0.75)]),
        isNull,
      );
      expect(EqPreset.detect(0x08, []), EqPreset.user);

      final conn = _RecordingConnection(volumeByte: 75, filterCode: 2, gainCode: 2, presetTag: 1);
      final dev = WalkplayDevice(
        conn,
        (_) {},
        productId: meizuHs1ProProductId,
        dacReconfigSettle: Duration.zero,
      );

      expect(await dev.readEqPreset(), EqPreset.pop);

      await dev.writeEqPreset(EqPreset.movie);
      expect(conn.presetTag, 0x06);
      expect(await dev.readEqPreset(), EqPreset.movie);
      final writeCmds = [for (final p in conn.written) if (p[1] == 0x01) p[2]];
      expect(writeCmds, isNot(contains(cmdGlobalGain)));
      expect(writeCmds, isNot(contains(cmdDacFilter)));
      expect(writeCmds, isNot(contains(cmdGainMode)));
      expect(writeCmds, isNot(contains(cmdLed)));
      expect(writeCmds, isNot(contains(0x05)));
      expect(writeCmds, isNot(contains(0x17)));
      // Preset switch uses zeroed Q30 bytes and writes band 6 at 6000 Hz Q=0.12.
      final movieBand6 = conn.written.lastWhere(
        (p) => p[1] == 0x01 && p[2] == cmdPeqValues && p[5] == 6,
      );
      expect(movieBand6.sublist(8, 28), List.filled(20, 0));
      expect(movieBand6[36], 0x06);
    });

    test('cmdLed reads and switches LED state in isolation', () async {
      final proConn = _RecordingConnection(
        volumeByte: 60,
        filterCode: 3,
        gainCode: 1,
        ledByte: 0,
        presetTag: 0x01,
      );
      final proDev = WalkplayDevice(
        proConn,
        (_) {},
        productId: meizuHs1ProProductId,
        dacReconfigSettle: Duration.zero,
      );

      expect(await proDev.readLed(), isFalse);
      await proDev.writeLed(true);
      expect(proConn.ledByte, 1);
      expect(await proDev.readLed(), isTrue);
      final ledOnPkt = proConn.written.lastWhere(
        (p) => p[1] == 0x01 && p[2] == cmdLed,
      );
      expect(ledOnPkt.sublist(0, 5), [reportId, 0x01, cmdLed, 0x01, 0x01]);

      await proDev.writeLed(false);
      expect(proConn.ledByte, 0);
      expect(await proDev.readLed(), isFalse);

      // Volume, filter, gain, and EQ preset remain untouched.
      expect(proConn.volumeByte, 60);
      expect(proConn.filterCode, 3);
      expect(proConn.gainCode, 1);
      expect(proConn.presetTag, 0x01);

      // Push / preset / filter / gain must not touch cmdLed.
      proConn.written.clear();
      await proDev.writeDacFilter(DacFilter.fastLl);
      await proDev.writeGainMode(DacGain.high, productName: 'lifeme HS1 Pro');
      await proDev.push(
        0x08,
        0.0,
        padForPush([Band(type: 'PK', freq: 1000, gain: 2.0, q: 1.0)], 8),
        volume: 60,
      );
      expect(
        proConn.written.where((p) => p[1] == 0x01).map((p) => p[2]),
        isNot(contains(cmdLed)),
      );
      expect(proConn.ledByte, 0);

      proConn.failLedWrite = true;
      await expectLater(proDev.writeLed(true), throwsStateError);
    });

    test('hidWriteLength trims zero-padded 65-byte reports to 64 or maxBytes', () {
      final padded = Uint8List(65)..[0] = reportId..[1] = 0x80..[2] = cmdLed;
      expect(hidWriteLength(padded), 64);
      expect(hidWriteLength(padded, maxBytes: 64), 64);
      expect(hidWriteLength(padded, maxBytes: 63), 63);

      final full = Uint8List(65)..[0] = reportId..[64] = 0x55;
      expect(hidWriteLength(full), 65);
      expect(hidWriteLength(full, maxBytes: 64), 65);
    });

    test('standalone writeVolume updates cmdGlobalGain without altering EQ, filter, gain, or LED', () async {
      final conn = _RecordingConnection(
        volumeByte: 50,
        filterCode: 3,
        gainCode: 1,
        ledByte: 1,
        presetTag: EqPreset.pop.tag,
      );
      final dev = WalkplayDevice(
        conn,
        (_) {},
        productId: meizuHs1ProProductId,
        dacReconfigSettle: Duration.zero,
      );

      expect(await dev.readVolume(), 50);
      await dev.writeVolume(73);
      expect(conn.volumeByte, 73);
      expect(await dev.readVolume(), 73);
      final writeCmds = [for (final p in conn.written) if (p[1] == 0x01) p[2]];
      expect(writeCmds, [cmdGlobalGain, cmdCommit]);
      expect(conn.filterCode, 3);
      expect(conn.gainCode, 1);
      expect(conn.ledByte, 1);
      expect(conn.presetTag, EqPreset.pop.tag);
    });

    test('cmdBalance reads/writes 12 discrete L/R positions (-12..+12) in isolation', () async {
      expect(formatBalance(-12), 'L12');
      expect(formatBalance(-5), 'L5');
      expect(formatBalance(0), '0');
      expect(formatBalance(10), 'R10');
      expect(formatBalance(12), 'R12');
      expect(sanitizeBalance(-20), -12);
      expect(sanitizeBalance(25), 12);

      final conn = _RecordingConnection(
        volumeByte: 70,
        filterCode: 2,
        gainCode: 1,
        ledByte: 1,
        presetTag: EqPreset.rock.tag,
        balanceCh0: 0xFB, // -5 on right channel -> L5
        balanceCh1: 0x00,
      );
      final dev = WalkplayDevice(
        conn,
        (_) {},
        productId: meizuHs1ProProductId,
        dacReconfigSettle: Duration.zero,
      );

      expect(await dev.readBalance(), -5);

      // Move to R10 (+10): attenuates ch1 (left) by 10 (0xF6) and clears ch0 (0x00).
      conn.written.clear();
      await dev.writeBalance(10);
      expect(conn.balanceCh0, 0x00);
      expect(conn.balanceCh1, 0xF6);
      expect(await dev.readBalance(), 10);
      final writesR10 = conn.written.where((p) => p[1] == 0x01).toList();
      expect(writesR10.map((p) => p[2]).toList(), [cmdBalance, cmdBalance]);
      expect(writesR10[0].sublist(0, 8), [reportId, 0x01, cmdBalance, 0x04, 0x01, 0x00, 0xF6, 0x00]);
      expect(writesR10[1].sublist(0, 8), [reportId, 0x01, cmdBalance, 0x04, 0x00, 0x00, 0x00, 0x00]);

      // Move to L12 (-12): attenuates ch0 (right) by 12 (0xF4) and clears ch1 (0x00).
      conn.written.clear();
      await dev.writeBalance(-12);
      expect(conn.balanceCh0, 0xF4);
      expect(conn.balanceCh1, 0x00);
      expect(await dev.readBalance(), -12);

      // Return to center 0: both channels 0x00.
      await dev.writeBalance(0);
      expect(conn.balanceCh0, 0x00);
      expect(conn.balanceCh1, 0x00);
      expect(await dev.readBalance(), 0);

      // Other settings must remain completely untouched.
      expect(conn.volumeByte, 70);
      expect(conn.filterCode, 2);
      expect(conn.gainCode, 1);
      expect(conn.ledByte, 1);
      expect(conn.presetTag, EqPreset.rock.tag);

      conn.failBalanceWrite = true;
      await expectLater(dev.writeBalance(4), throwsStateError);
    });
  });

  test('band gains clamp cleanly to -12..+12 dB and graph bounds match', () {
    expect(graphGainLimit, 12.0);
    expect(minBandGainDb, -12.0);
    expect(maxBandGainDb, 12.0);
    expect(clampBandGain(15.0), 12.0);
    expect(clampBandGain(-20.0), -12.0);

    final m = EqModel();
    m.applyField('gain', 18.0);
    expect(m.filters[0].gain, 12.0);
    m.applyField('gain', -25.0);
    expect(m.filters[0].gain, -12.0);
    m.dragTo(0, 1000, 14.5);
    expect(m.filters[0].gain, 12.0);
    m.beginDragNew(500, -16.2);
    expect(m.filters.last.gain, -12.0);
    m.addBand(Band(type: 'PK', freq: 2000, gain: 13.4, q: 1));
    expect(m.filters.last.gain, 12.0);
  });
}

class _SingleConnHid extends HidBackend {
  final HidDeviceInfo info;
  final HidConnection conn;
  _SingleConnHid(this.info, this.conn);

  @override
  Future<List<HidDeviceInfo>> enumerate() async => [info];

  @override
  Future<HidConnection> open(HidDeviceInfo device) async => conn;
}

class _FakeHid extends HidBackend {
  final List<HidDeviceInfo> devices;
  _FakeHid(this.devices);

  @override
  Future<List<HidDeviceInfo>> enumerate() async => devices;

  @override
  Future<HidConnection> open(HidDeviceInfo device) async => _NoConnection();
}

class _NoConnection extends HidConnection {
  @override
  Future<void> write(Uint8List data) async {}

  @override
  Future<Uint8List?> read(Duration timeout) async => null;

  @override
  Future<void> close() async {}
}

class _RecordingConnection extends HidConnection {
  int volumeByte;
  int filterCode;
  int gainCode;
  int ledByte;
  int presetTag;
  int balanceCh0;
  int balanceCh1;
  bool failFilterWrite = false;
  bool failGainWrite = false;
  bool failBalanceWrite = false;
  bool failLedWrite = false;
  final int globalGainByte;
  final List<Uint8List> written = [];
  final _replies = Queue<Uint8List>();

  _RecordingConnection({
    this.volumeByte = 0,
    this.filterCode = 3,
    this.gainCode = 1,
    this.ledByte = 0,
    this.presetTag = 0,
    this.balanceCh0 = 0,
    this.balanceCh1 = 0,
    this.globalGainByte = 0,
  });

  @override
  Future<void> write(Uint8List data) async {
    written.add(Uint8List.fromList(data));
    if (data[1] == 0x01) {
      if (data[2] == cmdPeqValues && data.length > 36) presetTag = data[36];
      if (data[2] == cmdGlobalGain) volumeByte = data[4];
      if (data[2] == cmdDacFilter && !failFilterWrite) filterCode = data[4];
      if (data[2] == cmdBalance && !failBalanceWrite) {
        if (data[4] == 0) balanceCh0 = data[6];
        if (data[4] == 1) balanceCh1 = data[6];
      }
      if (data[2] == cmdLed && !failLedWrite) ledByte = data[4];
      if (data[2] == cmdGainMode && !failGainWrite) gainCode = data[4];
      return;
    }
    if (data[1] != 0x80) return;
    final reply = Uint8List(reportLength + 1)
      ..[0] = reportId
      ..[1] = 0x80
      ..[2] = data[2];
    switch (data[2]) {
      case cmdVersion:
        reply.setAll(4, '1.0.0'.codeUnits);
      case cmdPeqValues:
        reply[4] = 0x00;
        reply[5] = data.length > 5 ? data[5] : 0;
        reply[28] = 100;
        reply[31] = 1;
        reply[34] = 2;
        reply[36] = presetTag;
      case cmdGlobalGain:
        reply[3] = 0x02;
        reply[4] = volumeByte;
        reply[5] = globalGainByte;
      case cmdDacFilter:
        reply[3] = 0x00;
        reply[4] = filterCode;
      case cmdBalance:
        final ch = data.length > 4 ? data[4] : 0;
        reply[3] = 0x02;
        reply[4] = ch;
        reply[5] = 0x00;
        reply[6] = ch == 0 ? balanceCh0 : balanceCh1;
      case cmdLed:
        reply[3] = 0x00;
        reply[4] = ledByte;
      case cmdGainMode:
        reply[3] = 0x00;
        reply[4] = gainCode;
    }
    _replies.add(reply);
  }

  @override
  Future<Uint8List?> read(Duration timeout) async =>
      _replies.isEmpty ? null : _replies.removeFirst();

  @override
  Future<void> close() async {}
}
