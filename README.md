<p align="center">
  <img src="docs/assets/logo.png" alt="NEON Remote" width="120" />
</p>

<h1 align="center">NEON Remote (Universal Remote)</h1>

<p align="center">
  A lightweight, low-latency, customizable universal TV &amp; appliance remote built with
  Flutter. Discover, pair, and control Android TV / Google TV, CVTE smart boards, Roku,
  Samsung, and LG TVs over your local Wi-Fi — plus infrared &amp; Wi-Fi home appliances
  (ACs, fans, lights, projectors, soundbars, and more).
</p>

<p align="center">
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-3.41+-02569B?logo=flutter&logoColor=white" alt="Flutter" /></a>
  <a href="https://dart.dev"><img src="https://img.shields.io/badge/Dart-3.11+-0175C2?logo=dart&logoColor=white" alt="Dart" /></a>
  <img src="https://img.shields.io/badge/version-1.1.2%2B6-5B8CFF" alt="Version" />
  <img src="https://img.shields.io/badge/platform-Android%20%7C%20iOS-555" alt="Platform" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="License" /></a>
  <img src="https://img.shields.io/badge/tests-228%20passing-brightgreen" alt="Tests" />
</p>

---

## Overview

**NEON Remote** extends the open-source **Universal-Remote** project into a fast, tactile, daily-driver Android TV remote while preserving multi-brand TV and home-appliance support. It communicates directly with each device on your local network — no cloud account, no external server, and no companion hub required.

## Screenshots

<p align="center">
  <img src="docs/screenshots/discovery.png" alt="Device discovery and saved TVs" width="210" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/remote_classic.png" alt="Classic remote layout" width="210" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/remote_custom.png" alt="Right-handed Custom remote layout" width="210" />
</p>

<p align="center">
  <img src="docs/screenshots/layout_editor.png" alt="Visual drag-and-drop layout builder" width="210" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/tv_apps_sheet.png" alt="TV Apps Quick Access sheet" width="210" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/text_input_sheet.png" alt="Unified Text Input and IME sync" width="210" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/settings.png" alt="Settings, layouts, haptics, and diagnostics" width="210" />
</p>

---

## Key Features

### 1. Reliable Pairing Persistence & Smart Reconnection
- **Hardware-backed credential storage:** Android TV TLS client certificates/keys and Samsung/LG tokens are persisted in the OS keystore (`flutter_secure_storage`), never in plaintext `SharedPreferences`.
- **Automatic IP rebinding:** Paired TVs are tracked by stable device identity (mDNS service name / SSDP UUID), so DHCP IP changes automatically rebind and reconnect without asking to re-pair.
- **Transient-failure resilience:** Offline TVs or startup timeouts trigger bounded automatic reconnect retries instead of wiping saved credentials or popping the pairing screen unexpectedly.

### 2. Three Remote Layouts & Visual Drag-and-Drop Builder
- **Classic Layout:** Preserved traditional TV remote with Power, Guide, Input, Home, circular D-pad with OK/Info/Back/TV Settings, vertical Volume & Channel rockers, Mute, Text Input, and Mic.
- **Custom Layout (Right-Handed Ergonomic):** Moves **Home** and **TV Apps Quick Access** to the lower-left thumb zone and places the **Volume** rocker on the lower-right for effortless one-handed use.
- **Create Your Own (Visual Grid Builder):**
  - Drag-and-drop or tap-to-place controls from the horizontally scrollable **Control Palette** onto a customizable grid (`LayoutEditorScreen`).
  - Resize controls, undo/redo edits, preview safely without sending TV commands, and save/duplicate/switch between multiple custom layouts.
  - **Custom Macro Buttons:** Build custom-labeled, colored, icon-picked buttons backed by an allowlisted `CommandRegistry` supporting multi-step sequences with configurable step delays.

