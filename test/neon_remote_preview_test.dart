import 'package:atv_remote/appliances/appliance_controller.dart';
import 'package:atv_remote/atv/atv_controller.dart';
import 'package:atv_remote/atv/discovery.dart';
import 'package:atv_remote/atv/key_codes.dart';
import 'package:atv_remote/atv/paired_tv.dart';
import 'package:atv_remote/atv/remote_client.dart';
import 'package:atv_remote/i18n/strings.dart';
import 'package:atv_remote/ui/onboarding_screen.dart';
import 'package:atv_remote/ui/remote_screen.dart';
import 'package:atv_remote/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// In-memory mock [AtvController] that keeps real UI state and logs commands
/// without touching sockets, mDNS/SSDP discovery, pairing, mic, or sensors.
class _MockAtvController extends AtvController {
  final PairedTv _mockTv;
  final List<int> sentKeys = <int>[];
  final List<String> launchedApps = <String>[];
  final List<String> sentTexts = <String>[];

  _MockAtvController({
    AppStage initialStage = AppStage.remote,
    bool initialOnboarded = true,
  }) : _mockTv = const PairedTv(
          host: '192.168.1.42',
          name: 'Acer Android TV',
          lastUsed: 1700000000000,
          protocol: RemoteProtocol.googleTv,
          deviceId: 'mock-acer-tv',
        ) {
    loading = false;
    onboarded = initialOnboarded;
    stage = initialStage;
    connection = RemoteConnectionState.connected;
    layout = RemoteLayout.classic;
    hapticsEnabled = false;
    Haptics.enabled = false;
    lang = AppLang.en;
    pairedTvs = [_mockTv];
    discovered = [
      DiscoveredTv(
        name: 'Acer Android TV',
        host: '192.168.1.42',
        port: 6466,
        protocol: RemoteProtocol.googleTv,
        deviceId: 'mock-acer-tv',
      ),
    ];
  }

  @override
  PairedTv? get activeTv => _mockTv;

  @override
  String get tvName => _mockTv.name;

  @override
  String? get host => _mockTv.host;

  @override
  RemoteProtocol get activeProtocol => _mockTv.protocol;

  @override
  Future<void> load() async {}

  @override
  Future<void> scan() async {}

  @override
  Future<void> connect() async {}

  @override
  Future<void> connectOrPair(
    String host, {
    String? name,
    RemoteProtocol protocol = RemoteProtocol.googleTv,
    int port = 6466,
    String deviceId = '',
  }) async {}

  @override
  Future<void> submitCode(String code) async {}

  @override
  Future<void> connectCvtePin(String pin) async {}

  @override
  Future<void> openSaved(PairedTv tv) async {}

  @override
  void sendKey(int keyCode) => sentKeys.add(keyCode);

  @override
  void launchApp(String uri) => launchedApps.add(uri);

  @override
  void sendText(String text) => sentTexts.add(text);

  @override
  void backspace() {}

  @override
  void enter() {}

  @override
  void moveCursor(double dx, double dy) {}

  @override
  void click() => sentKeys.add(KeyCode.dpadCenter);

  @override
  Future<bool> startVoice() async => false;

  @override
  Future<void> stopVoice() async {}

  @override
  Future<void> startAirMouse() async {}

  @override
  Future<void> stopAirMouse() async {}

  @override
  Future<void> setLayout(RemoteLayout l) async {
    layout = l;
    notifyListeners();
  }

  @override
  Future<void> setHaptics(bool on) async {
    hapticsEnabled = on;
    Haptics.enabled = on;
    notifyListeners();
  }

  @override
  Future<void> setLang(AppLang l) async {
    lang = l;
    notifyListeners();
  }

  @override
  Future<void> completeOnboarding() async {
    onboarded = true;
    notifyListeners();
  }

  @override
  Future<void> rename(String newName, [PairedTv? tv]) async {}

  @override
  Future<void> forget([PairedTv? tv]) async {}

  @override
  Future<void> setMouseSensitivity(double value) async {
    mouseSensitivity = value;
    notifyListeners();
  }

  @override
  void backToDiscovery() {
    stage = AppStage.discovery;
    notifyListeners();
  }
}

/// Builds the real application shell (MultiProvider + MaterialApp + AppTheme +
/// Localized) around [screen] without invoking real platform/network loads.
Widget _buildPreviewShell({
  required AtvController atvController,
  required ApplianceController applianceController,
  required Widget screen,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AtvController>.value(value: atvController),
      ChangeNotifierProvider<ApplianceController>.value(
        value: applianceController,
      ),
    ],
    child: MaterialApp(
      title: 'TV Remote',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      home: Localized(
        lang: atvController.lang,
        child: screen,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    Haptics.enabled = false;
    const channel = MethodChannel('com.molood.atv_remote/ir');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'hasIrEmitter') return false;
      return null;
    });
  });

  testWidgets('renders actual RemoteScreen with mocked connected Android TV',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final atvController = _MockAtvController();
    final applianceController = ApplianceController();

    await tester.pumpWidget(
      _buildPreviewShell(
        atvController: atvController,
        applianceController: applianceController,
        screen: const RemoteScreen(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(RemoteScreen), findsOneWidget);
    expect(find.text('Acer Android TV'), findsOneWidget);
    expect(find.text('OK'), findsOneWidget);
    expect(find.text('VOL'), findsOneWidget);
    expect(find.text('CH'), findsOneWidget);

    await tester.tap(find.text('OK'));
    await tester.pump();

    expect(atvController.sentKeys, contains(KeyCode.dpadCenter));
  });

  testWidgets('renders actual OnboardingScreen with existing providers',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final atvController = _MockAtvController(
      initialStage: AppStage.discovery,
      initialOnboarded: false,
    );
    final applianceController = ApplianceController();

    await tester.pumpWidget(
      _buildPreviewShell(
        atvController: atvController,
        applianceController: applianceController,
        screen: const OnboardingScreen(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(OnboardingScreen), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);
  });
}
