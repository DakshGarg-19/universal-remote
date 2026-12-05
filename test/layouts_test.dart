import 'package:atv_remote/appliances/appliance_controller.dart';
import 'package:atv_remote/atv/atv_controller.dart';
import 'package:atv_remote/atv/discovery.dart';
import 'package:atv_remote/atv/key_codes.dart';
import 'package:atv_remote/atv/paired_tv.dart';
import 'package:atv_remote/atv/remote_client.dart';
import 'package:atv_remote/atv/secret_store.dart';
import 'package:atv_remote/i18n/strings.dart';
import 'package:atv_remote/ui/layout_models.dart';
import 'package:atv_remote/ui/remote_screen.dart';
import 'package:atv_remote/ui/settings_screen.dart';
import 'package:atv_remote/ui/theme.dart';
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

  @override
  Future<void> delete(String id) async {}

  @override
  Future<String?> readRaw(String key) async => null;

  @override
  Future<void> writeRaw(String key, String value) async {}
}

class _TestAtvController extends AtvController {
  final PairedTv _tv = const PairedTv(
    host: '192.168.1.42',
    name: 'Acer Android TV',
    lastUsed: 1700000000000,
    protocol: RemoteProtocol.googleTv,
    deviceId: 'mdns:AcerTV',
  );
  final List<int> sentKeys = [];
  final List<String> launchedApps = [];

  _TestAtvController({RemoteLayout initialLayout = RemoteLayout.classic})
      : super(secrets: _MemSecrets(), discoverFn: () async => const <DiscoveredTv>[]) {
    loading = false;
    onboarded = true;
    stage = AppStage.remote;
    connection = RemoteConnectionState.connected;
    layout = initialLayout;
    hapticsEnabled = false;
    Haptics.enabled = false;
    lang = AppLang.en;
    pairedTvs = [_tv];
  }

  @override
  PairedTv? get activeTv => _tv;

  @override
  String get tvName => _tv.name;

  @override
  String? get host => _tv.host;

  @override
  RemoteProtocol get activeProtocol => _tv.protocol;

  @override
  Future<void> connect() async {}

  @override
  void sendKey(int keyCode) => sentKeys.add(keyCode);

  @override
  void launchApp(String uri) => launchedApps.add(uri);
}