### 3. Dual-Mode Voice Input
NEON Remote cleanly separates TV-side voice search from phone-side speech dictation:
- **TV Voice Search (Native Android TV Remote v2 PCM streaming):**
  - **Passive TV-initiated:** Automatically streams live 16-bit PCM audio when a TV app (e.g., YouTube search) opens its on-screen mic (`remote_voice_begin`), and stops cleanly on `remote_voice_end` or silence.
  - **Active Hold-to-Speak:** Pressing and holding the Mic button pre-warms native Android `AudioRecord` capture immediately, opens the TV voice session, flushes pre-roll audio, and streams while held with a brief release tail so early/final words aren't clipped.
  - **Tap-to-Toggle:** Tap the Mic button once to start TV voice search and tap again (or Stop) to end.
- **On-Device Phone Dictation:**
  - Inside the **Text Input** sheet, **Dictate Text** uses Android's on-device `SpeechRecognizer` (`createOnDeviceSpeechRecognizer`) to transcribe speech locally into the editable text box in **Append** or **Replace** mode so you can review or edit before submitting.

### 4. Unified Text Input & TV IME Synchronization
- Single unified **Text Input** sheet replacing legacy keyboard/typing duplicates.
- Automatically detects active Android TV IME sessions (`TV IME synced` badge) and sends atomic `RemoteImeBatchEdit` updates with tracked `ime_counter` and `field_counter`.
- Falls back cleanly to a coalesced, character-diffed keycode queue (`Direct key input`) for apps like YouTube Cobalt that do not expose standard Android IME fields — keeping backspaces, clears, and rapid edits synchronized.

### 5. TV Apps Quick Access
- Dedicated **TV Apps Quick Access** sheet (`RemoteAppLinkLaunchRequest`) to launch **YouTube**, **JioHotstar**, **Amazon Prime Video**, and **Netflix** directly on the connected TV (never on the phone), with editable app link URIs.

### 6. Tactile Haptics & Low-Latency Command Delivery
- **Native Android Vibration (`MainActivity.kt`):** Uses `VibrationEffect.createOneShot` with `VibrationAttributes.USAGE_MEDIA` (API 33+) / `AudioAttributes.USAGE_MEDIA` (API 26–32), calibrated per hardware motor (`hasAmplitudeControl()`) and action tier (normal/D-pad, OK/Home/Back confirm, Power/heavy), with an 85 ms haptic-only cooldown that never suppresses or delays TV commands.
- **Low-Latency Dispatch (`RemoteClient` & `glass.dart`):**
  - `SocketOption.tcpNoDelay = true` on the TLS control socket prevents Nagle buffering delays on small key packets.
  - Pre-framed `RemoteKeyInject` wire packet cache (`_keyFrameCache`) avoids repeated protobuf allocation on every tap.
  - `triggerOnDown` on discrete remote buttons and `Listener`-backed `HoldRepeat` with chained one-shot timers eliminate gesture-arena release lag and stale repeat bursts.
- **Diagnostics (`Settings → Diagnostics`):** Includes **Test Vib**, attribute probe chips (**PhysEmu**, **Touch**, **Media**, **Default**), latency summary (`avg` / `p95` / `max`), and a privacy-safe in-memory event log viewer/exporter (`DiagnosticLog`).

---

## Supported TVs & Protocols

| Brand / Platform | Protocol | Transport | Pairing |
|---|---|---|---|
| Android TV / Google TV | Android TV Remote v2 | TLS + protobuf (port `6466`) | 6-hex on-screen code |
| CVTE / Bytello Smart Boards | Bytello control | WebSocket (port `8125`) | PIN code |
| Roku | External Control Protocol (ECP) | HTTP (port `8060`) | None required |
| Samsung (Tizen) | Samsung remote control v2 | Secure WebSocket (port `8002`) | On-screen approval |
| LG (webOS) | SSAP | WebSocket (port `3000`) | On-screen approval |
| Legacy IR TVs | NEC infrared | Phone IR emitter | None required |

---

