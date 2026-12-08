import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backend.dart';
import 'certificate.dart';
import 'cvte_backend.dart';
import 'cvte_pin.dart';
import 'diagnostics.dart';
import 'discovery.dart';
import 'air_mouse.dart';
import 'googletv_backend.dart';
import 'ir_backend.dart';
import 'key_codes.dart';
import 'lg_backend.dart';
import 'log.dart';
import 'on_device_speech.dart';
import 'roku_backend.dart';
import 'samsung_backend.dart';
import 'paired_tv.dart';
import 'secret_store.dart';
import 'pairing_client.dart';
import 'remote_client.dart';
import 'voice_mic.dart';
import '../i18n/strings.dart';
import '../ui/layout_models.dart';
import '../ui/theme.dart' show Haptics;

export '../i18n/strings.dart' show AppLang, AppLangInfo;

export 'backend.dart'
    show
        RemoteProtocol,
        RemoteProtocolLabel,
        RemoteTextFieldStatus,
        RemoteVoiceBeginEvent,
        RemoteVoiceEndEvent,
        RemoteVoiceEvent;
export 'roku_backend.dart' show RokuApp;
// RemoteLayout / RemoteLayoutInfo are defined in this file and available to importers.

/// Available remote control layouts the user can pick in Settings.
enum RemoteLayout {
  /// Original Classic TV-remote layout (preserved).
  classic,

  /// Right-handed ergonomic preset based on Classic.
  custom,

  /// User-created layout built in the visual grid editor.
  userCustom,
}

extension RemoteLayoutInfo on RemoteLayout {
  String get label => switch (this) {
        RemoteLayout.classic => 'Classic',
        RemoteLayout.custom => 'Custom',
        RemoteLayout.userCustom => 'Create Your Own',
      };

  String get description => switch (this) {
        RemoteLayout.classic =>
          'Original TV-style: circular D-pad, side VOL & CH',
        RemoteLayout.custom =>
          'Right-handed ergonomic: Home & Apps left, VOL right',
        RemoteLayout.userCustom =>
          'Visual drag-and-drop grid builder with custom buttons',
      };
}

/// Active microphone mode for NEON Remote's voice workflows.
enum VoiceMode {
  idle,
  passiveTv,
  activeHold,
  nativeTv,
  phoneDictation,
}

/// Which top-level screen the app is showing.
enum AppStage {
  /// Browsing / scanning for TVs (and listing saved ones).
  discovery,

  /// A TV is selected and pairing is in progress; the code-entry UI is shown.
  pairing,

  /// Connected (or attempting to reconnect) to a TV — the remote is shown.
  remote,
}

/// App-wide state: owns the saved TVs, the active pairing session, and the
/// live remote connection. Exposed to the UI via [ChangeNotifier].
class AtvController extends ChangeNotifier {
  static const _kTvs = 'atv_paired_tvs';
  static const _kLayout = 'atv_layout';
  static const _kLayoutSchemaVersion = 'atv_layout_schema_version';
  static const _kCustomLayouts = 'atv_custom_layouts_v2';
  static const _kActiveCustomLayoutId = 'atv_active_custom_layout_id';
  static const _kAppShortcuts = 'neon_app_shortcuts_v1';
  static const _kHaptics = 'atv_haptics';
  static const _kLang = 'atv_lang';
  static const _kOnboarded = 'atv_onboarded';
  static const _kMouseSens = 'atv_mouse_sens';
  // Legacy single-TV keys (migrated on first load).
  static const _kCertPem = 'atv_cert_pem';
  static const _kKeyPem = 'atv_key_pem';
  static const _kHost = 'atv_host';
  static const _kName = 'atv_name';

  /// Secure store for per-TV credentials (certs, keys, Samsung/LG tokens).
  final SecretStore _secrets;
  final Future<List<DiscoveredTv>> Function() _discoverFn;
  final RemoteBackend Function(PairedTv tv)? _backendFactory;
  final VoiceMic _mic;
  final OnDeviceSpeech _speech;
  final Duration _keySyncDelay;
  final Duration _holdReleaseTailDelay;

  AtvController({
    SecretStore? secrets,
    Future<List<DiscoveredTv>> Function()? discoverFn,
    RemoteBackend Function(PairedTv tv)? backendFactory,
    VoiceMic? mic,
    OnDeviceSpeech? speech,
    Duration keySyncDelay = const Duration(milliseconds: 18),
    Duration holdReleaseTailDelay = const Duration(milliseconds: 120),
  })  : _secrets = secrets ?? SecretStore(),
        _discoverFn = discoverFn ?? TvDiscovery.discover,
        _backendFactory = backendFactory,
        _mic = mic ?? VoiceMic(),
        _speech = speech ?? OnDeviceSpeech(),
        _keySyncDelay = keySyncDelay,
        _holdReleaseTailDelay = holdReleaseTailDelay;

  /// All TVs we've paired with, most-recently-used first.
  List<PairedTv> pairedTvs = [];

  /// The TV currently being controlled (or pairing with).
  PairedTv? _active;

  /// During first-time pairing we hold the candidate identity here until the
  /// code is confirmed, then promote it into [pairedTvs].
  ClientCertificate? _pendingCert;
  String? _pendingHost;
  String? _pendingName;
  String _pendingDeviceId = '';
  RemoteProtocol _pendingProtocol = RemoteProtocol.googleTv;

  PairingClient? _pairing;
  RemoteBackend? _backend;
  StreamSubscription<RemoteConnectionState>? _backendSub;
  StreamSubscription<RemoteTextFieldStatus?>? _imeSub;
  StreamSubscription<RemoteVoiceEvent>? _voiceEventSub;
  RemoteTextFieldStatus? imeStatus;

  // Auto-reconnect state.
  Timer? _retryTimer;
  int _retryCount = 0;
  bool _disposed = false;
  bool _userDisconnected = false; // suppress auto-retry on manual disconnect

  RemoteConnectionState connection = RemoteConnectionState.disconnected;
  String? lastError;
  bool authRejected = false;
  bool busy = false;
  AppStage stage = AppStage.discovery;
  bool loading = true;

  /// True while we're waiting for the user to accept an on-screen approval on
  /// a Samsung/LG TV during first-time pairing. Drives a UI hint.
  bool approvalPending = false;

  List<DiscoveredTv> discovered = const [];
  bool scanning = false;

  /// The user's chosen remote layout (persisted). Classic is the default.
  RemoteLayout layout = RemoteLayout.classic;
  List<CustomLayoutDef> customLayouts = [];
  String? activeCustomLayoutId;
  List<TvAppShortcut> appShortcuts = List.of(TvAppShortcut.defaults);

  /// Whether haptic feedback is enabled (persisted).
  bool hapticsEnabled = true;

  /// UI language (persisted). Defaults to device locale on first run.
  AppLang lang = AppLang.en;

  /// Whether the user has completed first-run onboarding.
  bool onboarded = false;

  /// App version shown in Settings → About.
  String get appVersion => '1.1.2';

  String? get host => _active?.host ?? _pendingHost;
  String get tvName {
    final n = _active?.name ?? _pendingName;
    if (n != null && n.isNotEmpty) return n;
    final h = host;
    final match = discovered.where((d) => d.host == h);
    if (match.isNotEmpty) return match.first.name;
    return 'TV';
  }

  bool get isConnected => connection == RemoteConnectionState.connected;
  bool get hasPairedTvs => pairedTvs.isNotEmpty;

  int _now() => DateTime.now().millisecondsSinceEpoch;

