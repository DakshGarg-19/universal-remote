import 'package:atv_remote/appliances/appliance_controller.dart';
import 'package:atv_remote/atv/atv_controller.dart';
import 'package:atv_remote/atv/diagnostics.dart';
import 'package:atv_remote/atv/key_codes.dart';
import 'package:atv_remote/atv/paired_tv.dart';
import 'package:atv_remote/atv/remote_client.dart';
import 'package:atv_remote/atv/secret_store.dart';
import 'package:atv_remote/i18n/strings.dart';
import 'package:atv_remote/ui/remote_screen.dart';
import 'package:atv_remote/ui/theme.dart';
import 'package:atv_remote/ui/widgets/glass.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecrets extends SecretStore {
  @override
  Future<TvSecrets> read(String id) async => const TvSecrets();

  @override
  Future<void> write(String id, TvSecrets secrets) async {}
}

class _TestController extends AtvController {
  final PairedTv _tv = const PairedTv(
    host: '192.168.1.42',
    name: 'Acer TV',
    lastUsed: 1700000000000,
    protocol: RemoteProtocol.googleTv,
    deviceId: 'mdns:AcerTV',
  );

  _TestController()
      : super(secrets: _MemSecrets(), discoverFn: () async => const []) {
    loading = false;
    onboarded = true;
    stage = AppStage.remote;
    connection = RemoteConnectionState.connected;
    layout = RemoteLayout.custom;
    hapticsEnabled = true;
    Haptics.enabled = true;
    lang = AppLang.en;
    pairedTvs = [_tv];
  }

  final List<int> sentKeys = [];

  @override
  PairedTv? get activeTv => _tv;

  @override
  String get tvName => _tv.name;

  @override
  Future<void> connect() async {}

  @override
  void sendKey(int keyCode) {
    sentKeys.add(keyCode);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<(String, dynamic)> platformCalls = [];

  setUp(() {
    platformCalls.clear();
    DiagnosticLog.instance.clear();
    Haptics.resetForTest();
    Haptics.enabled = true;
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.molood.atv_remote/haptics'),
      (call) async {
        platformCalls.add((call.method, call.arguments));
        return true;
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.llfbandit.record/messages'),
      (call) async => null,
    );
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    Haptics.resetForTest();
  });

  test('Haptics enforces 85ms cooldown, passes kind/usage telemetry, and respects enablement',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final observed = <HapticKind>[];
    Haptics.testObserver = observed.add;
    var clockMs = 0;
    Haptics.clockMsOverride = () => clockMs;

    Haptics.tap();
    expect(observed, [HapticKind.tap]);
    expect(platformCalls.single.$1, 'perform');
    expect(platformCalls.single.$2, {'kind': 'tap'});

    // Duplicate within 85ms cooldown is suppressed.
    clockMs = 60;
    Haptics.confirm();
    expect(observed, [HapticKind.tap]);

    // At >= 85ms elapsed, haptic fires again.
    clockMs = 85;
    Haptics.confirm();
    expect(observed, [HapticKind.tap, HapticKind.confirm]);
    expect(platformCalls.last.$1, 'perform');
    expect(platformCalls.last.$2, {'kind': 'confirm'});

    clockMs = 200;
    Haptics.enabled = false;
    Haptics.power();
    expect(observed, hasLength(2));
  });

