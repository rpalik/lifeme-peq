# MeizuPEQ — Meizu Lifeme Mblu PEQ Controller

A dedicated, fully functional cross-platform application (`v0.4`) for configuring parametric EQ, hardware EQ presets, digital DAC filters, output gain, L/R channel balance, LED indicator state, and hardware volume on **Meizu Lifeme Mblu** USB-C DAC dongles without the vendor's proprietary software.

> **Web App (WebHID):** [**Launch MeizuPEQ Online**](https://rpalik.github.io/lifeme-peq/) *(desktop Chrome, Edge, Opera, Chromium)*  
> **Desktop & Mobile Downloads:** [**Windows & Android Releases**](https://github.com/rpalik/lifeme-peq/releases)

## Known Devices

| VID | PID | Device Name | Status |
|---|---|---|---|
| `0x3302` | `0x43D7` | Meizu Lifeme Mblu HS1 Pro | Tested |
| `0x3302` | `0x43D8` | Meizu Lifeme Mblu HS1 | Tested |
| `0x3302` | TBD | Meizu Lifeme Mblu HD2 Pro | Untested (auto-detected by `lifeme` name) |
| `0x3302` | TBD | Meizu Lifeme Mblu HD2 | Untested (auto-detected by `lifeme` name) |

> Any USB HID device containing `lifeme` in its product name is automatically recognized in addition to the explicit product IDs above.

## Screenshots

| Main Window | Filters & Gain |
|---|---|
| <img src="screenshots/mpeq_win1.jpg" alt="MeizuPEQ Windows main window" width="380"> | <img src="screenshots/mpeq_win2.jpg" alt="MeizuPEQ Windows Filters and Gain screen" width="380"> |

## Original Project

Forked from and built upon [devilAPI/walkplay-eqloader](https://github.com/devilAPI/walkplay-eqloader), adapted and extended specifically for the Meizu Lifeme Mblu HID protocol.

## About

**MeizuPEQ** lets you craft, visualize, and flash parametric EQ curves directly to supported Meizu Lifeme Mblu USB-C DAC dongles from Windows, Android, or Chromium-based browsers (via WebHID). Alongside full PEQ editing and [AutoEq](https://github.com/jaakkopasanen/AutoEq) headphone compensation, it provides isolated switching of hardware EQ presets, DAC reconstruction filters, output gain levels, left/right channel balance, hardware LED indicator state, and synchronized hardware volume control.

## Features

- **Interactive Visual Parametric EQ Editor**: Click or tap directly on the frequency-response graph (`−12 to +12 dB`, `20 Hz–20 kHz`) to add bands, drag handles to tune frequency and gain in real time, and right-click (mouse) or long-press (touch) a handle to remove it. Fine-tune exact numeric values in **Selected Filter** (with band gain clamped to `−12.0 to +12.0 dB`), or select multiple bands (`Ctrl`/`Shift`-click on desktop, long-press on touch) to edit several filters at once. Compact axis labels are used on narrow phone screens so frequency markers never overlap.
- **Standard Parametric Filter Types**: Supports Peaking (`PK`), Low Shelf (`LSQ`), High Shelf (`HSQ`), Low Pass (`LP`), and High Pass (`HP`), with optional octave bandwidth display instead of `Q` (**Settings → Show Q as bandwidth**).
- **8 Hardware EQ Presets & Writable `USER` Slot**: Switch seamlessly between all 8 built-in EQ modes (`FLAT`, `POP`, `ROCK`, `VOICE`, `BASS`, `MOVIE`, `GAME`, and `USER`) with one-click preset buttons. Changing presets modifies only the active EQ mode in isolation; **Load EQ from Device** reads from whichever preset is currently active, and **Push EQ to Device** automatically activates the writable `USER` slot before flashing your custom bands while leaving DAC filter, gain, and channel balance intact. Active presets are detected automatically at startup, on device selection, and on tab switches.
- **Synchronized Hardware Volume (`0–100`)**: All platforms (Desktop, Web, and Android) feature a **Volume** slider (`0–100`) with 10-step scale ticks, a highlighted `50` mark, live numeric readout, `-`/`+` instant step buttons, release-to-apply dragging, and automatic sync on startup, device selection, tab switch, and EQ load without affecting other settings. Wide desktop/web windows display **Volume** (`1/3`) alongside **EQ** (`2/3`), automatically wrapping **EQ** below **Volume** on narrower windows.
- **Hardware DAC Digital Interpolation Filters**: Switch between `FAST-LL`, `FAST-PC`, `SLOW-LL`, `SLOW-PC`, and `NON OS` on the **Filters & Gain** screen (desktop/web) or the **Device** tab (phone). Active device state is queried on demand and indicated with a checkmark; switching filters never overwrites PEQ, balance, or volume.
- **Hardware Output Gain Control**: Switch DAC output gain (`Low` and `High` on standard models; `Low`, `Medium`, and `High` on `Pro` models) in isolation from EQ, balance, and filter settings.
- **Hardware Channel Balance (`L12..0..R12`)**: Adjust L/R channel balance in **Channel Balance** directly below **Gain** across `25` discrete `1 dB` positions (`L12..L1`, `0`, `R1..R12`) using `-`/`+` instant steps or drag-and-release, without affecting volume, EQ, filter, gain, or LED state.
- **Hardware LED Indicator Toggle**: Turn the DAC status LED on or off in isolation from the **LED** section: The current LED state is loaded when the view is opened and written immediately on change.
- **AutoEQ Integration**: Fetch headphone/IEM measurements directly from the [AutoEq](https://github.com/jaakkopasanen/AutoEq) online GitHub database or a local folder/file, choose a target curve (flat, Harman, diffuse field, or custom), and either compute a clip-safe PEQ curve locally (up to `Max filters`) or load pre-computed `ParametricEQ.txt` profiles directly.
- **Flat Reference Visualization**: Toggleable dashed **FLAT** curve on the graph showing the un-equalized reference level adjusted by preamp.
- **Profile Library & Slot Tracking**: Save named EQ presets locally inside the app, load them in one click (undoable), rename, export, or delete entries, import `.txt` files, and see which library profile was last pushed to your dongle.
- **EqualizerAPO `.txt` Import / Export & Backups**: Save and load profiles in standard EqualizerAPO / `eq.hangout.audio` `.txt` format (supporting both `.` and `,` decimal separators) to back up or share curves.
- **Full Undo / Redo History**: Revert or replay band edits, loaded profiles, and AutoEQ results (`Ctrl+Z`, `Ctrl+Y` / `Ctrl+Shift+Z`).
- **Cross-Platform & Installable Web App (PWA)**: Runs natively on Windows and Android, builds from source for Linux and macOS, and includes a WebHID browser app that can be installed as an offline-capable PWA. Android includes an optional **Open when device is plugged in** setting (disabled by default), and wide screens use a unified two-panel **Volume** + **EQ** desktop layout while phones organize controls into **EQ**, **Device**, **Profiles**, and **Settings** tabs.

## Platform Setup

### Windows

1. Download the Windows release `.zip` archive from [Releases](https://github.com/rpalik/lifeme-peq/releases).
2. Extract all files into a dedicated folder.
3. Run `meizupeq.exe`.

### Android

Install the APK from [Releases](https://github.com/rpalik/lifeme-peq/releases) and connect your DAC over USB-C / OTG. Android will prompt for USB device permission the first time the app accesses the dongle. If you want Android to offer opening MeizuPEQ automatically whenever the dongle is plugged in, enable **Settings → Open when device is plugged in** (disabled by default).

### Web (WebHID)

Open [**MeizuPEQ Web App**](https://rpalik.github.io/lifeme-peq/) in a Chromium-based desktop browser (Chrome, Edge, Opera, or Chromium). Click **Connect Device** in the **Device** panel to grant USB HID access to your Lifeme DAC. Once loaded, the app can also be installed from **Settings → Web App** (or the browser's install button) for offline use.

## Usage

Plug in your Meizu Lifeme Mblu DAC and click **Refresh List** (`F5`)—on the web, click **Connect Device** first—then select it from the **Device** list. The app filters for Lifeme dongles automatically; if multiple Lifeme devices are connected, select the target device or specify its `PID`.

On phones and narrow windows, **Load EQ from Device** and **Push EQ to Device** remain pinned in the top app bar for quick access from any tab.

### Editing & Pushing an EQ

1. Tap/click the graph to place a band and drag its handle, or type exact frequency (`Hz`), gain (`dB`), and `Q` values in **Selected Filter**. Changes update immediately.
2. Choose the filter curve shape in **Type** (`PK`, `LSQ`, `HSQ`, `LP`, `HP`).
3. To edit multiple bands together, `Ctrl`/`Shift`-click them in the **Filters** list (or long-press on touch); editing a field updates all selected bands.
4. Set your desired **Volume** (`0–100`) and click **Push EQ to Device** (`Ctrl+P`). After confirmation, MeizuPEQ switches the dongle to the `USER` preset slot, writes your bands (padded up to **Max filters**), and preserves your DAC filter and output gain.

The dashed **FLAT** line on the graph shows the flat un-equalized response relative to preamp: for example, with a `−6 dB` preamp it sits at `+6 dB`. Portions of the curve above this line are louder than bypassed audio. Toggle visibility with **FLAT** in the corner of the graph.

### Hardware Presets, Filters, Gain, Balance & LED

- **EQ Presets**: Click any of `FLAT`, `POP`, `ROCK`, `VOICE`, `BASS`, `MOVIE`, `GAME`, or `USER` in the **EQ** box to switch the dongle's active hardware EQ mode immediately. The currently active preset is highlighted in accent blue.
- **DAC Filters & Gain**: Open **Filters & Gain** from the top bar on desktop/web, or scroll to **Filters** and **Gain** on the **Device** tab on mobile. The active filter (`FAST-LL`, `FAST-PC`, `SLOW-LL`, `SLOW-PC`, `NON OS`) and gain level (`Low` / `Medium` / `High`, depending on model) are fetched from the dongle and marked with a checkmark.
- **Channel Balance**: Adjust **Channel Balance** (`L12..L1`, `0`, `R1..R12`) right below **Gain** using the stepped slider (writes on release) or `-`/`+` step buttons (writes immediately).
- **LED Indicator**: Toggle **LED indicator** in the **LED** box directly below **Channel Balance**. Its state is read when the view opens and updates immediately on switch without affecting any other dongle settings.

### AutoEQ

1. Click **Compute AutoEQ** (`Ctrl+Shift+A`).
2. On first use, choose **Download Online Database** (AutoEq measurements on GitHub) or **Choose Local Folder...** containing `.txt`/`.csv` measurement files. Your choice is saved.
3. Search for and pick your headphone/IEM model (multiple measurement sources appear in brackets). Online downloads are cached locally; use **Browse File Instead...** for a single local file or **Change Database...** to switch sources.
4. Choose a target response: flat, an AutoEq library target (Harman, diffuse field, etc.), or a custom target file.
5. Review the generated bands and preamp, then push to your DAC.

> **Note:** Local **Compute AutoEQ** uses a ported optimizer whose curves can differ slightly from `autoeq.app` or `hangout.audio`. For reference AutoEq results, use **Load Pre-computed AutoEQ** (`Ctrl+Shift+L`), which downloads the `ParametricEQ.txt` generated by the AutoEq project directly (online database required).

### Profile Library & `.txt` Backups

The **Library** panel (**Profiles** tab on phones) stores named profiles inside the app:

- **Save to Library** (`Ctrl+Shift+S`) saves the active EQ curve under a custom name and marks it with a checkmark until modified.
- Click/tap a saved profile to load it (undoable), or open its menu to **Rename**, **Export to File**, or **Delete**.
- **Import File to Library** imports a `.txt` profile into the library.
- **Load Profile from File** (`Ctrl+O`) and **Save Profile to File** (`Ctrl+S`) read and export standalone EqualizerAPO `.txt` files. Pushing tracks the last library profile written per device, and **Load EQ from Device** matches recognized curves back to library entries.

### Settings & Diagnostics

Open **Settings** (gear icon on desktop/web, **Settings** tab on phones) to configure:

- **Flat reference line** and **Show Q as bandwidth**
- **Max filters** (`1–8`, whole integers only; defines how many filter slots pushes pad to and how many bands AutoEQ generates)
- **Open when device is plugged in** (Android only, off by default)
- **Web App** PWA installation status (Web only)
- **Log** (device communication log and copyable platform diagnostics for bug reports) and **About MeizuPEQ** (version and repository links)

Use **Get Slot / Version** (`Ctrl+G`) in the **Device** panel to inspect the dongle's firmware version, active EQ preset tag, and recorded slot history.

### Keyboard Shortcuts

Shortcuts also appear in button tooltips on desktop and web.

| Shortcut | Action |
|---|---|
| `Ctrl+Z` | Undo |
| `Ctrl+Y` / `Ctrl+Shift+Z` | Redo |
| `Ctrl+B` | Add Band |
| `Ctrl+D` | Delete Band |
| `Ctrl+Shift+D` | Delete All |
| `Ctrl+E` | Load EQ from Device |
| `Ctrl+S` | Save Profile to File |
| `Ctrl+Shift+S` | Save to Library |
| `Ctrl+O` | Load Profile from File |
| `Ctrl+Shift+A` | Compute AutoEQ |
| `Ctrl+Shift+L` | Load Pre-computed AutoEQ |
| `Ctrl+P` | Push EQ to Device |
| `F5` | Refresh List |
| `Ctrl+G` | Get Slot / Version |

## Profile Format

Compatible with the EqualizerAPO / `eq.hangout.audio` `.txt` format (supports both `.` and `,` decimal separators):

```text
Preamp: -6.0 dB
Filter 1: ON PK Fc 1000.0 Hz Gain 3.5 dB Q 1.000
Filter 2: ON LS Fc 80.0 Hz Gain -2.0 dB Q 0.707
Filter 3: OFF PK Fc 100.0 Hz Gain 0.0 dB Q 1.000
```

Supported filter types: `PK`, `LS`/`LSC`/`LSQ`, `HS`/`HSC`/`HSQ`, `LP`, `HP`. `OFF` bands and peaking/shelf bands with `0 dB` gain are ignored on load.

## Supported Hardware

Meizu Lifeme Mblu USB-C HID DAC dongles (Vendor ID `0x3302` and HID devices containing `lifeme` in their product name).

## Building from Source

Requires the [Flutter SDK](https://docs.flutter.dev/get-started/install) (stable channel).

```bash
flutter pub get
flutter test
flutter run --dart-define=APP_VERSION=0.4
flutter build windows --release --dart-define=APP_VERSION=0.4
flutter build apk --release --dart-define=APP_VERSION=0.4
flutter build web --release --no-web-resources-cdn --dart-define=APP_VERSION=0.4
```
