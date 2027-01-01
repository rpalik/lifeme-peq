import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meizupeq/main.dart';
import 'package:meizupeq/core/walkplay.dart';
import 'package:meizupeq/hid/hid.dart';
import 'package:meizupeq/state/eq_model.dart';
import 'package:meizupeq/state/settings.dart';
import 'package:meizupeq/state/store.dart';
import 'package:meizupeq/ui/eq_graph.dart';
import 'package:meizupeq/ui/home/panels/push_panels.dart';
import 'package:meizupeq/ui/settings/settings_page.dart';
import 'package:meizupeq/ui/theme.dart';
import 'package:meizupeq/ui/widgets/fields.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EqModel', () {
    test('undo/redo restores bands, preamp and selection', () {
      final m = EqModel();
      m.addBand();
      m.applyField('gain', 4.0);
      m.applyField('gain', 5.0); // same edit session: one undo step
      expect(m.filters.length, 2);
      expect(m.filters[1].gain, 5.0);

      m.undo();
      expect(m.filters[1].gain, 0.0);
      m.undo();
      expect(m.filters.length, 1);
      m.redo();
      m.redo();
      expect(m.filters[1].gain, 5.0);
    });

    test('multi-selection edits every selected band', () {
      final m = EqModel()
        ..addBand()
        ..addBand()
        ..select(0)
        ..toggleSelect(2);
      m.applyField('q', 2.5);
      expect([for (final f in m.filters) f.q], [2.5, 1.0, 2.5]);
      m.deleteSelected();
      expect(m.filters.length, 1);
    });

    test('graph drag is one undo step, a plain click none', () {
      final m = EqModel();
      m.beginDragExisting(0);
      m.endDrag();
      expect(m.canUndo, isFalse);
      m.beginDragExisting(0);
      m.dragTo(0, 250, 3);
      m.dragTo(0, 300, 4);
      m.endDrag();
      m.undo();
      expect(m.filters[0].freq, 1000);
      expect(m.canUndo, isFalse);
    });
  });

  final platforms = TargetPlatformVariant({
    TargetPlatform.linux,
    TargetPlatform.android,
  });

  for (final (name, size) in [
    ('phone portrait', const Size(390, 844)),
    ('phone landscape', const Size(844, 390)),
    ('tablet portrait', const Size(820, 1180)),
    ('tablet landscape', const Size(1180, 820)),
    ('small desktop window', const Size(950, 700)),
    ('desktop', const Size(1920, 1080)),
  ]) {
    testWidgets('lays out and edits bands on $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(EqLoaderApp(backend: FakeNoDevice()));
      await tester.pumpAndSettle();
      expect(find.text('MeizuPEQ'), findsOneWidget);
      expect(find.textContaining('1: 1000.0 Hz'), findsOneWidget);

      // Phones: an icon in the band list header; else a text button.
      final addIcon = find.byTooltip('Add Band');
      if (addIcon.evaluate().isNotEmpty) {
        await tester.tap(addIcon);
        await tester.pumpAndSettle();
      } else {
        await revealText(tester, 'Add Band');
        await tester.ensureVisible(find.text('Add Band'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add Band'));
        await tester.pumpAndSettle();
        // Scroll the band list back into view (single-column layouts).
        await tester.drag(find.text('Add Band'), const Offset(0, 3000));
        await tester.pumpAndSettle();
      }
      expect(find.textContaining('2: 1000.0 Hz'), findsOneWidget);

      await tester.tap(find.byTooltip('Undo (Ctrl+Z)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2: 1000.0 Hz'), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: platforms);
  }

  testWidgets('dragging a graph handle moves the band', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(EqLoaderApp(backend: FakeNoDevice()));
    await tester.pumpAndSettle();

    // Band 1 (1000 Hz, 0 dB) sits at this point of the plot area; see _Axes.
    final r = tester.getRect(find.byType(EqGraph));
    final plotLeft = r.left + 36, plotWidth = r.width - 44;
    final handle = Offset(
      plotLeft + plotWidth * (math.log(1000 / 20) / math.log(1000)),
      r.top + 24 + (r.height - 44) / 2,
    );
    final gesture = await tester.startGesture(
      handle,
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 1; i <= 10; i++) {
      await gesture.moveTo(handle + Offset(6.0 * i, -5.0 * i));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.textContaining('1: 1000.0 Hz'), findsNothing);
    expect(find.textContaining(' dB  Q 1.00  PK'), findsOneWidget);
    // The whole drag is a single undo step.
    await tester.tap(find.byTooltip('Undo (Ctrl+Z)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1: 1000.0 Hz  0.0 dB'), findsOneWidget);
  });

  testWidgets('Gain input is restricted to -12..+12 dB and mobile graph avoids 10k/20k overlap', (
    tester,
  ) async {
    // 1. Mobile portrait & landscape graph frequency labels must not overlap.
    for (final graphSize in [
      const Size(344, 240), // ~360dp phone portrait graph
      const Size(374, 280), // ~390dp phone portrait graph
      const Size(448, 374), // ~844dp phone landscape graph
    ]) {
      final placed = EqGraph.debugFreqLabelsForTest(graphSize);
      expect(placed.length, inInclusiveRange(4, 5));
      expect(placed.first.freq, 20.0);
      expect(placed.last.freq, 20000.0);
      expect(placed.last.text, '20k');
      for (var i = 1; i < placed.length; i++) {
        expect(
          placed[i - 1].bounds.right + 4,
          lessThanOrEqualTo(placed[i].bounds.left),
          reason: 'Overlap between ${placed[i - 1].text} and ${placed[i].text} at $graphSize',
        );
      }
    }

    // 2. BandEditorPanel enforces -12..+12 dB on typing and steppers, and tap on graph adds band accurately.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(EqLoaderApp(backend: FakeNoDevice()));
    await tester.pumpAndSettle();

    await revealText(tester, 'Gain (dB)');
    final gainNumberField = find.widgetWithText(NumberField, 'Gain (dB)');
    final gainField = find.descendant(
      of: gainNumberField,
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(gainField);
    await tester.pumpAndSettle();
    expect(gainField, findsOneWidget);

    await tester.tap(gainField);
    await tester.pump();
    for (final invalid in ['15', '12.1', '-13', '-12.1']) {
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: invalid,
          selection: TextSelection.collapsed(offset: invalid.length),
        ),
      );
      await tester.pump();
      expect(tester.widget<TextField>(gainField).controller!.text, '0.0', reason: invalid);
    }

    await tester.enterText(gainField, '-12.0');
    await tester.pump();
    expect(tester.widget<TextField>(gainField).controller!.text, '-12.0');

    // Stepping down past -12 stays clamped at -12.0.
    await tester.tap(
      find.descendant(
        of: gainNumberField,
        matching: find.byIcon(Icons.remove),
      ),
    );
    await tester.pump();
    expect(tester.widget<TextField>(gainField).controller!.text, '-12.0');

    await tester.enterText(gainField, '12.0');
    await tester.pump();
    expect(tester.widget<TextField>(gainField).controller!.text, '12.0');
    await tester.tap(
      find.descendant(
        of: gainNumberField,
        matching: find.byIcon(Icons.add),
      ),
    );
    await tester.pump();
    expect(tester.widget<TextField>(gainField).controller!.text, '12.0');

    // Tapping empty graph spot at (1000 Hz, +6 dB) with new -12..+12 axes places band near +6 dB.
    final r = tester.getRect(find.byType(EqGraph));
    final plotLeft = r.left + 36, plotWidth = r.width - 44;
    final plotTop = r.top + 24, plotHeight = r.height - 44;
    final tapAt6Db = Offset(
      plotLeft + plotWidth * (math.log(1000 / 20) / math.log(1000)),
      plotTop + plotHeight * 0.25, // 6 dB on -12..+12 scale
    );
    await tester.tapAt(tapAt6Db);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('1000.0 Hz  6.0 dB'),
      -150,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('1000.0 Hz  12.0 dB'), findsOneWidget);
    expect(find.textContaining('1000.0 Hz  6.0 dB'), findsOneWidget);
  }, variant: TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('saves to the library, marks and reloads the profile', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MemoryStore();
    await tester.pumpWidget(
      EqLoaderApp(store: store, backend: FakeNoDevice()),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('No saved profiles'), findsOneWidget);

    await tester.tap(find.byTooltip('Save to Library (Ctrl+Shift+S)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'My EQ');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('My EQ'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget); // it's the current EQ

    await tester.tap(find.text('Add Band'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2: 1000.0 Hz'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsNothing);

    await tester.tap(find.text('My EQ'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2: 1000.0 Hz'), findsNothing);
    expect(find.byIcon(Icons.check), findsOneWidget);

    // Stored: a fresh app on the same store lists it.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      EqLoaderApp(store: store, backend: FakeNoDevice()),
    );
    await tester.pumpAndSettle();
    expect(find.text('My EQ'), findsOneWidget);
  });

  testWidgets('settings toggle the flat reference and open About', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(EqLoaderApp(backend: FakeNoDevice()));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_box_outlined), findsOneWidget); // on

    await tester.tap(find.text('Settings')); // phone tab
    await tester.pumpAndSettle();
    expect(find.byType(EqGraph), findsNothing);
    expect(find.text('Hardware buffer (dB)'), findsNothing);
    await tester.tap(find.text('Flat reference line'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('About MeizuPEQ'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(SettingsView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    // Built but possibly under the tab bar: bring it fully into view.
    await tester.ensureVisible(find.text('About MeizuPEQ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('About MeizuPEQ'));
    await tester.pumpAndSettle();
    expect(find.text('Source code on GitHub'), findsOneWidget);
    expect(find.text('Web app'), findsNothing);
    expect(find.text('0.4'), findsOneWidget); // default APP_VERSION in tests
    expect(tester.takeException(), isNull);

    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Log'));
    await tester.pumpAndSettle();
    expect(find.text('DIAGNOSTICS'), findsOneWidget);
    expect(find.textContaining('USB HID:'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Back on the EQ tab, the graph returns with the reference switched off.
    await tester.tap(find.text('EQ'));
    await tester.pumpAndSettle();
    expect(find.byType(EqGraph), findsOneWidget);
    expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Get Slot / Version shows the device info', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(EqLoaderApp(backend: FakeDongle()));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Get Slot / Version'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Get Slot / Version'));
    await tester.pumpAndSettle();
    expect(find.text('Device Info'), findsOneWidget);
    expect(find.textContaining('Firmware version: 1.7'), findsOneWidget);
    expect(find.textContaining('Active EQ slot: 2'), findsOneWidget);
    expect(
      find.textContaining('lifeme Micro (0x3302:0xC20F)'),
      findsOneWidget,
    );
  });

  testWidgets('Desktop Volume slider defaults to 50 without device, syncs on startup/refresh/pull/push, and writes in isolation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // Without a device, slider defaults to 50 and has no text box.
    final noDevStore = MemoryStore();
    await tester.pumpWidget(
      EqLoaderApp(store: noDevStore, backend: FakeNoDevice()),
    );
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextField, 'Volume'), findsNothing);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 50);
    expect(find.text('50'), findsOneWidget);
    expect(Settings(noDevStore).volume, 50);

    // With a connected device, startup syncs hardware volume & persists it.
    final store = MemoryStore();
    final dongle = FakeHs1Pro(
      volume: 74,
      filterCode: 3,
      gainCode: 1,
      ledCode: 0,
      preset: EqPreset.pop,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(EqLoaderApp(store: store, backend: dongle));
    await tester.pumpAndSettle();

    final sliderFinder = find.byType(Slider);
    expect(sliderFinder, findsOneWidget);
    expect(tester.widget<Slider>(sliderFinder).value, 74);
    expect(find.text('74'), findsOneWidget);
    expect(Settings(store).volume, 74);

    // Initial desktop layout gives 1/3 width to Volume and 2/3 to EQ.
    final volumeRect = tester.getRect(find.byType(VolumeSliderPanel));
    final eqRect = tester.getRect(find.byType(EqPresetsPanel));
    final combined = volumeRect.width + eqRect.width;
    expect(volumeRect.width / combined, closeTo(1 / 3, 0.02));
    expect(eqRect.width / combined, closeTo(2 / 3, 0.02));

    // Stepping with + and - updates immediately without altering EQ/filter/gain/LED.
    dongle.writeCommands.clear();
    await tester.tap(find.byTooltip('Increase volume'));
    await tester.pumpAndSettle();
    expect(find.text('75'), findsOneWidget);
    expect(dongle.volume, 75);
    expect(Settings(store).volume, 75);
    expect(dongle.presetTag, EqPreset.pop.tag);
    expect(dongle.filterCode, 3);
    expect(dongle.gainCode, 1);
    expect(dongle.ledCode, 0);
    expect(dongle.writeCommands, [cmdGlobalGain, cmdCommit]);

    await tester.tap(find.byTooltip('Decrease volume'));
    await tester.pumpAndSettle();
    expect(find.text('74'), findsOneWidget);
    expect(dongle.volume, 74);

    // Dragging updates live display without writing until mouse button releases.
    dongle.writeCommands.clear();
    dongle.lastWrittenVolume = null;
    final sliderBox = tester.getRect(sliderFinder);
    final thumbX = sliderBox.left + (sliderBox.width - 32) * 0.74 + 16;
    final gesture = await tester.startGesture(
      Offset(thumbX, sliderBox.center.dy),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    final midValue = tester.widget<Slider>(sliderFinder).value.round();
    expect(midValue, lessThan(74));
    expect(find.text('$midValue'), findsOneWidget);
    expect(dongle.lastWrittenVolume, isNull);
    expect(dongle.writeCommands, isEmpty);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(dongle.lastWrittenVolume, midValue);
    expect(dongle.volume, midValue);
    expect(dongle.writeCommands, [cmdGlobalGain, cmdCommit]);

    // Pushing EQ writes the current slider volume cleanly.
    await tester.tap(find.text('Push EQ to Device'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(dongle.lastWrittenVolume, midValue);

    // Loading EQ from Device updates the slider and Settings.
    dongle.volume = 89;
    await tester.tap(find.text('Load EQ from Device'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(sliderFinder).value, 89);
    expect(find.text('89'), findsOneWidget);
    expect(Settings(store).volume, 89);

    // Refresh List re-syncs volume if changed on the device.
    dongle.volume = 37;
    await tester.ensureVisible(find.text('Refresh List'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Refresh List'));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(sliderFinder).value, 37);
    expect(find.text('37'), findsOneWidget);
  }, variant: TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.linux}));

  testWidgets('EqVolumePanel jumps EQ under Volume when shrinking window so slider stays spacious', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dongle = FakeHs1Pro(volume: 62, preset: EqPreset.rock);

    // Wide desktop window (1280x720): side-by-side 1/3 Volume + 2/3 EQ.
    tester.view.physicalSize = const Size(1280, 720);
    await tester.pumpWidget(EqLoaderApp(backend: dongle));
    await tester.pumpAndSettle();

    final wideVol = tester.getRect(find.byType(VolumeSliderPanel));
    final wideEq = tester.getRect(find.byType(EqPresetsPanel));
    expect((wideVol.top - wideEq.top).abs(), lessThan(4.0));
    expect(wideVol.right, lessThan(wideEq.left));

    // Medium desktop window (950x700): EQ jumps below Volume so Slider stays wide.
    tester.view.physicalSize = const Size(950, 700);
    await tester.pumpAndSettle();

    final medVol = tester.getRect(find.byType(VolumeSliderPanel));
    final medEq = tester.getRect(find.byType(EqPresetsPanel));
    expect(medVol.bottom, lessThanOrEqualTo(medEq.top));
    expect(tester.getSize(find.byType(Slider)).width, greaterThan(250));
    // All 8 EQ buttons still fit in one row at 463px column width.
    final medRowY = tester.getCenter(find.widgetWithText(FilledButton, 'FLAT')).dy;
    for (final p in EqPreset.values) {
      expect(
        (tester.getCenter(find.widgetWithText(FilledButton, p.label)).dy -
                medRowY)
            .abs(),
        lessThan(2.0),
      );
    }

    // Narrower medium window (760x700): EQ wraps to 2x4 below full-width Volume.
    tester.view.physicalSize = const Size(760, 700);
    await tester.pumpAndSettle();

    final narVol = tester.getRect(find.byType(VolumeSliderPanel));
    final narEq = tester.getRect(find.byType(EqPresetsPanel));
    expect(narVol.bottom, lessThanOrEqualTo(narEq.top));
    expect(tester.getSize(find.byType(Slider)).width, greaterThan(200));
    expect(
      tester.getCenter(find.widgetWithText(FilledButton, 'FLAT')).dy,
      lessThan(tester.getCenter(find.widgetWithText(FilledButton, 'BASS')).dy),
    );

    // Compact desktop/web window (<700px): PhoneLayout uses VolumeSliderPanel
    // above EQ and syncs volume on switching back to EQ tab.
    tester.view.physicalSize = const Size(640, 720);
    await tester.pumpAndSettle();

    await revealText(tester, 'VOLUME');
    expect(find.byType(VolumeSliderPanel), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Volume'), findsNothing);
    expect(tester.getSize(find.byType(Slider)).width, greaterThan(300));

    await tester.tap(find.text('Device'));
    await tester.pumpAndSettle();
    dongle.volume = 48;
    await tester.tap(find.text('EQ').last);
    await tester.pumpAndSettle();
    await revealText(tester, 'VOLUME');
    expect(tester.widget<Slider>(find.byType(Slider)).value, 48);
    expect(find.text('48'), findsOneWidget);
  }, variant: TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.linux}));

  testWidgets('Android EQ tab uses 0-100 Volume slider with +/- steps, release write, and sync', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = MemoryStore();
    final dongle = FakeHs1Pro(
      volume: 74,
      filterCode: 3,
      gainCode: 1,
      ledCode: 0,
      preset: EqPreset.pop,
    );
    await tester.pumpWidget(
      EqLoaderApp(store: store, backend: dongle),
    );
    await tester.pumpAndSettle();

    await revealText(tester, 'VOLUME');
    await tester.ensureVisible(find.text('VOLUME'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextField, 'Volume'), findsNothing);
    final sliderFinder = find.byType(Slider);
    expect(sliderFinder, findsOneWidget);
    final initialSlider = tester.widget<Slider>(sliderFinder);
    expect(initialSlider.min, 0);
    expect(initialSlider.max, 100);
    expect(initialSlider.divisions, 100);
    expect(initialSlider.value, 74);
    expect(find.text('74'), findsOneWidget);
    expect(tester.getSize(sliderFinder).width, greaterThan(180));

    // Stepping with + and - updates immediately and writes only volume.
    dongle.writeCommands.clear();
    await tester.tap(find.byTooltip('Increase volume'));
    await tester.pumpAndSettle();
    expect(find.text('75'), findsOneWidget);
    expect(dongle.volume, 75);
    expect(dongle.presetTag, EqPreset.pop.tag);
    expect(dongle.filterCode, 3);
    expect(dongle.gainCode, 1);
    expect(dongle.ledCode, 0);
    expect(dongle.writeCommands, [cmdGlobalGain, cmdCommit]);

    await tester.tap(find.byTooltip('Decrease volume'));
    await tester.pumpAndSettle();
    expect(find.text('74'), findsOneWidget);
    expect(dongle.volume, 74);

    // Dragging updates display live, writing to DAC only when finger lifts.
    dongle.writeCommands.clear();
    dongle.lastWrittenVolume = null;
    final sliderBox = tester.getRect(sliderFinder);
    final thumbX = sliderBox.left + (sliderBox.width - 32) * 0.74 + 16;
    final gesture = await tester.startGesture(Offset(thumbX, sliderBox.center.dy));
    await gesture.moveBy(const Offset(-50, 0));
    await tester.pump();
    final midValue = tester.widget<Slider>(sliderFinder).value.round();
    expect(midValue, lessThan(74));
    expect(find.text('$midValue'), findsOneWidget);
    expect(dongle.lastWrittenVolume, isNull);
    expect(dongle.writeCommands, isEmpty);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(dongle.lastWrittenVolume, midValue);
    expect(dongle.volume, midValue);
    expect(dongle.writeCommands, [cmdGlobalGain, cmdCommit]);

    // Switching away and back to EQ tab refreshes volume from the DAC.
    await tester.tap(find.text('Device'));
    await tester.pumpAndSettle();
    dongle.volume = 42;
    await tester.tap(find.text('EQ').last);
    await tester.pumpAndSettle();
    await revealText(tester, 'VOLUME');
    expect(tester.widget<Slider>(sliderFinder).value, 42);
    expect(find.text('42'), findsOneWidget);

    // Load EQ from Device also refreshes slider volume.
    dongle.volume = 88;
    await tester.tap(find.byTooltip('Load EQ from Device'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(sliderFinder).value, 88);
    expect(find.text('88'), findsOneWidget);
  }, variant: TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('Open when device is plugged in is Android-only, defaults off, and persists', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = MemoryStore();
    await tester.pumpWidget(
      EqLoaderApp(store: store, backend: FakeNoDevice()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    final toggle = find.widgetWithText(
      SwitchListTile,
      'Open when device is plugged in',
    );
    expect(toggle, findsOneWidget);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(Settings(store).openOnDevicePlug, isFalse);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(Settings(store).openOnDevicePlug, isTrue);

    // Persists across app restarts.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      EqLoaderApp(store: store, backend: FakeNoDevice()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(
              SwitchListTile,
              'Open when device is plugged in',
            ),
          )
          .value,
      isTrue,
    );
  }, variant: TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('Open when device is plugged in is hidden on Windows', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(EqLoaderApp(backend: FakeNoDevice()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Open when device is plugged in'), findsNothing);
  }, variant: TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets('Max filters accepts only integers 1-8 and hides Protocol Micro text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = MemoryStore();
    await tester.pumpWidget(
      EqLoaderApp(store: store, backend: FakeNoDevice()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Protocol Micro'), findsNothing);

    final field = find.widgetWithText(TextField, 'Max filters');
    expect(field, findsOneWidget);
    expect(tester.widget<TextField>(field).controller?.text, '8');

    for (final invalid in ['0', '9', '12', '5.5']) {
      await tester.enterText(field, invalid);
      await tester.pump();
      expect(tester.widget<TextField>(field).controller?.text, '8', reason: invalid);
      expect(Settings(store).maxFilters, 8);
    }

    // Whole-field replacement with non-digits strips them to '', leaving
    // persisted maxFilters untouched at 8.
    await tester.enterText(field, 'abc');
    await tester.pump();
    expect(tester.widget<TextField>(field).controller?.text, '');
    expect(Settings(store).maxFilters, 8);

    await tester.enterText(field, '6');
    await tester.pump();
    expect(tester.widget<TextField>(field).controller?.text, '6');
    expect(Settings(store).maxFilters, 6);

    // Trying to turn '6' into '62' (or '6.' / '6a') keeps '6'.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '62',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();
    expect(tester.widget<TextField>(field).controller?.text, '6');
    expect(Settings(store).maxFilters, 6);

    await tester.enterText(field, '8');
    await tester.pump();
    expect(tester.widget<TextField>(field).controller?.text, '8');
    expect(Settings(store).maxFilters, 8);
  });

  testWidgets('Desktop Filters & Gain shows options, Pro 3 gain levels, balance slider, and LED', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dongle = FakeHs1Pro(
      volume: 60,
      filterCode: 3,
      gainCode: 1,
      balance: -5,
      ledCode: 0,
      preset: EqPreset.pop,
    );
    await tester.pumpWidget(EqLoaderApp(backend: dongle));
    await tester.pumpAndSettle();

    final fgBtn = find.byTooltip('Filters & Gain');
    final settingsBtn = find.byTooltip('Settings');
    expect(fgBtn, findsOneWidget);
    expect(settingsBtn, findsOneWidget);
    expect(
      tester.getCenter(fgBtn).dx,
      lessThan(tester.getCenter(settingsBtn).dx),
    );
    // Filter, gain, balance, & LED are only queried after switching to Filters & Gain.
    expect(dongle.readCommands, isNot(contains(cmdDacFilter)));
    expect(dongle.readCommands, isNot(contains(cmdGainMode)));
    expect(dongle.readCommands, isNot(contains(cmdBalance)));
    expect(dongle.readCommands, isNot(contains(cmdLed)));

    await tester.tap(fgBtn);
    await tester.pumpAndSettle();

    expect(find.text('Filters & Gain'), findsOneWidget);
    expect(find.text('FILTERS'), findsOneWidget);
    expect(find.text('GAIN'), findsOneWidget);
    expect(find.text('CHANNEL BALANCE'), findsOneWidget);
    expect(find.text('LED'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('GAIN')).dy,
      lessThan(tester.getTopLeft(find.text('CHANNEL BALANCE')).dy),
    );
    expect(
      tester.getTopLeft(find.text('CHANNEL BALANCE')).dy,
      lessThan(tester.getTopLeft(find.text('LED')).dy),
    );
    final balSliderFinder = find.byType(Slider);
    expect(balSliderFinder, findsOneWidget);
    final initialBalSlider = tester.widget<Slider>(balSliderFinder);
    expect(initialBalSlider.min, -12);
    expect(initialBalSlider.max, 12);
    expect(initialBalSlider.divisions, 24);
    expect(initialBalSlider.value, -5);
    expect(find.text('L5'), findsOneWidget);
    final ledSwitch = find.widgetWithText(SwitchListTile, 'LED indicator');
    expect(ledSwitch, findsOneWidget);
    expect(tester.widget<SwitchListTile>(ledSwitch).value, isFalse);
    expect(find.text('Status unknown'), findsNothing);
    for (final label in ['FAST-LL', 'FAST-PC', 'SLOW-LL', 'SLOW-PC', 'NON OS']) {
      expect(find.text(label), findsOneWidget);
    }
    for (final label in ['Low', 'Medium', 'High']) {
      expect(find.text(label), findsOneWidget);
    }

    // Active markers on SLOW-LL and Medium only.
    expect(find.byIcon(Icons.check), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'SLOW-LL'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'Medium'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );

    // Switch filter -> marker moves without touching PEQ/volume/balance.
    await tester.tap(find.text('FAST-LL'));
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();
    expect(dongle.filterCode, 1);
    expect(dongle.lastWrittenVolume, isNull);
    expect(dongle.balance, -5);
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'FAST-LL'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'SLOW-LL'),
        matching: find.byIcon(Icons.check),
      ),
      findsNothing,
    );

    // Switch gain -> marker moves to High.
    await tester.tap(find.text('High'));
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();
    expect(dongle.gainCode, 2);
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'High'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );

    // + and - balance buttons step immediately in isolation.
    dongle.writeCommands.clear();
    await tester.tap(find.byTooltip('Shift balance right'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('L4'), findsOneWidget);
    expect(dongle.balance, -4);
    expect(dongle.writeCommands, [cmdBalance, cmdBalance]);
    expect(dongle.filterCode, 1);
    expect(dongle.gainCode, 2);
    expect(dongle.ledCode, 0);
    expect(dongle.presetTag, EqPreset.pop.tag);
    expect(dongle.lastWrittenVolume, isNull);

    await tester.tap(find.byTooltip('Shift balance left'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('L5'), findsOneWidget);
    expect(dongle.balance, -5);

    // Dragging balance slider updates live text, writing only on release.
    dongle.writeCommands.clear();
    final balBox = tester.getRect(balSliderFinder);
    final thumbFrac = (-5 - (-12)) / 24.0;
    final startX = balBox.left + (balBox.width - 32) * thumbFrac + 16;
    final gesture = await tester.startGesture(
      Offset(startX, balBox.center.dy),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(180, 0));
    await tester.pump();
    final dragVal = tester.widget<Slider>(balSliderFinder).value.round();
    expect(dragVal, greaterThan(-5));
    expect(find.text(formatBalance(dragVal)), findsOneWidget);
    expect(dongle.writeCommands, isEmpty);
    expect(dongle.balance, -5);

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(dongle.balance, dragVal);
    expect(dongle.writeCommands, [cmdBalance, cmdBalance]);

    // Toggle LED on -> writes immediately without touching PEQ, filter, gain, balance, or volume.
    await tester.tap(ledSwitch);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(dongle.ledCode, 1);
    expect(dongle.filterCode, 1);
    expect(dongle.gainCode, 2);
    expect(dongle.balance, dragVal);
    expect(dongle.lastWrittenVolume, isNull);
    expect(tester.widget<SwitchListTile>(ledSwitch).value, isTrue);

    // Failed filter write hides the filter marker cleanly.
    dongle.failFilterWrite = true;
    await tester.tap(find.text('NON OS'));
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsOneWidget); // only High remains

    // Failed balance write resets readout to unknown '--'.
    dongle.failBalanceWrite = true;
    await tester.tap(find.byTooltip('Shift balance left'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('--'), findsOneWidget);

    // Failed LED write clears confirmed LED state cleanly.
    dongle.failLedWrite = true;
    await tester.tap(ledSwitch);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('Status unknown'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(ledSwitch).value, isFalse);
  });

  testWidgets('Non-Pro Lifeme device shows 2 gain levels (Low, High)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dongle = FakeHs1Pro.nonPro(filterCode: 3, gainCode: 1);
    await tester.pumpWidget(EqLoaderApp(backend: dongle));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Filters & Gain'));
    await tester.pumpAndSettle();

    expect(find.text('Low'), findsOneWidget);
    expect(find.text('Medium'), findsNothing);
    expect(find.text('High'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'High'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Phone Device tab shows Filters, Gain, Channel Balance, and LED cleanly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dongle = FakeHs1Pro.nonPro(
      filterCode: 3,
      gainCode: 1,
      balance: 10,
      ledCode: 1,
    );
    await tester.pumpWidget(EqLoaderApp(backend: dongle));
    await tester.pumpAndSettle();

    // Still on EQ tab: filter/gain/balance/LED must not have been queried yet.
    expect(dongle.readCommands, isNot(contains(cmdDacFilter)));
    expect(dongle.readCommands, isNot(contains(cmdGainMode)));
    expect(dongle.readCommands, isNot(contains(cmdBalance)));
    expect(dongle.readCommands, isNot(contains(cmdLed)));

    await tester.tap(find.text('Device'));
    await tester.pumpAndSettle();

    expect(find.text('FILTERS'), findsOneWidget);
    expect(find.text('GAIN'), findsOneWidget);
    expect(find.text('PUSH SETTINGS'), findsNothing);
    expect(find.textContaining('PEQ ENABLE'), findsNothing);
    expect(
      tester.getTopLeft(find.text('FILTERS')).dy,
      lessThan(tester.getTopLeft(find.text('GAIN')).dy),
    );
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'SLOW-LL'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'High'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('FAST-PC'));
    await tester.tap(find.text('FAST-PC'));
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();
    expect(dongle.filterCode, 2);
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'FAST-PC'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );

    // Scroll to Channel Balance between Gain and LED, test +1 / -1 step and release write.
    await tester.scrollUntilVisible(
      find.text('CHANNEL BALANCE'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('R10'), findsOneWidget);
    if (find.text('GAIN').evaluate().isNotEmpty) {
      expect(
        tester.getTopLeft(find.text('GAIN')).dy,
        lessThan(tester.getTopLeft(find.text('CHANNEL BALANCE')).dy),
      );
    }

    await tester.tap(find.byTooltip('Shift balance right'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('R11'), findsOneWidget);
    expect(dongle.balance, 11);

    // Simulate gain write failure -> gain marker disappears while filter and balance stay.
    await tester.scrollUntilVisible(
      find.text('Low'),
      -120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    dongle.failGainWrite = true;
    await tester.ensureVisible(find.text('Low'));
    await tester.tap(find.text('Low'));
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();
    for (final label in ['Low', 'High']) {
      expect(
        find.descendant(
          of: find.widgetWithText(InkWell, label),
          matching: find.byIcon(Icons.check),
        ),
        findsNothing,
      );
    }
    expect(dongle.balance, 11);

    // Scroll to LED switch below Channel Balance and toggle it immediately.
    await tester.scrollUntilVisible(
      find.text('LED indicator'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('LED'), findsOneWidget);
    if (find.text('CHANNEL BALANCE').evaluate().isNotEmpty) {
      expect(
        tester.getTopLeft(find.text('CHANNEL BALANCE')).dy,
        lessThan(tester.getTopLeft(find.text('LED')).dy),
      );
    }
    final ledSwitch = find.widgetWithText(SwitchListTile, 'LED indicator');
    expect(tester.widget<SwitchListTile>(ledSwitch).value, isTrue);

    await tester.tap(ledSwitch);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(dongle.ledCode, 0);
    expect(tester.widget<SwitchListTile>(ledSwitch).value, isFalse);

    await tester.scrollUntilVisible(
      find.text('FAST-PC'),
      -100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsOneWidget); // FAST-PC stays checked
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'FAST-PC'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
  }, variant: TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('Phone Device tab retries initial Gain/LED reads and reloads on Refresh', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // Non-Pro HS1 reporting factory gain code 2 (High), dropping first
    // Gain and LED read attempts, then succeeding on retry.
    final dongle = FakeHs1Pro.nonPro(
      filterCode: 3,
      gainCode: 2,
      ledCode: 1,
      dropFirstGainRead: true,
      dropFirstLedRead: true,
    );
    await tester.pumpWidget(EqLoaderApp(backend: dongle));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Device'));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'SLOW-LL'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'High'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.text('LED indicator'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'LED indicator'),
      ).value,
      isTrue,
    );

    // External device state change + Refresh List reloads Filter/Gain/LED.
    dongle.filterCode = 1;
    dongle.gainCode = 0;
    dongle.ledCode = 0;
    await tester.scrollUntilVisible(
      find.text('Refresh List'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Refresh List'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('LED indicator'),
      -100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'LED indicator'),
      ).value,
      isFalse,
    );
    await tester.scrollUntilVisible(
      find.text('FAST-LL'),
      -100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'FAST-LL'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'Low'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
  }, variant: TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('Desktop EQ & Volume highlights active preset, switches cleanly, and pushes to USER', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dongle = FakeHs1Pro(volume: 72, preset: EqPreset.pop);
    await tester.pumpWidget(EqLoaderApp(backend: dongle));
    await tester.pumpAndSettle();

    expect(find.text('VOLUME'), findsOneWidget);
    expect(find.text('EQ'), findsOneWidget);
    expect(find.text('EQ & VOLUME'), findsNothing);
    expect(
      tester.getTopLeft(find.text('VOLUME')).dx,
      lessThan(tester.getTopLeft(find.text('EQ')).dx),
    );
    expect(
      (tester.getTopLeft(find.text('VOLUME')).dy -
              tester.getTopLeft(find.text('EQ')).dy)
          .abs(),
      lessThan(4.0),
    );
    expect(
      tester.getCenter(find.byType(Slider)).dx,
      lessThan(tester.getTopLeft(find.text('EQ')).dx),
    );
    expect(tester.widget<Slider>(find.byType(Slider)).value, 72);
    expect(find.text('72'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Volume'), findsNothing);
    expect(find.widgetWithText(TextField, 'Slot'), findsNothing);
    expect(find.widgetWithText(TextField, 'Preamp (dB)'), findsNothing);
    expect(find.textContaining('PEQ ENABLE'), findsNothing);

    // All 8 EQ preset buttons sit on a single horizontal row.
    final rowY = tester.getCenter(find.widgetWithText(FilledButton, 'FLAT')).dy;
    for (final p in EqPreset.values) {
      final btn = find.widgetWithText(FilledButton, p.label);
      expect(btn, findsOneWidget);
      expect((tester.getCenter(btn).dy - rowY).abs(), lessThan(2.0));
      final bg = tester
          .widget<FilledButton>(btn)
          .style
          ?.backgroundColor
          ?.resolve({});
      expect(bg, p == EqPreset.pop ? Palette.accent : isNull);
    }

    // Pressing ROCK switches only the DAC EQ preset without touching volume/filter/gain.
    dongle.writeCommands.clear();
    await tester.tap(find.widgetWithText(FilledButton, 'ROCK'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(dongle.presetTag, EqPreset.rock.tag);
    expect(dongle.volume, 72);
    expect(dongle.writeCommands, isNot(contains(cmdGlobalGain)));
    expect(dongle.writeCommands, isNot(contains(cmdDacFilter)));
    expect(dongle.writeCommands, isNot(contains(cmdGainMode)));
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'ROCK'))
          .style
          ?.backgroundColor
          ?.resolve({}),
      Palette.accent,
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'POP'))
          .style
          ?.backgroundColor
          ?.resolve({}),
      isNull,
    );

    // Load EQ from Device pulls whichever preset is active (ROCK -> 6.0 dB @ 50 Hz).
    await tester.tap(find.text('Load EQ from Device'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.textContaining('50.0 Hz  6.0 dB'), findsOneWidget);

    // Push EQ to Device switches DAC to USER (tag 8) first before writing PEQ.
    await tester.tap(find.text('Push EQ to Device'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(dongle.presetTag, EqPreset.user.tag);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'USER'))
          .style
          ?.backgroundColor
          ?.resolve({}),
      Palette.accent,
    );
  });

  testWidgets('Phone EQ tab renders Volume + 2x4 EQ grid and refreshes active preset on tab switch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // Unknown tag on startup -> no EQ button is highlighted blue.
    final dongle = FakeHs1Pro(presetTag: 20);
    await tester.pumpWidget(EqLoaderApp(backend: dongle));
    await tester.pumpAndSettle();

    await revealText(tester, 'VOLUME');
    expect(find.text('VOLUME'), findsOneWidget);
    expect(find.text('PREAMP & VOLUME'), findsNothing);
    expect(find.widgetWithText(TextField, 'Preamp (dB)'), findsNothing);
    expect(find.text('EQ'), findsAtLeastNWidgets(1));

    await revealText(tester, 'USER');
    for (final p in EqPreset.values) {
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, p.label))
            .style
            ?.backgroundColor
            ?.resolve({}),
        isNull,
      );
    }

    // Two rows of 4 buttons: row 1 (FLAT..VOICE) above row 2 (BASS..USER).
    final row1Y = tester.getCenter(find.widgetWithText(FilledButton, 'FLAT')).dy;
    final row2Y = tester.getCenter(find.widgetWithText(FilledButton, 'BASS')).dy;
    expect(row1Y, lessThan(row2Y));
    for (final p in EqPreset.values.take(4)) {
      expect(
        (tester.getCenter(find.widgetWithText(FilledButton, p.label)).dy - row1Y)
            .abs(),
        lessThan(2.0),
      );
    }
    for (final p in EqPreset.values.skip(4)) {
      expect(
        (tester.getCenter(find.widgetWithText(FilledButton, p.label)).dy - row2Y)
            .abs(),
        lessThan(2.0),
      );
    }

    // Switch external DAC state to GAME, switch tab Device -> EQ, verify GAME turns blue.
    await tester.tap(find.text('Device'));
    await tester.pumpAndSettle();
    dongle.setPreset(EqPreset.game);
    await tester.tap(find.text('EQ').last);
    await tester.pumpAndSettle();
    await revealText(tester, 'GAME');
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'GAME'))
          .style
          ?.backgroundColor
          ?.resolve({}),
      Palette.accent,
    );
  }, variant: TargetPlatformVariant({TargetPlatform.android}));
}

/// Scroll the page (the outermost scrollable) until [text] is built; in
/// single-column layouts lower sections are built lazily.
Future<void> revealText(WidgetTester tester, String text) async {
  for (var i = 0; i < 60 && find.text(text).evaluate().isEmpty; i++) {
    final page = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .first
        .position;
    page.jumpTo(math.min(page.pixels + 150, page.maxScrollExtent));
    await tester.pump();
  }
}

class FakeNoDevice extends HidBackend {
  FakeNoDevice();

  @override
  Future<List<HidDeviceInfo>> enumerate() async => const [];

  @override
  Future<HidConnection> open(HidDeviceInfo device) =>
      throw UnimplementedError();
}

/// A dongle that answers the version and slot queries.
class FakeDongle extends HidBackend implements HidConnection {
  static const info = HidDeviceInfo(
    vendorId: walkplayVendorId,
    productId: 0xC20F,
    interfaceNumber: 3,
    product: 'lifeme Micro',
    manufacturer: 'Lifeme',
    path: 'fake',
  );

  final _replies = Queue<Uint8List>();

  @override
  Future<List<HidDeviceInfo>> enumerate() async => [info];

  @override
  Future<HidConnection> open(HidDeviceInfo device) async => this;

  @override
  Future<void> write(Uint8List data) async {
    // data: report id, read/write, command, ...
    final reply = Uint8List(reportLength + 1)
      ..[0] = reportId
      ..[2] = data[2];
    if (data[2] == cmdVersion) reply.setAll(4, '1.7'.codeUnits);
    if (data[2] == cmdPeqValues) reply[36] = 2;
    _replies.add(reply);
  }

  @override
  Future<Uint8List?> read(Duration timeout) async =>
      _replies.isEmpty ? null : _replies.removeFirst();

  @override
  Future<void> close() async {}
}

class FakeHs1Pro extends HidBackend implements HidConnection {
  static const info = HidDeviceInfo(
    vendorId: walkplayVendorId,
    productId: meizuHs1ProProductId,
    interfaceNumber: 0,
    product: 'lifeme HS1 Pro',
    manufacturer: 'TTGK Technology',
    path: 'fake_hs1',
  );

  static const nonProInfo = HidDeviceInfo(
    vendorId: walkplayVendorId,
    productId: meizuHs1ProductId,
    interfaceNumber: 0,
    product: 'lifeme HS1',
    manufacturer: 'TTGK Technology',
    path: 'fake_hs1_std',
  );

  final HidDeviceInfo deviceInfo;
  int volume;
  int filterCode;
  int gainCode;
  int balanceCh0;
  int balanceCh1;
  int ledCode;
  int presetTag;
  late List<List<int>> bandPackets;
  bool failFilterWrite = false;
  bool failGainWrite = false;
  bool failBalanceWrite = false;
  bool failLedWrite = false;
  bool dropFirstGainRead;
  bool dropFirstLedRead;
  int? lastWrittenVolume;
  final List<int> readCommands = [];
  final List<int> writeCommands = [];
  final _replies = Queue<Uint8List>();

  int get balance {
    final attRight = balanceCh0 == 0 ? 0 : (256 - balanceCh0);
    final attLeft = balanceCh1 == 0 ? 0 : (256 - balanceCh1);
    return attLeft - attRight;
  }

  FakeHs1Pro({
    this.volume = 50,
    this.filterCode = 3,
    this.gainCode = 1,
    int balance = 0,
    this.ledCode = 0,
    this.dropFirstGainRead = false,
    this.dropFirstLedRead = false,
    EqPreset? preset,
    int? presetTag,
    this.deviceInfo = info,
  }) : balanceCh0 = balance < 0 ? (256 + balance) & 0xFF : 0,
       balanceCh1 = balance > 0 ? (256 - balance) & 0xFF : 0,
       presetTag = preset?.tag ?? presetTag ?? 20 {
    setPreset(preset);
  }

  FakeHs1Pro.nonPro({
    this.volume = 50,
    this.filterCode = 3,
    this.gainCode = 0,
    int balance = 0,
    this.ledCode = 1,
    this.dropFirstGainRead = false,
    this.dropFirstLedRead = false,
    EqPreset? preset,
  }) : deviceInfo = nonProInfo,
       balanceCh0 = balance < 0 ? (256 + balance) & 0xFF : 0,
       balanceCh1 = balance > 0 ? (256 - balance) & 0xFF : 0,
       presetTag = preset?.tag ?? 20 {
    setPreset(preset);
  }

  void setPreset(EqPreset? preset) {
    if (preset != null) {
      presetTag = preset.tag;
      bandPackets = [
        for (var i = 0; i < preset.bands.length; i++)
          buildFilterPacket(i, preset.bands[i], presetTag, zeroCoefficients: true),
      ];
    } else {
      bandPackets = List.generate(
        8,
        (i) => buildFilterPacket(i, EqPreset.flat.bands[i], presetTag, zeroCoefficients: true),
      );
    }
  }

  @override
  Future<List<HidDeviceInfo>> enumerate() async => [deviceInfo];

  @override
  Future<HidConnection> open(HidDeviceInfo device) async => this;

  @override
  Future<void> write(Uint8List data) async {
    final rw = data[1];
    final cmd = data[2];
    if (rw == 0x01) {
      writeCommands.add(cmd);
      if (cmd == cmdPeqValues && data.length > 36) {
        final idx = data[5];
        presetTag = data[36];
        if (idx < bandPackets.length) {
          bandPackets[idx] = List<int>.from(data.sublist(1));
        }
      } else if (cmd == cmdGlobalGain) {
        volume = data[4];
        lastWrittenVolume = volume;
      } else if (cmd == cmdDacFilter && !failFilterWrite) {
        filterCode = data[4];
      } else if (cmd == cmdBalance && !failBalanceWrite) {
        if (data[4] == 0) balanceCh0 = data[6];
        if (data[4] == 1) balanceCh1 = data[6];
      } else if (cmd == cmdLed && !failLedWrite) {
        ledCode = data[4];
      } else if (cmd == cmdGainMode && !failGainWrite) {
        gainCode = data[4];
      }
      return;
    }
    if (rw == 0x80) readCommands.add(cmd);
    final reply = Uint8List(reportLength + 1)
      ..[0] = reportId
      ..[1] = 0x80
      ..[2] = cmd;
    switch (cmd) {
      case cmdVersion:
        reply.setAll(4, '1.0.0'.codeUnits);
      case cmdPeqValues:
        final idx = data.length > 5 ? data[5] : 0;
        if (idx < bandPackets.length) {
          final pkt = bandPackets[idx];
          reply.setAll(1, pkt);
          reply[1] = 0x80;
          reply[36] = presetTag;
        } else {
          reply[4] = 0x00;
          reply[5] = idx;
          reply[28] = 100;
          reply[31] = 1;
          reply[34] = 2;
          reply[36] = presetTag;
        }
      case cmdGlobalGain:
        reply[3] = 0x02;
        reply[4] = volume & 0xFF;
        reply[5] = 0x00;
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
        if (dropFirstLedRead) {
          dropFirstLedRead = false;
          throw StateError('transient first LED read failure');
        }
        reply[3] = 0x00;
        reply[4] = ledCode;
      case cmdGainMode:
        if (dropFirstGainRead) {
          dropFirstGainRead = false;
          throw StateError('transient first gain read failure');
        }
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