  testWidgets('HoldRepeat fires haptic once on press, stops cleanly on release, and ignores secondary pointer',
      (tester) async {
    var clockMs = 0;
    Haptics.clockMsOverride = () => clockMs;
    final observed = <HapticKind>[];
    Haptics.testObserver = observed.add;
    var triggers = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: HoldRepeat(
              onTrigger: () => triggers++,
              initialDelay: const Duration(milliseconds: 200),
              interval: const Duration(milliseconds: 100),
              child: const SizedBox(width: 80, height: 80, child: Text('Vol+')),
            ),
          ),
        ),
      ),
    );

    final g1 = await tester.startGesture(
      tester.getCenter(find.text('Vol+')),
      pointer: 1,
    );
    // Secondary simultaneous finger must not duplicate initial trigger or leak timers.
    final g2 = await tester.startGesture(
      tester.getCenter(find.text('Vol+')),
      pointer: 2,
    );
    await tester.pump(const Duration(milliseconds: 520));
    final countBeforeRelease = triggers;
    await g2.up();
    await g1.up();
    await tester.pump(const Duration(milliseconds: 400));

    expect(countBeforeRelease, greaterThanOrEqualTo(4));
    expect(triggers, countBeforeRelease);
    expect(observed, [HapticKind.nav]);
  });

  testWidgets('OK, Home, Back emit confirm; D-pad emits nav; Mute emits tap; rapid taps never drop TV keys',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    var clockMs = 1000;
    Haptics.clockMsOverride = () => clockMs;
    final observed = <HapticKind>[];
    Haptics.testObserver = observed.add;
    final c = _TestController();
    addTearDown(c.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AtvController>.value(value: c),
          ChangeNotifierProvider<ApplianceController>.value(
            value: ApplianceController(secrets: _MemSecrets()),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Localized(lang: c.lang, child: const RemoteScreen()),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('OK'));
    await tester.pump();
    clockMs += 100;
    await tester.tap(find.byIcon(Icons.home_rounded));
    await tester.pump();
    clockMs += 100;
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pump();
    clockMs += 100;
    await tester.tap(find.byIcon(Icons.keyboard_arrow_up_rounded));
    await tester.pump();
    clockMs += 100;
    await tester.tap(find.byIcon(Icons.volume_off_rounded));
    await tester.pump();

    expect(observed, [
      HapticKind.confirm,
      HapticKind.confirm,
      HapticKind.confirm,
      HapticKind.nav,
      HapticKind.tap,
    ]);
    expect(c.sentKeys, [
      KeyCode.dpadCenter,
      KeyCode.home,
      KeyCode.back,
      KeyCode.dpadUp,
      KeyCode.volumeMute,
    ]);

    // Rapid D-pad taps (< 85ms cooldown): haptic throttles, NEVER drops a key.
    observed.clear();
    c.sentKeys.clear();
    for (var i = 0; i < 5; i++) {
      clockMs += 20;
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
      await tester.pump();
    }
    expect(c.sentKeys, List.filled(5, KeyCode.dpadDown));
    expect(observed.length, lessThan(5));
  });

  test('diagnostic test forwards usage and mode and returns full telemetry',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.molood.atv_remote/haptics'),
      (call) async {
        platformCalls.add((call.method, call.arguments));
        if (call.method == 'testVibrate') {
          return {
            'executed': true,
            'method': 'diagnostic_oneshot_50ms',
            'usage': 'USAGE_PHYSICAL_EMULATION',
            'hasVibrator': true,
            'hasAmplitudeControl': false,
            'systemTouchHaptics': false,
            'masterVibrateOn': true,
            'powerSaveMode': false,
            'primitiveClickSupported': false,
          };
        }
        return {'executed': false, 'method': 'none'};
      },
    );

    final diag = await Haptics.runDiagnosticTest(
      usage: 'physical_emulation',
      mode: 'auto',
    );
    expect(platformCalls.last.$1, 'testVibrate');
    expect(platformCalls.last.$2, {'usage': 'physical_emulation', 'mode': 'auto'});
    expect(diag['executed'], isTrue);
    expect(diag['usage'], 'USAGE_PHYSICAL_EMULATION');
    expect(diag['method'], 'diagnostic_oneshot_50ms');
  });

  testWidgets('normal remote buttons use Media native path, respect Settings toggle, and never suppress TV keys',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.molood.atv_remote/haptics'),
      (call) async {
        platformCalls.add((call.method, call.arguments));
        final kind = (call.arguments as Map?)?['kind'];
        final isConfirm = kind == 'confirm';
        return {
          'executed': true,
          'method': isConfirm ? 'oneshot_erm_60ms' : 'oneshot_erm_50ms',
          'usage': 'USAGE_MEDIA',
          'durationMs': isConfirm ? 60 : 50,
          'amplitude': -1,
          'hasVibrator': true,
          'hasAmplitudeControl': false,
          'systemTouchHaptics': false,
          'masterVibrateOn': true,
          'powerSaveMode': false,
          'primitiveClickSupported': false,
          'effectSupported': 'UNKNOWN',
          'sdkInt': 34,
          'error': null,
        };
      },
    );

    var clockMs = 1000;
    Haptics.clockMsOverride = () => clockMs;
    final c = _TestController();
    addTearDown(c.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AtvController>.value(value: c),
          ChangeNotifierProvider<ApplianceController>.value(
            value: ApplianceController(secrets: _MemSecrets()),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Localized(lang: c.lang, child: const RemoteScreen()),
        ),
      ),
    );
    await tester.pump();

    // Tap D-pad, OK, Home, Back, Volume Up, Mute spaced outside the 85ms cooldown.
    await tester.tap(find.byIcon(Icons.keyboard_arrow_up_rounded));
    await tester.pump();
    clockMs += 100;
    await tester.tap(find.text('OK'));
    await tester.pump();
    clockMs += 100;
    await tester.tap(find.byIcon(Icons.home_rounded));
    await tester.pump();
    clockMs += 100;
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pump();
    clockMs += 100;
    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pump();
    clockMs += 100;
    await tester.tap(find.byIcon(Icons.volume_off_rounded));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));

    final performKinds = platformCalls
        .where((e) => e.$1 == 'perform')
        .map((e) => (e.$2 as Map)['kind'])
        .toList();
    expect(performKinds, ['nav', 'confirm', 'confirm', 'confirm', 'nav', 'tap']);
    expect(c.sentKeys, [
      KeyCode.dpadUp,
      KeyCode.dpadCenter,
      KeyCode.home,
      KeyCode.back,
      KeyCode.volumeUp,
      KeyCode.volumeMute,
    ]);
    expect(
      DiagnosticLog.instance.entries.any(
        (l) => l.contains('[haptics]') && l.contains('usage=USAGE_MEDIA') && l.contains('ms=50'),
      ),
      isTrue,
    );

    // Disable Settings -> Haptic feedback toggle: zero native perform calls, TV keys still sent.
    platformCalls.clear();
    c.sentKeys.clear();
    await c.setHaptics(false);
    clockMs += 200;
    await tester.tap(find.text('OK'));
    await tester.pump();
    clockMs += 200;
    await tester.tap(find.byIcon(Icons.volume_off_rounded));
    await tester.pump();

    expect(platformCalls, isEmpty);
    expect(c.sentKeys, [KeyCode.dpadCenter, KeyCode.volumeMute]);
  });
}
