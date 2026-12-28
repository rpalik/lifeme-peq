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
import 'package:meizupeq/ui/settings/settings_page.dart';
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

      await tester.pumpWidget(const EqLoaderApp());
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
    await tester.pumpWidget(const EqLoaderApp());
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

  testWidgets('saves to the library, marks and reloads the profile', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MemoryStore();
    await tester.pumpWidget(EqLoaderApp(store: store));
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
    await tester.pumpWidget(EqLoaderApp(store: store));
    await tester.pumpAndSettle();
    expect(find.text('My EQ'), findsOneWidget);
  });

  testWidgets('settings toggle the flat reference and open About', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const EqLoaderApp());
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_box_outlined), findsOneWidget); // on

    await tester.tap(find.text('Settings')); // phone tab
    await tester.pumpAndSettle();
    expect(find.byType(EqGraph), findsNothing);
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
    expect(find.text('0.1'), findsOneWidget); // default APP_VERSION in tests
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

  testWidgets('Volume field defaults to 50, restricts 0-100, persists, and syncs on pull/push', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = MemoryStore();
    final dongle = FakeHs1Pro(volume: 89);
    await tester.pumpWidget(EqLoaderApp(store: store, backend: dongle));
    await tester.pumpAndSettle();

    final volumeField = find.widgetWithText(TextField, 'Volume');
    expect(volumeField, findsOneWidget);
    expect(tester.widget<TextField>(volumeField).controller!.text, '50');
    expect(Settings(store).volume, 50);

    // Invalid inputs are blocked by the 0-100 integer formatter.
    await tester.enterText(volumeField, 'abc');
    await tester.pump();
    expect(tester.widget<TextField>(volumeField).controller!.text, '');

    await tester.enterText(volumeField, '101');
    await tester.pump();
    expect(tester.widget<TextField>(volumeField).controller!.text, '');

    await tester.enterText(volumeField, '-5');
    await tester.pump();
    expect(tester.widget<TextField>(volumeField).controller!.text, '5');

    // Pushing while blank falls back to 50 and normalizes the field.
    await tester.enterText(volumeField, '');
    await tester.pump();
    await tester.tap(find.text('Push EQ to Device'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(volumeField).controller!.text, '50');
    expect(dongle.lastWrittenVolume, 50);
    expect(Settings(store).volume, 50);

    // Entering a valid value updates Settings and pushes it.
    await tester.enterText(volumeField, '64');
    await tester.pump();
    expect(Settings(store).volume, 64);

    await tester.tap(find.text('Push EQ to Device'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(dongle.lastWrittenVolume, 64);

    // Loading EQ from device updates Volume box and Settings.
    dongle.volume = 89;
    await tester.tap(find.text('Load EQ from Device'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(volumeField).controller!.text, '89');
    expect(Settings(store).volume, 89);
  });

  testWidgets('Volume field appears on phone layout (Android)', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = MemoryStore();
    await tester.pumpWidget(EqLoaderApp(store: store));
    await tester.pumpAndSettle();

    await revealText(tester, 'Volume');
    await tester.ensureVisible(find.text('Volume'));
    await tester.pumpAndSettle();

    final volumeField = find.widgetWithText(TextField, 'Volume');
    expect(volumeField, findsOneWidget);
    expect(tester.widget<TextField>(volumeField).controller!.text, '50');
  }, variant: TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('Open when device is plugged in is Android-only, defaults off, and persists', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = MemoryStore();
    await tester.pumpWidget(EqLoaderApp(store: store));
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
    await tester.pumpWidget(EqLoaderApp(store: store));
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

    await tester.pumpWidget(const EqLoaderApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Open when device is plugged in'), findsNothing);
  }, variant: TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets('Desktop Filters & Gain shows options, Pro 3 gain levels, moves and clears markers', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dongle = FakeHs1Pro(volume: 60, filterCode: 3, gainCode: 1);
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
    // Filter & gain are only queried after switching to Filters & Gain.
    expect(dongle.readCommands, isNot(contains(cmdDacFilter)));
    expect(dongle.readCommands, isNot(contains(cmdGainMode)));

    await tester.tap(fgBtn);
    await tester.pumpAndSettle();

    expect(find.text('Filters & Gain'), findsOneWidget);
    expect(find.text('FILTERS'), findsOneWidget);
    expect(find.text('GAIN'), findsOneWidget);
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

    // Switch filter -> marker moves without touching PEQ/volume.
    await tester.tap(find.text('FAST-LL'));
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();
    expect(dongle.filterCode, 1);
    expect(dongle.lastWrittenVolume, isNull);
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

    // Failed filter write hides the filter marker cleanly.
    dongle.failFilterWrite = true;
    await tester.tap(find.text('NON OS'));
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsOneWidget); // only High remains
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

  testWidgets('Phone Device tab shows Filters & Gain above Push Settings and reads on tab select', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final dongle = FakeHs1Pro(filterCode: 3, gainCode: 1);
    await tester.pumpWidget(EqLoaderApp(backend: dongle));
    await tester.pumpAndSettle();

    // Still on EQ tab: filter/gain must not have been queried yet.
    expect(dongle.readCommands, isNot(contains(cmdDacFilter)));
    expect(dongle.readCommands, isNot(contains(cmdGainMode)));

    await tester.tap(find.text('Device'));
    await tester.pumpAndSettle();

    expect(find.text('FILTERS'), findsOneWidget);
    expect(find.text('GAIN'), findsOneWidget);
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
        of: find.widgetWithText(InkWell, 'Medium'),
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

    // Simulate gain write failure -> gain marker disappears while filter stays.
    dongle.failGainWrite = true;
    await tester.ensureVisible(find.text('Low'));
    await tester.tap(find.text('Low'));
    await tester.pump(const Duration(milliseconds: 750));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsNothing); // visible GAIN items cleared
    await tester.scrollUntilVisible(
      find.text('FAST-PC'),
      -100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'FAST-PC'),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );

    // Push Settings appears below Filters & Gain in the Device tab.
    await tester.scrollUntilVisible(
      find.text('PUSH SETTINGS'),
      60,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('PUSH SETTINGS'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('GAIN')).dy,
      lessThan(tester.getTopLeft(find.text('PUSH SETTINGS')).dy),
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
  bool failFilterWrite = false;
  bool failGainWrite = false;
  int? lastWrittenVolume;
  final List<int> readCommands = [];
  final _replies = Queue<Uint8List>();

  FakeHs1Pro({
    this.volume = 50,
    this.filterCode = 3,
    this.gainCode = 1,
    this.deviceInfo = info,
  });

  FakeHs1Pro.nonPro({this.volume = 50, this.filterCode = 3, this.gainCode = 0})
    : deviceInfo = nonProInfo;

  @override
  Future<List<HidDeviceInfo>> enumerate() async => [deviceInfo];

  @override
  Future<HidConnection> open(HidDeviceInfo device) async => this;

  @override
  Future<void> write(Uint8List data) async {
    final rw = data[1];
    final cmd = data[2];
    if (rw == 0x01) {
      if (cmd == cmdGlobalGain) {
        volume = data[4];
        lastWrittenVolume = volume;
      } else if (cmd == cmdDacFilter && !failFilterWrite) {
        filterCode = data[4];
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
        reply[4] = 0x00;
        reply[5] = data.length > 5 ? data[5] : 0;
        reply[28] = 100;
        reply[31] = 1;
        reply[34] = 2;
        reply[36] = 20;
      case cmdGlobalGain:
        reply[3] = 0x02;
        reply[4] = volume & 0xFF;
        reply[5] = 0x00;
      case cmdDacFilter:
        reply[3] = 0x00;
        reply[4] = filterCode;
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