  /// Loads saved TVs from disk (migrating any legacy single-TV record).
  Future<void> load() async {
    // Keep the splash up long enough for its intro animation to read, but run
    // that minimum concurrently with the real load — so startup is max(load,
    // splash) rather than load + a fixed penalty.
    final minSplash = Future<void>.delayed(const Duration(milliseconds: 700));
    final prefs = await SharedPreferences.getInstance();
    final rawTvs = prefs.getString(_kTvs);

    if (PairedTv.listHasInlineSecrets(rawTvs)) {
      // Upgrade: older builds kept cert/key/token inline in SharedPreferences.
      // Move every secret into the OS keystore, then rewrite the list without
      // them so the plaintext copy is gone after this run.
      final legacy = PairedTv.decodeList(rawTvs, legacy: true);
      for (final tv in legacy) {
        await _secrets.write(tv.id, tv.secrets);
      }
      pairedTvs = legacy.map((t) => t.withSecrets(t.secrets)).toList();
      await _persist();
    } else {
      pairedTvs = PairedTv.decodeList(rawTvs);
      // Rehydrate each TV's credentials from secure storage, migrating from
      // legacy host-keyed entries if the TV gained a stable deviceId.
      for (var i = 0; i < pairedTvs.length; i++) {
        final tv = pairedTvs[i];
        var s = await _secrets.read(tv.id);
        if (s.isEmpty && tv.deviceId.isNotEmpty) {
          final legacyId = SecretStore.idFor(tv.protocol.name, tv.host);
          final legacySecrets = await _secrets.read(legacyId);
          if (!legacySecrets.isEmpty) {
            await _secrets.write(tv.id, legacySecrets);
            s = legacySecrets;
          }
        }
        if (!s.isEmpty) pairedTvs[i] = tv.withSecrets(s);
      }
    }
    customLayouts =
        CustomLayoutDef.decodeList(prefs.getString(_kCustomLayouts));
    activeCustomLayoutId = prefs.getString(_kActiveCustomLayoutId);
    appShortcuts = TvAppShortcut.decodeList(prefs.getString(_kAppShortcuts));

    final schemaVersion = prefs.getInt(_kLayoutSchemaVersion) ?? 1;
    final rawLayout = prefs.getString(_kLayout);
    layout = _migrateLayout(rawLayout);
    if (layout == RemoteLayout.userCustom && activeCustomLayout == null) {
      layout = RemoteLayout.classic;
    }
    if (schemaVersion < LayoutSchema.currentVersion) {
      await prefs.setInt(_kLayoutSchemaVersion, LayoutSchema.currentVersion);
      await prefs.setString(_kLayout, layout.name);
    }
    hapticsEnabled = prefs.getBool(_kHaptics) ?? true;
    Haptics.enabled = hapticsEnabled;
    onboarded = prefs.getBool(_kOnboarded) ?? false;
    mouseSensitivity = (prefs.getDouble(_kMouseSens) ?? 1.0).clamp(0.5, 2.0);
    _airMouse = AirMouse(sensitivity: 14.0 * mouseSensitivity);
    final savedLang = prefs.getString(_kLang);
    if (savedLang != null) {
      lang = AppLang.values.firstWhere((l) => l.code == savedLang,
          orElse: () => AppLang.en);
    } else {
      // First run: follow the device language (Arabic if the system is Arabic).
      lang = PlatformDispatcher.instance.locale.languageCode.startsWith('ar')
          ? AppLang.ar
          : AppLang.en;
    }

    // Migrate a legacy single saved pairing into the list.
    if (pairedTvs.isEmpty) {
      final c = prefs.getString(_kCertPem);
      final k = prefs.getString(_kKeyPem);
      final h = prefs.getString(_kHost);
      if (c != null && k != null && h != null) {
        final migrated = PairedTv(
          host: h,
          name: prefs.getString(_kName) ?? 'TV',
          certPem: c,
          keyPem: k,
          lastUsed: _now(),
        );
        await _secrets.write(migrated.id, migrated.secrets);
        pairedTvs = [migrated];
        await _persist();
        await prefs.remove(_kCertPem);
        await prefs.remove(_kKeyPem);
        await prefs.remove(_kHost);
        await prefs.remove(_kName);
      }
    }

    _sortTvs();
    // If we have saved TVs, open straight into the remote for the most recent.
    if (pairedTvs.isNotEmpty) {
      _active = pairedTvs.first;
      stage = AppStage.remote;
    }
    await minSplash;
    loading = false;
    notifyListeners();
  }