## Appliance Control (IR & Wi-Fi)

Beyond network TVs, the **Appliances** tab controls IR and Wi-Fi appliances across **40+ brands** and **10 device categories**:

| Category | Controls |
|---|---|
| Air Conditioner | Thermostat dial, mode, fan speed, swing (14 stateful per-brand encoders) |
| Fan / Heater | Power, speed / heat steps, oscillation |
| Light | Power, brightness slider |
| TV / Set-Top Box / DVD / Projector / Soundbar / Radio | Power, D-pad, volume/channel, transport, inputs, numeric keypad |

Commands are delivered via the **phone's built-in IR blaster** (`ConsumerIrManager`), a **Wi-Fi IR hub**, or **direct Wi-Fi APIs**.

---

## Architecture

```text
lib/
  atv/
    atv_controller.dart     # App state, saved TVs, reconnection, coalesced text sync, voice modes
    backend.dart            # RemoteBackend, ImeCapableBackend, VoiceSessionBackend interfaces
    remote_client.dart      # Android TV Remote v2 TLS socket, TCP_NODELAY, key-frame cache, voice/IME
    messages.dart           # Protobuf message builders & incoming message parsers
    pairing_client.dart     # TLS pairing handshake & secret verification
    discovery.dart          # mDNS and SSDP device discovery
    diagnostics.dart        # Privacy-safe ring-buffer logger & monotonic CommandLatencyTracker
    voice_mic.dart          # Native AudioRecord PCM stream + record fallback
    on_device_speech.dart   # Android on-device SpeechRecognizer bridge
    secret_store.dart       # OS keystore credential persistence
    googletv_backend.dart / cvte_backend.dart / roku_backend.dart / samsung_backend.dart / lg_backend.dart / ir_backend.dart
  appliances/               # IR & Wi-Fi appliance models, brand catalog, 14 stateful AC encoders
  proto/                    # Hand-written protobuf wire codec (no protoc dependency)
  i18n/                     # English & Arabic localization with full RTL layout support
  ui/
    remote_screen.dart      # Classic & Custom remote layouts, Text Input sheet, dual-mode Mic
    layout_editor_screen.dart # Visual drag-and-drop grid builder & custom macro button editor
    settings_screen.dart    # Layout selection, language, haptics toggle, Diagnostics sheet
    pairing_screen.dart     # TV discovery, manual IP, pairing code entry
    appliances_screen.dart  # Appliance wizard & device-specific panels
    widgets/                # Glass UI primitives, HoldRepeat, TV Apps sheet, UserCustomLayoutView
android/
  app/src/main/kotlin/com/molood/atv_remote/MainActivity.kt
                            # Native Android Vibrator (USAGE_MEDIA), AudioRecord PCM, SpeechRecognizer, IR
```

---

## Getting Started

### Prerequisites
- Flutter `3.41+` / Dart `3.11+`
- Android SDK (and Xcode for iOS builds)

### Run & Test

```bash
flutter pub get
flutter analyze
flutter test
```

### Build Optimized ARM64 Release APK

```bash
flutter build apk --release --target-platform android-arm64 --split-per-abi
```

Output APK: `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`

---

## Permissions & Privacy

- **Local network / Wi-Fi state:** mDNS & SSDP TV discovery and local socket control.
- **Microphone (`RECORD_AUDIO`):** Requested only when using TV voice search or on-device dictation.
- **Vibration (`VIBRATE`):** Tactile remote button feedback.
- **Infrared (`TRANSMIT_IR`):** Controls IR appliances on phones with an IR emitter.
- **Privacy:** All control traffic stays strictly on your local network. No analytics, cloud telemetry, or external servers are used, and diagnostic logs never store raw typed text or audio samples.

---

## License & Attribution

Released under the **MIT License** — see [LICENSE](LICENSE) for full details.
Built as an extension of [Universal-Remote](https://github.com/amolood/Universal-Remote) by `amolood`.