Widget _wrapApp(AtvController c, Widget screen) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AtvController>.value(value: c),
      ChangeNotifierProvider<ApplianceController>.value(
        value: ApplianceController(secrets: _MemSecrets()),
      ),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      home: Localized(lang: c.lang, child: screen),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    Haptics.enabled = false;
    const recordChannel = MethodChannel('com.llfbandit.record/messages');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(recordChannel, (call) async => null);
  });

  testWidgets('Settings shows Classic, Custom, Create Your Own in exact order',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final c = _TestAtvController();
    await tester.pumpWidget(_wrapApp(c, const SettingsScreen()));
    await tester.pump(const Duration(milliseconds: 200));

    final classicFinder = find.text('Classic');
    final customFinder = find.text('Custom');
    final createFinder = find.text('Create Your Own');

    expect(classicFinder, findsOneWidget);
    expect(customFinder, findsOneWidget);
    expect(createFinder, findsOneWidget);

    final yClassic = tester.getTopLeft(classicFinder).dy;
    final yCustom = tester.getTopLeft(customFinder).dy;
    final yCreate = tester.getTopLeft(createFinder).dy;
    expect(yClassic, lessThan(yCustom));
    expect(yCustom, lessThan(yCreate));

    // Dead Air Mouse Speed slider removed from Settings.
    expect(find.byIcon(Icons.threed_rotation_rounded), findsNothing);
  });

  testWidgets('Classic layout preserves original controls and removes dead ones',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final c = _TestAtvController(initialLayout: RemoteLayout.classic);
    await tester.pumpWidget(_wrapApp(c, const RemoteScreen()));
    await tester.pump(const Duration(milliseconds: 200));

    // Preserved Classic elements
    expect(find.text('OK'), findsOneWidget);
    expect(find.text('VOL'), findsOneWidget);
    expect(find.text('CH'), findsOneWidget);
    expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_rounded), findsOneWidget);
    expect(find.byIcon(Icons.mic_none_rounded), findsOneWidget);

    // Dead controls removed
    expect(find.byIcon(Icons.threed_rotation_rounded), findsNothing);
    expect(find.byIcon(Icons.tune_rounded), findsNothing);
    expect(find.byIcon(Icons.dialpad_rounded), findsNothing);

    // VOL is on the left, CH is on the right
    expect(
      tester.getCenter(find.text('VOL')).dx,
      lessThan(tester.getCenter(find.text('CH')).dx),
    );
  });

  testWidgets('Custom layout uses right-handed ergonomics and Quick Access',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final c = _TestAtvController(initialLayout: RemoteLayout.custom);
    await tester.pumpWidget(_wrapApp(c, const RemoteScreen()));
    await tester.pump(const Duration(milliseconds: 200));

    // Circular D-pad preserved, dead controls absent
    expect(find.text('OK'), findsOneWidget);
    expect(find.byIcon(Icons.threed_rotation_rounded), findsNothing);
    expect(find.byIcon(Icons.tune_rounded), findsNothing);
    expect(find.byIcon(Icons.dialpad_rounded), findsNothing);

    // Channel rocker removed; VOL moved to right; Home + Quick Access on left
    expect(find.text('CH'), findsNothing);
    expect(find.text('VOL'), findsOneWidget);
    expect(find.byIcon(Icons.home_rounded), findsOneWidget);
    expect(find.byIcon(Icons.apps_rounded), findsOneWidget);

    final homeX = tester.getCenter(find.byIcon(Icons.home_rounded)).dx;
    final appsX = tester.getCenter(find.byIcon(Icons.apps_rounded)).dx;
    final volX = tester.getCenter(find.text('VOL')).dx;
    final muteX = tester.getCenter(find.byIcon(Icons.volume_off_rounded)).dx;
    expect(homeX, lessThan(muteX));
    expect(appsX, lessThan(muteX));
    expect(volX, greaterThan(muteX));

    // Home sends KeyCode.home
    await tester.tap(find.byIcon(Icons.home_rounded));
    await tester.pump();
    expect(c.sentKeys, contains(KeyCode.home));

    // Quick Access opens TV Apps sheet with the 4 required apps
    await tester.tap(find.byIcon(Icons.apps_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('YouTube'), findsOneWidget);
    expect(find.text('JioHotstar'), findsOneWidget);
    expect(find.text('Amazon Prime Video'), findsOneWidget);
    expect(find.text('Netflix'), findsOneWidget);
  });

  test('Layout migration preserves Classic and isolates custom layouts',
      () async {
    SharedPreferences.setMockInitialValues({'atv_layout': 'classic'});
    final c1 = AtvController(secrets: _MemSecrets());
    await c1.load();
    expect(c1.layout, RemoteLayout.classic);
    c1.dispose();

    SharedPreferences.setMockInitialValues({'atv_layout': 'balanced'});
    final c2 = AtvController(secrets: _MemSecrets());
    await c2.load();
    expect(c2.layout, RemoteLayout.classic);
    c2.dispose();

    SharedPreferences.setMockInitialValues({'atv_layout': 'custom'});
    final c3 = AtvController(secrets: _MemSecrets());
    await c3.load();
    expect(c3.layout, RemoteLayout.custom);

    const userDef = CustomLayoutDef(
      id: 'user_1',
      name: 'Living Room',
      items: [
        LayoutGridItem(id: '1', type: GridControlType.ok, col: 0, row: 0),
      ],
      updatedAt: 100,
    );
    await c3.saveCustomLayout(userDef, activate: true);
    expect(c3.layout, RemoteLayout.userCustom);
    expect(c3.activeCustomLayout?.name, 'Living Room');

    final dup = await c3.duplicateCustomLayout('user_1');
    expect(dup?.name, 'Living Room Copy');
    expect(c3.customLayouts, hasLength(2));

    await c3.deleteCustomLayout('user_1');
    await c3.deleteCustomLayout(dup!.id);
    expect(c3.customLayouts, isEmpty);
    expect(c3.layout, RemoteLayout.classic);
    c3.dispose();
  });

  test('CustomLayoutDef overlap and RemoteCommandAction validation work', () {
    const validLayout = CustomLayoutDef(
      id: 'ok',
      name: 'Clean',
      columns: 4,
      rows: 7,
      items: [
        LayoutGridItem(
            id: 'a', type: GridControlType.dpad, col: 0, row: 0, colSpan: 3, rowSpan: 3),
        LayoutGridItem(
            id: 'b', type: GridControlType.volumeRocker, col: 3, row: 0, colSpan: 1, rowSpan: 2),
      ],
      updatedAt: 1,
    );
    expect(validLayout.hasOverlaps(), isFalse);

    const overlapping = CustomLayoutDef(
      id: 'bad',
      name: 'Overlap',
      columns: 4,
      rows: 7,
      items: [
        LayoutGridItem(
            id: 'a', type: GridControlType.dpad, col: 0, row: 0, colSpan: 3, rowSpan: 3),
        LayoutGridItem(id: 'b', type: GridControlType.ok, col: 2, row: 2),
      ],
      updatedAt: 1,
    );
    expect(overlapping.hasOverlaps(), isTrue);

    expect(
      const RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.home,
      ).isValid,
      isTrue,
    );
    expect(
      const RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: 999999,
      ).isValid,
      isFalse,
    );
    expect(
      const RemoteCommandAction(
        kind: RemoteCommandKind.appLink,
        appUri: 'https://www.youtube.com',
      ).isValid,
      isTrue,
    );
    expect(
      const RemoteCommandAction(
        kind: RemoteCommandKind.appLink,
        appUri: 'javascript:alert(1)',
      ).isValid,
      isFalse,
    );
  });
}