  void _sortTvs() =>
      pairedTvs.sort((a, b) => b.lastUsed.compareTo(a.lastUsed));

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    // Metadata only — never write cert/key/token to SharedPreferences.
    await prefs.setString(_kTvs, PairedTv.encodeList(pairedTvs));
    // Secrets go to the OS keystore, keyed per TV.
    for (final tv in pairedTvs) {
      if (!tv.secrets.isEmpty) await _secrets.write(tv.id, tv.secrets);
    }
  }

  void _upsert(PairedTv tv) {
    pairedTvs.removeWhere((t) =>
        t.protocol == tv.protocol &&
        ((tv.deviceId.isNotEmpty && t.deviceId == tv.deviceId) ||
            t.host == tv.host));
    pairedTvs.insert(0, tv);
    _sortTvs();
  }

  /// The TV currently being controlled (null before any pairing).
  PairedTv? get activeTv => _active;

  /// Renames a paired TV (the active one if [tv] is omitted) and persists it.
  Future<void> rename(String newName, [PairedTv? tv]) async {
    final target = tv ?? _active;
    final name = newName.trim();
    if (target == null || name.isEmpty || name == target.name) return;
    final updated = target.copyWith(name: name);
    _upsert(updated);
    if (_active?.host == target.host && _active?.protocol == target.protocol) {
      _active = updated;
    }
    await _persist();
    notifyListeners();
  }

  /// Removes the active (or given) TV's pairing.
  Future<void> forget([PairedTv? tv]) async {
    final target = tv ?? _active;
    if (target == null) return;
    final sameActive = _active?.host == target.host &&
        _active?.protocol == target.protocol;
    if (sameActive) _backend?.disconnect();
    pairedTvs.removeWhere(
        (t) => t.host == target.host && t.protocol == target.protocol);
    if (sameActive) _active = null;
    await _secrets.delete(target.id); // wipe credentials from the keystore
    await _persist();
    connection = RemoteConnectionState.disconnected;
    authRejected = false;
    if (_active == null) stage = AppStage.discovery;
    notifyListeners();
  }

  PairedTv? _savedForHostProto(String host, RemoteProtocol protocol) {
    final m = pairedTvs.where((t) => t.host == host && t.protocol == protocol);
    return m.isEmpty ? null : m.first;
  }

  /// Finds a saved TV by stable device id first (survives IP changes), then by
  /// host. [deviceId] may be empty (manual entries / responders with no UUID).
  PairedTv? _savedForDevice(
      String deviceId, String host, RemoteProtocol protocol) {
    if (deviceId.isNotEmpty) {
      final byId = pairedTvs
          .where((t) => t.deviceId == deviceId && t.protocol == protocol);
      if (byId.isNotEmpty) return byId.first;
    }
    return _savedForHostProto(host, protocol);
  }

  // ---------------- Settings ----------------

  /// Toggles haptic feedback and persists it.
  Future<void> setHaptics(bool on) async {
    hapticsEnabled = on;
    Haptics.enabled = on;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kHaptics, on);
  }

  /// Changes the UI language and persists it.
  Future<void> setLang(AppLang l) async {
    if (lang == l) return;
    lang = l;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLang, l.code);
  }

  /// Marks first-run onboarding complete.
  Future<void> completeOnboarding() async {
    onboarded = true;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kOnboarded, true);
  }

  static RemoteLayout _migrateLayout(String? raw) {
    switch (raw) {
      case 'custom':
        return RemoteLayout.custom;
      case 'userCustom':
        return RemoteLayout.userCustom;
      case 'classic':
      case 'balanced':
      case 'minimal':
      case 'touchpad':
      default:
        return RemoteLayout.classic;
    }
  }

  CustomLayoutDef? get activeCustomLayout {
    if (customLayouts.isEmpty) return null;
    if (activeCustomLayoutId != null) {
      for (final l in customLayouts) {
        if (l.id == activeCustomLayoutId) return l;
      }
    }
    return customLayouts.first;
  }

  /// Changes the remote layout and persists it.
  Future<void> setLayout(RemoteLayout l) async {
    if (layout == l) return;
    layout = l;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kLayoutSchemaVersion, LayoutSchema.currentVersion);
    await prefs.setString(_kLayout, l.name);
  }

  Future<void> selectCustomLayout(String id) async {
    if (!customLayouts.any((l) => l.id == id)) return;
    activeCustomLayoutId = id;
    layout = RemoteLayout.userCustom;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kLayoutSchemaVersion, LayoutSchema.currentVersion);
    await prefs.setString(_kActiveCustomLayoutId, id);
    await prefs.setString(_kLayout, RemoteLayout.userCustom.name);
  }

  Future<void> saveCustomLayout(
    CustomLayoutDef def, {
    bool activate = true,
  }) async {
    final idx = customLayouts.indexWhere((l) => l.id == def.id);
    if (idx >= 0) {
      customLayouts[idx] = def;
    } else {
      customLayouts.add(def);
    }
    if (activate) {
      activeCustomLayoutId = def.id;
      layout = RemoteLayout.userCustom;
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kLayoutSchemaVersion, LayoutSchema.currentVersion);
    await prefs.setString(
      _kCustomLayouts,
      CustomLayoutDef.encodeList(customLayouts),
    );
    if (activate) {
      await prefs.setString(_kActiveCustomLayoutId, def.id);
      await prefs.setString(_kLayout, RemoteLayout.userCustom.name);
    }
  }

  Future<CustomLayoutDef?> duplicateCustomLayout(String id) async {
    final idx = customLayouts.indexWhere((l) => l.id == id);
    if (idx < 0) return null;
    final src = customLayouts[idx];
    final copy = src.copyWith(
      id: 'layout_${_now()}',
      name: '${src.name} Copy',
      updatedAt: _now(),
    );
    await saveCustomLayout(copy, activate: false);
    return copy;
  }

  Future<void> deleteCustomLayout(String id) async {
    customLayouts.removeWhere((l) => l.id == id);
    if (activeCustomLayoutId == id) {
      activeCustomLayoutId =
          customLayouts.isNotEmpty ? customLayouts.first.id : null;
      if (layout == RemoteLayout.userCustom && activeCustomLayoutId == null) {
        layout = RemoteLayout.classic;
      }
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kCustomLayouts,
      CustomLayoutDef.encodeList(customLayouts),
    );
    if (activeCustomLayoutId != null) {
      await prefs.setString(_kActiveCustomLayoutId, activeCustomLayoutId!);
    } else {
      await prefs.remove(_kActiveCustomLayoutId);
    }
    await prefs.setString(_kLayout, layout.name);
  }

  Future<void> resetLayoutToDefault() async {
    layout = RemoteLayout.classic;
    activeCustomLayoutId = null;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kLayoutSchemaVersion, LayoutSchema.currentVersion);
    await prefs.setString(_kLayout, RemoteLayout.classic.name);
    await prefs.remove(_kActiveCustomLayoutId);
  }

  Future<void> saveAppShortcuts(List<TvAppShortcut> shortcuts) async {
    appShortcuts = List.of(shortcuts);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kAppShortcuts,
      TvAppShortcut.encodeList(appShortcuts),
    );
  }

  // ---------------- Discovery ----------------

  Future<void> scan() async {
    scanning = true;
    notifyListeners();
    try {
      discovered = await _discoverFn();
    } catch (e) {
      lastError = e.toString();
    } finally {
      scanning = false;
      notifyListeners();
    }
  }

  // ---------------- Connect-or-pair ----------------

  /// Active TV's protocol (defaults to Google TV).
  RemoteProtocol get activeProtocol =>
      _active?.protocol ?? _pendingProtocol;

  /// Selects a discovered TV. Routes by protocol:
  ///  - CVTE: connect directly over WebSocket (no pairing code).
  ///  - Google TV: try saved cert, else start the pairing-code flow.
  Future<void> connectOrPair(
    String host, {
    String? name,
    RemoteProtocol protocol = RemoteProtocol.googleTv,
    int port = 6466,
    String deviceId = '',
  }) async {
    _setBusy(true);
    lastError = null;
    _userDisconnected = false;
    _retryCount = 0;
    try {
      // Reconnect to a saved TV directly. Match by stable device id first (so a
      // changed IP still finds it), then fall back to host.
      final saved = _savedForDevice(deviceId, host, protocol);
      if (saved != null) {
        // The TV may have moved to a new IP — re-bind the saved record to the
        // address we just discovered it at.
        final rebound =
            saved.host != host ? saved.copyWith(host: host) : saved;
        if (saved.host != host) {
          _upsert(rebound);
          await _persist();
        }
        _active = rebound.copyWith(name: name);
        try {
          await _openControl(rebound);
          authRejected = false;
          _markUsed(rebound);
          stage = AppStage.remote;
          notifyListeners();
          return;
        } on RemoteNotPairedException catch (e) {
          // Saved cert was rejected on explicit connect -> allow re-pair flow.
          atvLog('reconnect saved rejected ${rebound.protocol.name}', e);
        } catch (e) {
          atvLog('reconnect saved ${rebound.protocol.name}', e);
          rethrow;
        }
      }

      // Every protocol except Google TV connects directly (some prompt the
      // user on the TV the first time, e.g. Samsung/LG).
      if (protocol != RemoteProtocol.googleTv) {
        final tv = PairedTv(
          host: host,
          name: (name?.isNotEmpty ?? false) ? name! : protocol.label,
          protocol: protocol,
          port: port,
          deviceId: deviceId,
          lastUsed: _now(),
        );
        _active = tv;
        // First Samsung/LG connect pops an approval prompt on the TV — tell the
        // user to look at the screen while we wait for them to accept.
        final needsApproval = (protocol == RemoteProtocol.samsung ||
                protocol == RemoteProtocol.lg) &&
            tv.authToken.isEmpty;
        if (needsApproval) {
          approvalPending = true;
          notifyListeners();
        }
        try {
          await _openControl(tv);
        } catch (e) {
          lastError = 'Could not connect to ${protocol.label} at $host. '
              'Make sure it is on and on the same Wi-Fi'
              '${protocol == RemoteProtocol.samsung || protocol == RemoteProtocol.lg ? ', and accept the prompt on the TV' : ''}.';
          notifyListeners();
          rethrow;
        } finally {
          if (approvalPending) {
            approvalPending = false;
            notifyListeners();
          }
        }
        _upsert(tv);
        await _persist();
        stage = AppStage.remote;
        notifyListeners();
        return;
      }

      // Google TV -> pairing-code flow.
      try {
        await _beginPairing(host, name: name, deviceId: deviceId);
      } on PairingException {
        // Distinguish "TV not in pairing mode" from other failures so the UI
        // can tell the user what to do. Probe both ports concurrently so the
        // error path waits ~3s, not ~6s.
        final probes = await Future.wait([
          _isReachable(host, RemoteClient.port),
          _isReachable(host, PairingClient.port),
        ]);
        final controlUp = probes[0];
        final pairUp = probes[1];
        if (controlUp && !pairUp) {
          throw const PairingException(
              'This TV isn\'t ready to pair. On the TV, open '
              'Settings → Remotes & Accessories → Pair accessory, then tap the '
              'TV here again.');
        }
        rethrow;
      }
      stage = AppStage.pairing;
      notifyListeners();
    } finally {
      _setBusy(false);
    }
  }

  /// Connects to a CVTE TV given only a PIN code (decodes IP+port from it).
  Future<void> connectCvtePin(String pin) async {
    final decoded = CvtePin.decode(pin);
    if (decoded == null) {
      throw const PairingException('Invalid PIN code');
    }
    final (host, port) = decoded;
    await connectOrPair(host,
        protocol: RemoteProtocol.cvte, port: port, name: 'Smart Board');
  }

  Future<void> openSaved(PairedTv tv) => connectOrPair(
        tv.host,
        name: tv.name,
        protocol: tv.protocol,
        port: tv.port,
        deviceId: tv.deviceId,
      );

  void _markUsed(PairedTv tv) {
    final updated = tv.copyWith(lastUsed: _now());
    _upsert(updated);
    _active = updated;
    _persist();
  }

  // ---------------- Pairing (Google TV only) ----------------

  Future<void> _beginPairing(String host,
      {String? name, String deviceId = ''}) async {
    final saved =
        _savedForDevice(deviceId, host, RemoteProtocol.googleTv);
    final clientId = await _secrets.getOrCreateClientId();
    _pendingCert = (saved != null && saved.hasCertificate)
        ? saved.cert
        : await compute(_generateCert, clientId);
    _pendingHost = host;
    _pendingName = name ?? saved?.name;
    _pendingDeviceId = deviceId.isNotEmpty ? deviceId : (saved?.deviceId ?? '');
    _pendingProtocol = RemoteProtocol.googleTv;
    _pairing?.dispose();
    final shortId = clientId.length >= 6 ? clientId.substring(0, 6) : clientId;
    _pairing = PairingClient(
      host: host,
      cert: _pendingCert!,
      clientName: 'NEON Remote-$shortId',
    );
    try {
      await _pairing!.start();
    } catch (e) {
      lastError = e.toString();
      _pairing?.dispose();
      _pairing = null;
      rethrow;
    }
  }

  /// Submits the Google TV pairing code. Saves the TV and connects.
  Future<void> submitCode(String code) async {
    if (_pairing == null) throw const PairingException('Pairing not started');
    _setBusy(true);
    lastError = null;
    try {
      await _pairing!.finish(code);
      final tv = PairedTv(
        host: _pendingHost!,
        name: (_pendingName?.isNotEmpty ?? false) ? _pendingName! : 'TV',
        protocol: RemoteProtocol.googleTv,
        port: 6466,
        certPem: _pendingCert!.certificatePem,
        keyPem: _pendingCert!.privateKeyPem,
        deviceId: _pendingDeviceId,
        lastUsed: _now(),
      );
      _upsert(tv);
      _active = tv;
      authRejected = false;
      await _persist();
      _pairing!.dispose();
      _pairing = null;
      await _openControl(tv);
      stage = AppStage.remote;
    } catch (e) {
      lastError = e.toString();
      rethrow;
    } finally {
      _setBusy(false);
    }
  }

  void cancelPairing() {
    _pairing?.dispose();
    _pairing = null;
    _pendingCert = null;
    _pendingHost = null;
    _pendingName = null;
    stage = _active != null ? AppStage.remote : AppStage.discovery;
    notifyListeners();
  }

  // ---------------- Control ----------------

  /// Reconnects to the active TV using saved credentials without automatically
  /// popping a pairing-code screen on transient network or TV-restart failures.
  Future<void> connect() async {
    var tv = _active;
    if (tv == null) return;
    _userDisconnected = false;
    _setBusy(true);
    lastError = null;
    try {
      if (tv.protocol == RemoteProtocol.googleTv && !tv.hasCertificate) {
        var secrets = await _secrets.read(tv.id);
        if (secrets.isEmpty && tv.deviceId.isNotEmpty) {
          final legacy =
              await _secrets.read(SecretStore.idFor(tv.protocol.name, tv.host));
          if (!legacy.isEmpty) {
            await _secrets.write(tv.id, legacy);
            secrets = legacy;
          }
        }
        if (secrets.isEmpty) {
          authRejected = true;
          lastError = 'Saved credentials not found. Tap Re-pair to connect.';
          return;
        }
        tv = tv.withSecrets(secrets);
        _upsert(tv);
        _active = tv;
      }

      try {
        await _openControl(tv);
        authRejected = false;
        _markUsed(tv);
        return;
      } on RemoteNotPairedException catch (e) {
        // Retry once after a short delay in case the TV was dropping an old
        // session or restarting its remote service.
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        if (_disposed || _userDisconnected) return;
        try {
          await _openControl(tv);
          authRejected = false;
          _markUsed(tv);
          return;
        } on RemoteNotPairedException {
          authRejected = true;
          lastError =
              'TV rejected saved pairing. Tap Re-pair to enter a new code.';
          atvLog('connect auth rejected', e);
          return;
        }
      } catch (e) {
        // Network/timeout/IP change — try resolving the TV's current IP once
        // via mDNS/SSDP before giving up for this attempt.
        atvLog('connect transport error, resolving IP', e);
        final rebound = await _tryResolveMovedIp(tv);
        if (rebound != null) {
          try {
            await _openControl(rebound);
            authRejected = false;
            _markUsed(rebound);
            return;
          } catch (e2) {
            lastError = e2.toString();
          }
        } else {
          lastError = e.toString();
        }
        if (_backend != null) {
          _onUnexpectedDrop(_backend!);
        }
      }
    } finally {
      _setBusy(false);
    }
  }

  /// Attempts to locate [tv] on the network in case DHCP assigned a new IP.
  Future<PairedTv?> _tryResolveMovedIp(PairedTv tv) async {
    try {
      final results = await _discoverFn();
      discovered = results;
      DiscoveredTv? match;
      if (tv.deviceId.isNotEmpty) {
        for (final d in results) {
          if (d.protocol == tv.protocol && d.deviceId == tv.deviceId) {
            match = d;
            break;
          }
        }
      }
      if (match == null && tv.name.isNotEmpty) {
        for (final d in results) {
          if (d.protocol == tv.protocol && d.name == tv.name) {
            match = d;
            break;
          }
        }
      }
      if (match == null) return null;
      if (match.host == tv.host && match.port == tv.port) return null;
      final rebound = tv.copyWith(
        host: match.host,
        port: match.port,
        deviceId: match.deviceId.isNotEmpty ? match.deviceId : tv.deviceId,
      );
      _upsert(rebound);
      _active = rebound;
      await _persist();
      return rebound;
    } catch (_) {
      return null;
    }
  }

  /// Explicitly initiated by the user (e.g. from the Re-pair banner) when the
  /// TV genuinely invalidated its saved pairing certificate.
  Future<void> repairActiveTv() async {
    final tv = _active;
    if (tv == null || tv.protocol != RemoteProtocol.googleTv) return;
    _setBusy(true);
    lastError = null;
    try {
      await _beginPairing(tv.host, name: tv.name, deviceId: tv.deviceId);
      authRejected = false;
      stage = AppStage.pairing;
      notifyListeners();
    } catch (e) {
      lastError = e.toString();
      rethrow;
    } finally {
      _setBusy(false);
    }
  }

  Future<bool> _isReachable(String host, int port) async {
    try {
      final s = await Socket.connect(host, port,
          timeout: const Duration(seconds: 3));
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Builds the right backend for [tv]'s protocol and connects.
  Future<void> _openControl(PairedTv tv) async {
    // Tear down any previous backend + its state listener to avoid leaks and
    // stale "disconnected" events from the old socket racing the new one.
    await _backendSub?.cancel();
    _backendSub = null;
    await _imeSub?.cancel();
    _imeSub = null;
    await _voiceEventSub?.cancel();
    _voiceEventSub = null;
    imeStatus = null;
    _backend?.dispose();

    // Persists a Samsung token / LG client-key obtained during connect.
    void saveToken(String token) {
      final cur = _savedForHostProto(tv.host, tv.protocol) ?? tv;
      final updated = cur.copyWith(authToken: token);
      _upsert(updated);
      _active = updated;
      _persist();
    }

    final RemoteBackend backend;
    if (_backendFactory != null) {
      backend = _backendFactory(tv);
    } else {
      switch (tv.protocol) {
        case RemoteProtocol.cvte:
          backend = CvteBackend(host: tv.host, port: tv.port);
          break;
        case RemoteProtocol.roku:
          backend = RokuBackend(host: tv.host, port: tv.port);
          break;
        case RemoteProtocol.samsung:
          backend = SamsungBackend(
            host: tv.host,
            port: tv.port,
            token: tv.authToken.isEmpty ? null : tv.authToken,
            onToken: saveToken,
          );
          break;
        case RemoteProtocol.lg:
          backend = LgBackend(
            host: tv.host,
            port: tv.port,
            clientKey: tv.authToken.isEmpty ? null : tv.authToken,
            onClientKey: saveToken,
          );
          break;
        case RemoteProtocol.ir:
          backend = IrBackend();
          break;
        case RemoteProtocol.googleTv:
          final ctx = SecurityContext(withTrustedRoots: false);
          ctx.useCertificateChainBytes(_pemBytes(tv.cert.certificatePem));
          ctx.usePrivateKeyBytes(_pemBytes(tv.cert.privateKeyPem));
          backend = GoogleTvBackend(host: tv.host, context: ctx);
          break;
      }
    }
    _backend = backend;
    if (backend is ImeCapableBackend) {
      final imeBackend = backend as ImeCapableBackend;
      imeStatus = imeBackend.imeStatus;
      if (imeStatus != null && !_textSyncActive && _pendingTextTarget == null) {
        _tvSyncedText = imeStatus!.value;
        textInputValue = imeStatus!.value;
      }
      _imeSub = imeBackend.imeStatusStream.listen((status) {
        imeStatus = status;
        if (status != null) {
          _tvSyncedText = status.value;
          DiagnosticLog.instance.record(
            'ime',
            'stream status len=${status.value.length} imeCtr=${status.imeCounter} fldCtr=${status.counterField}',
          );
          if (!_textSyncActive && _pendingTextTarget == null) {
            textInputValue = status.value;
          }
        } else {
          DiagnosticLog.instance.record('ime', 'stream status=null');
          if (!_textSyncActive && _pendingTextTarget == null) {
            _tvSyncedText = '';
          }
        }
        notifyListeners();
      });
    } else {
      imeStatus = null;
    }
    if (backend is VoiceSessionBackend) {
      final voiceBackend = backend as VoiceSessionBackend;
      _voiceEventSub = voiceBackend.voiceEventStream.listen((event) {
        if (event is RemoteVoiceBeginEvent) {
          _handlePassiveVoiceBegin(voiceBackend, event);
        } else if (event is RemoteVoiceEndEvent) {
          _handleRemoteVoiceEnd(event);
        }
      });
    }
    _backendSub = backend.stateStream.listen((s) {
      connection = s;
      DiagnosticLog.instance.record('conn', 'state=${s.name}');
      if (s == RemoteConnectionState.disconnected) {
        imeStatus = null;
        _tvSyncedText = '';
        if (voiceMode == VoiceMode.nativeTv ||
            voiceMode == VoiceMode.passiveTv ||
            voiceMode == VoiceMode.activeHold) {
          stopVoice();
        }
        _onUnexpectedDrop(backend);
      } else if (s == RemoteConnectionState.connected) {
        _retryCount = 0;
        _retryTimer?.cancel();
      }
      notifyListeners();
    });
    await backend.connect();
    connection = backend.state;
    if (backend is ImeCapableBackend) {
      imeStatus = (backend as ImeCapableBackend).imeStatus;
    }
    notifyListeners();
  }

  /// Schedules an automatic reconnect after an unexpected disconnect, with
  /// capped exponential backoff. No-op if the user navigated away, the drop is
  /// for a stale backend, or we're no longer on the remote screen.
  void _onUnexpectedDrop(RemoteBackend backend) {
    if (_disposed || _userDisconnected) return;
    if (backend != _backend) return; // stale backend event
    if (stage != AppStage.remote) return;
    if (_retryCount >= 5) return; // give up after ~30s of tries
    final delaySec = [2, 4, 8, 15, 30][_retryCount];
    _retryCount++;
    _retryTimer?.cancel();
    _retryTimer = Timer(Duration(seconds: delaySec), () {
      if (_disposed || _userDisconnected) return;
      if (stage != AppStage.remote) return;
      if (connection == RemoteConnectionState.connected) return;
      connect();
    });
  }

  /// Returns to discovery without unpairing.
  void backToDiscovery() {
    _userDisconnected = true;
    _retryTimer?.cancel();
    _backend?.disconnect();
    stage = AppStage.discovery;
    notifyListeners();
  }

  void sendKey(int keyCode) {
    if (keyCode == KeyCode.home || keyCode == KeyCode.back) {
      _pendingTextTarget = null;
      _tvSyncedText = '';
      textInputValue = '';
    }
    _backend?.sendKey(keyCode);
  }

  void launchApp(String uri) {
    _pendingTextTarget = null;
    _tvSyncedText = '';
    textInputValue = '';
    _backend?.launchApp(uri);
  }

  /// Launches a configured TV app shortcut strictly on the connected TV.
  Future<bool> launchTvApp(TvAppShortcut app) async {
    if (!isConnected || _backend == null) {
      lastError = 'Connect to your TV first to open ${app.name}.';
      notifyListeners();
      return false;
    }
    if (!RemoteCommandAction.hasSafeAppScheme(app.uri)) {
      lastError = 'Invalid app link for ${app.name}.';
      notifyListeners();
      return false;
    }
    try {
      _backend!.launchApp(app.uri.trim());
      return true;
    } catch (e) {
      lastError = 'Could not launch ${app.name} on TV: $e';
      notifyListeners();
      return false;
    }
  }

  // --- Unified Editable Text Input & Coalescing Sync Queue ---

  /// Authoritative editable text state shown in the phone's Text Input field.
  String textInputValue = '';

  /// Tracks what was last confirmed sent to the TV so deletions, replacements,
  /// clearing, and re-opening never drift.
  String _tvSyncedText = '';
  String? _pendingTextTarget;
  bool _textSyncActive = false;
  Completer<void>? _textSyncIdle;

  /// Controls whether on-device phone dictation appends to or replaces
  /// [textInputValue] inside the Text Input sheet.
  bool dictationReplaceMode = false;

  void setDictationReplaceMode(bool replace) {
    if (dictationReplaceMode == replace) return;
    dictationReplaceMode = replace;
    notifyListeners();
  }

  /// Replaces the authoritative editable text state and queues a coalesced
  /// sync to the TV (either structured Android TV IME batch edit or paced
  /// keycode diff fallback).
  Future<void> updateTextInput(String next) {
    textInputValue = next;
    _pendingTextTarget = next;
    DiagnosticLog.instance.record(
      'text',
      'enqueue len=${next.length} syncedLen=${_tvSyncedText.length} ime=${imeStatus != null}',
    );
    notifyListeners();
    return _drainTextSyncQueue();
  }

  /// Clears both the authoritative phone text field and the synchronized TV
  /// input text.
  Future<void> clearTextInput() => updateTextInput('');

  /// Ensures all pending edits have flushed before confirming with Enter/Search.
  Future<void> submitTextInput() async {
    await _drainTextSyncQueue();
    if (_backend != null && isConnected) {
      _backend!.enter();
    }
  }

  /// Applies dictated words into the authoritative editable text field so the
  /// user can review, backspace, replace, or submit them.
  Future<void> applyDictatedText(
    String text, {
    bool? replaceAll,
    int? selectionStart,
    int? selectionEnd,
  }) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    final doReplace = replaceAll ?? dictationReplaceMode;
    final String next;
    if (doReplace || textInputValue.isEmpty) {
      next = clean;
    } else if (selectionStart != null &&
        selectionEnd != null &&
        selectionStart >= 0 &&
        selectionEnd >= selectionStart &&
        selectionEnd <= textInputValue.length) {
      final before = textInputValue.substring(0, selectionStart);
      final after = textInputValue.substring(selectionEnd);
      final needSpace =
          before.isNotEmpty && !before.endsWith(' ') && !clean.startsWith(' ');
      next = '$before${needSpace ? ' ' : ''}$clean$after';
    } else {
      final needSpace = !textInputValue.endsWith(' ');
      next = '$textInputValue${needSpace ? ' ' : ''}$clean';
    }
    await updateTextInput(next);
  }

  /// Compatibility entry point: keeps callers passing (previous, current)
  /// synchronized without duplicating text or losing deletes.
  void syncTextInput({
    required String previous,
    required String current,
  }) {
    if (previous == current && _tvSyncedText == current) return;
    if (imeStatus == null && !_textSyncActive && _tvSyncedText != previous) {
      _tvSyncedText = _transmittableText(previous);
    }
    updateTextInput(current);
  }

  Future<void> _drainTextSyncQueue() async {
    if (_textSyncActive) {
      return _textSyncIdle?.future ?? Future.value();
    }
    _textSyncActive = true;
    _textSyncIdle = Completer<void>();
    try {
      while (_pendingTextTarget != null) {
        final target = _pendingTextTarget!;
        _pendingTextTarget = null;
        final b = _backend;
        if (b == null || !isConnected) {
          DiagnosticLog.instance.record('text', 'sync skipped: disconnected');
          break;
        }
        try {
          if (imeStatus != null && b is ImeCapableBackend) {
            final imeBackend = b as ImeCapableBackend;
            final cur = imeStatus!.value;
            if (cur == target) {
              _tvSyncedText = target;
              continue;
            }
            if (imeBackend.sendImeReplace(
              replaceStart: 0,
              replaceEnd: cur.length,
              text: target,
            )) {
              imeStatus = imeBackend.imeStatus;
              _tvSyncedText = target;
              DiagnosticLog.instance.record(
                'text',
                'ime replace curLen=${cur.length} -> nextLen=${target.length}',
              );
              continue;
            }
          }

          // Direct keycode injection fallback (e.g. YouTube Cobalt search):
          // filter to keycode-mappable chars so our tracked TV buffer always
          // equals the exact chars on screen and backspaces never drift.
          final mappedTarget = _transmittableText(target);
          final prefix = _commonPrefixLen(_tvSyncedText, mappedTarget);
          final deletes = _tvSyncedText.length - prefix;
          final suffix = mappedTarget.substring(prefix);
          DiagnosticLog.instance.record(
            'text',
            'key fallback dels=$deletes addLen=${suffix.length} curLen=${_tvSyncedText.length}',
          );

          for (var i = 0; i < deletes; i++) {
            if (_backend != b || !isConnected || _pendingTextTarget != null) {
              break;
            }
            b.backspace();
            if (_tvSyncedText.isNotEmpty) {
              _tvSyncedText =
                  _tvSyncedText.substring(0, _tvSyncedText.length - 1);
            }
            if (_keySyncDelay > Duration.zero) {
              await Future<void>.delayed(_keySyncDelay);
            }
          }
          if (_backend != b || !isConnected || _pendingTextTarget != null) {
            continue;
          }

          for (var i = 0; i < suffix.length; i++) {
            if (_backend != b || !isConnected || _pendingTextTarget != null) {
              break;
            }
            final ch = suffix[i];
            b.sendText(ch);
            _tvSyncedText += ch;
            if (_keySyncDelay > Duration.zero && i + 1 < suffix.length) {
              await Future<void>.delayed(_keySyncDelay);
            }
          }
        } catch (e) {
          // Recover cleanly instead of leaving the sync queue wedged or crashing
          // subsequent edits.
          lastError = 'Text sync error: $e';
          DiagnosticLog.instance.record('text', 'sync error=$e');
          if (imeStatus != null && b is ImeCapableBackend) {
            (b as ImeCapableBackend).invalidateIme();
            imeStatus = null;
          }
          notifyListeners();
        }
      }
    } finally {
      _textSyncActive = false;
      final done = _textSyncIdle;
      _textSyncIdle = null;
      done?.complete();
    }
  }

  static int _commonPrefixLen(String a, String b) {
    final limit = math.min(a.length, b.length);
    var i = 0;
    while (i < limit && a.codeUnitAt(i) == b.codeUnitAt(i)) {
      i++;
    }
    return i;
  }

  static String _transmittableText(String input) {
    final sb = StringBuffer();
    for (final ch in input.split('')) {
      if (keyCodeForChar(ch) != null) sb.write(ch);
    }
    return sb.toString();
  }

  /// Inserts completed text (e.g. from on-device dictation) into the single
  /// authoritative editable text state and syncs it to the TV.
  void insertText(String text) {
    applyDictatedText(text);
  }

  /// Roku-only: the apps installed on the active TV (empty for other backends).
  Future<List<RokuApp>> rokuApps() async {
    final b = _backend;
    if (b is RokuBackend) return b.queryApps();
    return const [];
  }

  /// Host/port of the active Roku (for app icon URLs); null otherwise.
  (String, int)? get rokuTarget {
    final b = _backend;
    if (b is RokuBackend) return (b.host, b.port);
    return null;
  }
  void sendText(String text) => _backend?.sendText(text);
  void backspace() => _backend?.backspace();
  void enter() => _backend?.enter();
  void moveCursor(double dx, double dy) => _moveCursor(dx, dy);
  void click() => _backend?.click();

  // --- Mouse / Air mouse ---
  AirMouse _airMouse = AirMouse();
  bool airMouseActive = false;

  /// Air-mouse sensitivity 0.5–2.0 (persisted). 1.0 = default speed.
  double mouseSensitivity = 1.0;

  // For protocols without a real pointer (Android TV), we accumulate cursor
  // deltas and emit a DPAD step once a threshold is crossed.
  double _accX = 0, _accY = 0;
  DateTime _lastDpad = DateTime.fromMillisecondsSinceEpoch(0);

  /// True when the active protocol has a real on-screen pointer (CVTE, LG).
  bool get hasRealPointer =>
      activeProtocol == RemoteProtocol.cvte ||
      activeProtocol == RemoteProtocol.lg;

  /// Routes a pointer delta: a real cursor move on CVTE, or accumulated into
  /// DPAD steps on protocols without a pointer.
  void _moveCursor(double dx, double dy) {
    if (_backend == null) return;
    if (hasRealPointer) {
      _backend!.moveCursor(dx, dy);
      return;
    }
    // Android TV etc.: convert sustained movement into DPAD presses.
    _accX += dx;
    _accY += dy;
    const threshold = 28.0; // pixels before a step fires
    final now = DateTime.now();
    if (now.difference(_lastDpad).inMilliseconds < 90) return; // rate limit
    if (_accX.abs() < threshold && _accY.abs() < threshold) return;
    if (_accX.abs() > _accY.abs()) {
      _backend!.sendKey(_accX > 0 ? KeyCode.dpadRight : KeyCode.dpadLeft);
    } else {
      _backend!.sendKey(_accY > 0 ? KeyCode.dpadDown : KeyCode.dpadUp);
    }
    _accX = 0;
    _accY = 0;
    _lastDpad = now;
  }

  /// Starts the gyroscope air mouse. Movement routes through [_moveCursor].
  /// Stops voice first — the two shouldn't run at once.
  Future<void> startAirMouse() async {
    if (_backend == null || airMouseActive) return;
    if (voiceActive) await stopVoice();
    _accX = 0;
    _accY = 0;
    // Start the on-screen cursor from the middle (real-pointer backends).
    final b = _backend;
    if (b is CvteBackend) b.recenterCursor();
    airMouseActive = true;
    notifyListeners();
    _airMouse.start(_moveCursor);
  }

  Future<void> stopAirMouse() async {
    if (!airMouseActive) return;
    await _airMouse.stop();
    airMouseActive = false;
    notifyListeners();
  }

  /// Updates air-mouse sensitivity (0.5–2.0) and persists it. Rebuilds the
  /// AirMouse with the new scale (restarting it if currently active).
  Future<void> setMouseSensitivity(double value) async {
    mouseSensitivity = value.clamp(0.5, 2.0);
    final wasActive = airMouseActive;
    if (wasActive) await stopAirMouse();
    _airMouse = AirMouse(sensitivity: 14.0 * mouseSensitivity);
    if (wasActive) await startAirMouse();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kMouseSens, mouseSensitivity);
  }

  // --- Voice (Passive TV Search, Active Hold-to-Speak, Tap TV Voice, Text Dictation) ---
  VoiceMode voiceMode = VoiceMode.idle;
  String voiceStatusLabel = '';
  String dictationPartial = '';
  bool get voiceActive => voiceMode != VoiceMode.idle;

  Timer? _voiceMaxTimer;
  Timer? _voiceSilenceTimer;
  Timer? _dictationStopTimer;
  bool _heardSpeech = false;
  bool _dictationInserted = false;
  bool _voiceStarting = false;
  bool _holdActive = false;
  int? _activeVoiceSessionId;

  /// Passive Mode A: TV initiated voice search (e.g. user activated the mic
  /// icon inside a TV app such as YouTube search). Accepts each new session
  /// cleanly across repeated uses, tears down stale prior passive sessions,
  /// verifies mic permission, and streams PCM until silence or TV end.
  Future<void> _handlePassiveVoiceBegin(
    VoiceSessionBackend voiceBackend,
    RemoteVoiceBeginEvent event,
  ) async {
    DiagnosticLog.instance.record(
      'voice',
      'passive begin sid=${event.sessionId} sr=${event.sampleRate} pkg=${event.packageName} curMode=${voiceMode.name} activeSid=$_activeVoiceSessionId',
    );
    if (_disposed || !isConnected) return;
    if (voiceMode == VoiceMode.activeHold) {
      // Hold-to-speak is already owning the session.
      return;
    }
    if (voiceMode == VoiceMode.passiveTv &&
        _activeVoiceSessionId == event.sessionId) {
      // Duplicate begin for the currently active passive session.
      return;
    }
    if (voiceActive) {
      // Cleanly replace any lingering prior session (passive or tap) so
      // repeated TV voice searches never get blocked.
      await _resetLocalVoiceOnly();
    }
    if (_voiceStarting) return;
    _voiceStarting = true;
    try {
      if (!await _mic.ensurePermission()) {
        voiceBackend.rejectVoiceSession(event.sessionId);
        lastError = 'Microphone permission required for TV voice search.';
        DiagnosticLog.instance.record('voice', 'passive denied mic permission');
        notifyListeners();
        return;
      }
      if (!isConnected || _disposed || _backend == null) return;

      _activeVoiceSessionId = event.sessionId;
      voiceBackend.acceptVoiceSession(
        event.sessionId,
        sampleRate: event.sampleRate,
      );
      voiceMode = VoiceMode.passiveTv;
      voiceStatusLabel = 'TV is listening… Speak now';
      dictationPartial = '';
      _heardSpeech = false;
      notifyListeners();

      await _startPcmCapture(
        sampleRate: event.sampleRate,
        allowSilenceAutoStop: true,
        maxDuration: const Duration(seconds: 15),
      );
    } catch (e) {
      await _cleanupFailedVoiceStart('Could not start TV microphone stream: $e');
    } finally {
      _voiceStarting = false;
    }
  }

  Future<void> _resetLocalVoiceOnly() async {
    _voiceMaxTimer?.cancel();
    _voiceMaxTimer = null;
    _voiceSilenceTimer?.cancel();
    _voiceSilenceTimer = null;
    _holdActive = false;
    _heardSpeech = false;
    _activeVoiceSessionId = null;
    await _mic.stop();
    voiceMode = VoiceMode.idle;
    voiceStatusLabel = '';
  }

  Future<void> _handleRemoteVoiceEnd(RemoteVoiceEndEvent event) async {
    DiagnosticLog.instance.record(
      'voice',
      'remote end sid=${event.sessionId} activeSid=$_activeVoiceSessionId mode=${voiceMode.name}',
    );
    if (voiceMode != VoiceMode.passiveTv &&
        voiceMode != VoiceMode.activeHold &&
        voiceMode != VoiceMode.nativeTv) {
      return;
    }
    if (event.sessionId != 0 &&
        _activeVoiceSessionId != null &&
        event.sessionId != _activeVoiceSessionId) {
      // Ignore stale end event from a previous session.
      return;
    }
    await _resetLocalVoiceOnly();
    notifyListeners();
  }

  /// Active Mode B (Hold-to-Speak): presses down the Mic button to pre-warm
  /// audio capture immediately, opens a TV voice session, flushes pre-roll
  /// audio once TV accepts, and streams continuously while held.
  Future<bool> startHoldVoice() async {
    DiagnosticLog.instance.record(
      'voice',
      'hold start requested mode=${voiceMode.name} starting=$_voiceStarting connected=$isConnected',
    );
    if (_backend == null || !isConnected) {
      lastError = 'Connect to your TV first.';
      notifyListeners();
      return false;
    }
    if (voiceMode == VoiceMode.passiveTv) {
      _voiceSilenceTimer?.cancel();
      _voiceSilenceTimer = null;
      _holdActive = true;
      voiceMode = VoiceMode.activeHold;
      voiceStatusLabel = 'Streaming to TV… Release to send';
      DiagnosticLog.instance.record('voice', 'hold promoted passive session');
      notifyListeners();
      return true;
    }
    if (_voiceStarting || voiceActive) return false;
    if (airMouseActive) await stopAirMouse();

    _voiceStarting = true;
    _holdActive = true;
    const preRollMaxBytes = 24 * 1024;
    final preRoll = <Uint8List>[];
    var preRollBytes = 0;
    var streamingLive = false;

    try {
      if (!await _mic.ensurePermission()) {
        _holdActive = false;
        lastError = 'Microphone permission denied';
        DiagnosticLog.instance.record('voice', 'hold mic permission denied');
        notifyListeners();
        return false;
      }
      if (!_holdActive || _disposed) {
        _holdActive = false;
        return false;
      }

      voiceMode = VoiceMode.activeHold;
      voiceStatusLabel = 'Starting TV voice…';
      dictationPartial = '';
      _heardSpeech = false;
      notifyListeners();

      // Pre-warm audio capture before TV opens voice_begin so early syllables
      // spoken while Google Voice Search appears on screen are preserved.
      var captureRate = 8000;
      await _mic.start(
        (pcm) {
          if (voiceMode != VoiceMode.activeHold) return;
          if (!streamingLive) {
            preRoll.add(pcm);
            preRollBytes += pcm.length;
            while (preRollBytes > preRollMaxBytes && preRoll.isNotEmpty) {
              preRollBytes -= preRoll.removeAt(0).length;
            }
            return;
          }
          _backend?.sendVoiceChunk(pcm);
        },
        sampleRate: captureRate,
        onError: (err) {
          lastError = 'Microphone capture interrupted: $err';
          DiagnosticLog.instance.record('voice', 'hold capture error=$err');
          stopVoice();
        },
      );

      final ok = await _backend!.startVoice();
      if (!ok || !_holdActive || !isConnected || _disposed) {
        await _mic.stop();
        if (ok) _backend?.endVoice();
        voiceMode = VoiceMode.idle;
        voiceStatusLabel = '';
        if (!ok) {
          lastError = 'Native voice search not supported on this TV';
          DiagnosticLog.instance.record('voice', 'hold TV rejected startVoice');
        } else {
          DiagnosticLog.instance.record('voice', 'hold aborted during handshake');
        }
        _holdActive = false;
        _activeVoiceSessionId = null;
        notifyListeners();
        return false;
      }

      final tvRate = _backend is VoiceSessionBackend
          ? (_backend as VoiceSessionBackend).activeVoiceSampleRate
          : 8000;
      if (tvRate != captureRate) {
        DiagnosticLog.instance.record(
          'voice',
          'restarting mic for TV sampleRate=$tvRate',
        );
        preRoll.clear();
        await _mic.start(
          (pcm) {
            if (voiceMode != VoiceMode.activeHold) return;
            _backend?.sendVoiceChunk(pcm);
          },
          sampleRate: tvRate,
          onError: (err) {
            lastError = 'Microphone capture interrupted: $err';
            stopVoice();
          },
        );
      }

      streamingLive = true;
      for (final chunk in preRoll) {
        _backend?.sendVoiceChunk(chunk);
      }
      preRoll.clear();

      _voiceMaxTimer?.cancel();
      _voiceMaxTimer = Timer(const Duration(seconds: 30), () {
        if (voiceMode == VoiceMode.activeHold) stopVoice();
      });

      if (voiceMode == VoiceMode.activeHold) {
        voiceStatusLabel = 'Streaming to TV… Release to send';
        DiagnosticLog.instance.record('voice', 'hold streaming active');
        notifyListeners();
      }
      return true;
    } catch (e) {
      await _cleanupFailedVoiceStart('Voice recording failed: $e');
      return false;
    } finally {
      _voiceStarting = false;
    }
  }

  /// Ends an Active Hold-to-Speak session on button release.
  Future<void> endHoldVoice() async {
    _holdActive = false;
    DiagnosticLog.instance.record(
      'voice',
      'hold end starting=$_voiceStarting mode=${voiceMode.name}',
    );
    if (_voiceStarting) {
      return;
    }
    if (voiceMode == VoiceMode.activeHold) {
      if (_holdReleaseTailDelay > Duration.zero) {
        await Future<void>.delayed(_holdReleaseTailDelay);
      }
      if (voiceMode == VoiceMode.activeHold) {
        await stopVoice();
      }
    }
  }

  /// Cancels an Active Hold-to-Speak session on gesture cancel / interruption.
  Future<void> cancelHoldVoice() => endHoldVoice();

  /// Mode A (Tap): toggles the TV's native Android TV voice assistant using
  /// the phone's microphone streamed over Android TV Remote v2 voice packets.
  Future<bool> toggleNativeVoice() async {
    if (voiceMode == VoiceMode.nativeTv ||
        voiceMode == VoiceMode.passiveTv ||
        voiceMode == VoiceMode.activeHold) {
      await stopVoice();
      return false;
    }
    return startVoice();
  }

  /// Starts tap-triggered native TV voice search.
  Future<bool> startVoice() async {
    if (_backend == null || !isConnected) {
      lastError = 'Connect to your TV first.';
      notifyListeners();
      return false;
    }
    if (_voiceStarting) return false;
    if (voiceMode == VoiceMode.phoneDictation) {
      await cancelPhoneDictation();
    }
    if (voiceActive) return false;
    if (airMouseActive) await stopAirMouse();

    _voiceStarting = true;
    try {
      if (!await _mic.ensurePermission()) {
        lastError = 'Microphone permission denied';
        notifyListeners();
        return false;
      }

      voiceMode = VoiceMode.nativeTv;
      voiceStatusLabel = 'Starting TV voice…';
      dictationPartial = '';
      _heardSpeech = false;
      notifyListeners();

      final ok = await _backend!.startVoice();
      if (!ok || !isConnected || _disposed) {
        if (ok) _backend?.endVoice();
        voiceMode = VoiceMode.idle;
        voiceStatusLabel = '';
        if (!ok) lastError = 'Native voice search not supported on this TV';
        notifyListeners();
        return false;
      }

      voiceStatusLabel = 'Listening on TV…';
      notifyListeners();

      final sr = _backend is VoiceSessionBackend
          ? (_backend as VoiceSessionBackend).activeVoiceSampleRate
          : 8000;
      await _startPcmCapture(
        sampleRate: sr,
        allowSilenceAutoStop: true,
        maxDuration: const Duration(seconds: 15),
      );
      return true;
    } catch (e) {
      await _cleanupFailedVoiceStart('Voice recording failed: $e');
      return false;
    } finally {
      _voiceStarting = false;
    }
  }

  Future<void> _startPcmCapture({
    required int sampleRate,
    required bool allowSilenceAutoStop,
    required Duration maxDuration,
  }) async {
    _voiceMaxTimer?.cancel();
    _voiceMaxTimer = Timer(maxDuration, () {
      if (voiceMode == VoiceMode.nativeTv ||
          voiceMode == VoiceMode.passiveTv ||
          voiceMode == VoiceMode.activeHold) {
        stopVoice();
      }
    });

    await _mic.start(
      (pcm) {
        if (voiceMode != VoiceMode.nativeTv &&
            voiceMode != VoiceMode.passiveTv &&
            voiceMode != VoiceMode.activeHold) {
          return;
        }
        _backend?.sendVoiceChunk(pcm);
        if (!allowSilenceAutoStop) return;
        if (_pcmHasSpeech(pcm)) {
          _heardSpeech = true;
          _voiceSilenceTimer?.cancel();
          _voiceSilenceTimer = Timer(const Duration(milliseconds: 2500), () {
            if (voiceMode == VoiceMode.nativeTv ||
                voiceMode == VoiceMode.passiveTv) {
              stopVoice();
            }
          });
        } else if (_heardSpeech && _voiceSilenceTimer == null) {
          _voiceSilenceTimer = Timer(const Duration(milliseconds: 2500), () {
            if (voiceMode == VoiceMode.nativeTv ||
                voiceMode == VoiceMode.passiveTv) {
              stopVoice();
            }
          });
        }
      },
      sampleRate: sampleRate,
      onError: (err) {
        lastError = 'Microphone capture interrupted: $err';
        stopVoice();
      },
    );
  }

  Future<void> _cleanupFailedVoiceStart(String errorMsg) async {
    _voiceMaxTimer?.cancel();
    _voiceMaxTimer = null;
    _voiceSilenceTimer?.cancel();
    _voiceSilenceTimer = null;
    _holdActive = false;
    _heardSpeech = false;
    _activeVoiceSessionId = null;
    await _mic.stop();
    _backend?.endVoice();
    voiceMode = VoiceMode.idle;
    voiceStatusLabel = '';
    lastError = errorMsg;
    DiagnosticLog.instance.record('voice', 'failed start err=$errorMsg');
    notifyListeners();
  }

  static bool _pcmHasSpeech(Uint8List pcm) {
    for (var i = 0; i + 1 < pcm.length; i += 2) {
      final raw = pcm[i] | (pcm[i + 1] << 8);
      final signed = raw >= 0x8000 ? raw - 0x10000 : raw;
      if (signed.abs() >= 450) return true;
    }
    return false;
  }

  Future<void> stopVoice() async {
    _voiceMaxTimer?.cancel();
    _voiceMaxTimer = null;
    _voiceSilenceTimer?.cancel();
    _voiceSilenceTimer = null;
    _holdActive = false;
    if (voiceMode == VoiceMode.phoneDictation) {
      await cancelPhoneDictation();
      return;
    }
    if (voiceMode != VoiceMode.nativeTv &&
        voiceMode != VoiceMode.passiveTv &&
        voiceMode != VoiceMode.activeHold) {
      return;
    }
    DiagnosticLog.instance.record(
      'voice',
      'stop mode=${voiceMode.name} activeSid=$_activeVoiceSessionId',
    );
    _activeVoiceSessionId = null;
    await _mic.stop();
    _backend?.endVoice();
    voiceMode = VoiceMode.idle;
    voiceStatusLabel = '';
    _heardSpeech = false;
    notifyListeners();
  }

  /// Mode B (Hold): starts strictly on-device Android speech recognition on
  /// the phone, inserting the final transcript once into the focused TV field.
  Future<bool> startPhoneDictation() async {
    if (_backend == null || !isConnected) {
      lastError = 'Connect to your TV first.';
      notifyListeners();
      return false;
    }
    if (voiceMode == VoiceMode.nativeTv) {
      await stopVoice();
    }
    if (voiceMode == VoiceMode.phoneDictation) return false;
    if (airMouseActive) await stopAirMouse();

    if (!await _mic.ensurePermission()) {
      lastError = 'Microphone permission denied';
      notifyListeners();
      return false;
    }
    if (!await _speech.isAvailable()) {
      lastError =
          'On-device speech recognition is unavailable on this phone. Use Text Input instead.';
      notifyListeners();
      return false;
    }

    _dictationStopTimer?.cancel();
    _dictationInserted = false;
    voiceMode = VoiceMode.phoneDictation;
    voiceStatusLabel = 'Dictating (on-device)…';
    dictationPartial = '';
    notifyListeners();

    final started = await _speech.start(
      onReady: () {
        if (voiceMode == VoiceMode.phoneDictation) {
          voiceStatusLabel = 'Speak now…';
          notifyListeners();
        }
      },
      onPartial: (partial) {
        if (voiceMode != VoiceMode.phoneDictation) return;
        dictationPartial = partial;
        notifyListeners();
      },
      onFinal: (finalText) {
        _dictationStopTimer?.cancel();
        if (!_dictationInserted && finalText.trim().isNotEmpty) {
          _dictationInserted = true;
          insertText(finalText);
        }
        voiceMode = VoiceMode.idle;
        voiceStatusLabel = '';
        dictationPartial = '';
        notifyListeners();
      },
      onError: (msg) {
        _dictationStopTimer?.cancel();
        lastError = msg;
        voiceMode = VoiceMode.idle;
        voiceStatusLabel = '';
        dictationPartial = '';
        notifyListeners();
      },
      onEnd: () {
        _dictationStopTimer?.cancel();
        if (voiceMode == VoiceMode.phoneDictation) {
          voiceMode = VoiceMode.idle;
          voiceStatusLabel = '';
          dictationPartial = '';
          notifyListeners();
        }
      },
    );

    if (!started) {
      voiceMode = VoiceMode.idle;
      voiceStatusLabel = '';
      dictationPartial = '';
      notifyListeners();
    }
    return started;
  }

  /// Releases Mode B hold: signals Android's recognizer to finalize and deliver
  /// the transcript once.
  Future<void> finishPhoneDictation() async {
    if (voiceMode != VoiceMode.phoneDictation) return;
    voiceStatusLabel = 'Finishing dictation…';
    notifyListeners();
    await _speech.stop();
    _dictationStopTimer?.cancel();
    _dictationStopTimer = Timer(const Duration(seconds: 2), () {
      if (voiceMode == VoiceMode.phoneDictation) {
        if (!_dictationInserted && dictationPartial.trim().isNotEmpty) {
          _dictationInserted = true;
          insertText(dictationPartial);
        }
        voiceMode = VoiceMode.idle;
        voiceStatusLabel = '';
        dictationPartial = '';
        notifyListeners();
      }
    });
  }

  /// Cancels Mode B without inserting text.
  Future<void> cancelPhoneDictation() async {
    _dictationStopTimer?.cancel();
    await _speech.cancel();
    if (voiceMode == VoiceMode.phoneDictation) {
      voiceMode = VoiceMode.idle;
      voiceStatusLabel = '';
      dictationPartial = '';
      notifyListeners();
    }
  }

  void _setBusy(bool b) {
    busy = b;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _voiceMaxTimer?.cancel();
    _voiceSilenceTimer?.cancel();
    _dictationStopTimer?.cancel();
    _backendSub?.cancel();
    _imeSub?.cancel();
    _voiceEventSub?.cancel();
    _mic.dispose();
    _speech.dispose();
    _airMouse.dispose();
    _pairing?.dispose();
    _backend?.dispose();
    super.dispose();
  }

  static Uint8List _pemBytes(String pem) => Uint8List.fromList(pem.codeUnits);
}

/// Runs on a background isolate — RSA keygen is CPU heavy (~1-3s).
ClientCertificate _generateCert(String? clientId) =>
    ClientCertificate.generate(clientId: clientId);
