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
      find.textContaining('Protocol Micro (0x3302:0xC20F)'),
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
    product: 'Protocol Micro',
    manufacturer: 'Walkplay',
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

  int volume;
  int? lastWrittenVolume;
  final _replies = Queue<Uint8List>();

  FakeHs1Pro({this.volume = 50});

  @override
  Future<List<HidDeviceInfo>> enumerate() async => [info];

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
      }
      return;
    }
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
    }
    _replies.add(reply);
  }

  @override
  Future<Uint8List?> read(Duration timeout) async =>
      _replies.isEmpty ? null : _replies.removeFirst();

  @override
  Future<void> close() async {}
}
