import 'package:atv_remote/appliances/appliance_controller.dart';
import 'package:atv_remote/atv/atv_controller.dart';
import 'package:atv_remote/atv/discovery.dart';
import 'package:atv_remote/atv/key_codes.dart';
import 'package:atv_remote/atv/paired_tv.dart';
import 'package:atv_remote/atv/remote_client.dart';
import 'package:atv_remote/atv/secret_store.dart';
import 'package:atv_remote/i18n/strings.dart';
import 'package:atv_remote/ui/command_registry.dart';
import 'package:atv_remote/ui/layout_editor_screen.dart';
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
  int nativeVoiceToggles = 0;

  _TestAtvController({RemoteLayout initialLayout = RemoteLayout.classic})
      : super(
          secrets: _MemSecrets(),
          discoverFn: () async => const <DiscoveredTv>[],
        ) {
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

  @override
  Future<bool> toggleNativeVoice() async {
    nativeVoiceToggles++;
    return true;
  }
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
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.llfbandit.record/messages'),
      (call) async => null,
    );
  });

  group('CommandRegistry validation and execution', () {
    test('validates safe actions and rejects unsafe actions', () {
      const okBtn = CustomButtonConfig(
        name: 'Home',
        label: 'Home',
        commands: [
          RemoteCommandAction(
            kind: RemoteCommandKind.key,
            keyCode: KeyCode.home,
            label: 'Home',
          ),
        ],
      );
      expect(CommandRegistry.validateButton(okBtn), isNull);

      const appBtn = CustomButtonConfig(
        name: 'YouTube',
        label: 'YT',
        commands: [
          RemoteCommandAction(
            kind: RemoteCommandKind.appLink,
            appUri: 'https://www.youtube.com',
            label: 'YouTube',
          ),
        ],
      );
      expect(CommandRegistry.validateButton(appBtn), isNull);

      const unsafeUri = CustomButtonConfig(
        name: 'Bad',
        label: 'Bad',
        commands: [
          RemoteCommandAction(
            kind: RemoteCommandKind.appLink,
            appUri: 'adb://shell/rm',
            label: 'Bad',
          ),
        ],
      );
      expect(CommandRegistry.validateButton(unsafeUri), isNotNull);

      const badKey = CustomButtonConfig(
        name: 'UnknownKey',
        label: 'Key',
        commands: [
          RemoteCommandAction(kind: RemoteCommandKind.key, keyCode: 999999),
        ],
      );
      expect(CommandRegistry.validateButton(badKey), isNotNull);

      const emptyLabel = CustomButtonConfig(
        name: 'Empty',
        label: '   ',
        commands: [
          RemoteCommandAction(
            kind: RemoteCommandKind.key,
            keyCode: KeyCode.home,
          ),
        ],
      );
      expect(CommandRegistry.validateButton(emptyLabel), isNotNull);

      const badDelay = CustomButtonConfig(
        name: 'Delay',
        label: 'Delay',
        commands: [
          RemoteCommandAction(
            kind: RemoteCommandKind.key,
            keyCode: KeyCode.home,
            delayMs: 5000,
          ),
        ],
      );
      expect(CommandRegistry.validateButton(badDelay), isNotNull);

      final tooMany = CustomButtonConfig(
        name: 'TooMany',
        label: 'Many',
        commands: List.generate(
          CustomButtonConfig.maxCommands + 1,
          (_) => const RemoteCommandAction(
            kind: RemoteCommandKind.key,
            keyCode: KeyCode.home,
          ),
        ),
      );
      expect(CommandRegistry.validateButton(tooMany), isNotNull);
    });

    test('executes single and macro commands safely', () async {
      final c = _TestAtvController();
      addTearDown(c.dispose);
      var textOpened = 0;
      var quickOpened = 0;

      const macro = CustomButtonConfig(
        name: 'Evening',
        label: 'Night',
        commands: [
          RemoteCommandAction(
            kind: RemoteCommandKind.key,
            keyCode: KeyCode.home,
            label: 'Home',
          ),
          RemoteCommandAction(
            kind: RemoteCommandKind.appLink,
            appUri: 'https://www.netflix.com/title',
            label: 'Netflix',
          ),
          RemoteCommandAction(kind: RemoteCommandKind.textInput),
          RemoteCommandAction(kind: RemoteCommandKind.quickAccess),
          RemoteCommandAction(kind: RemoteCommandKind.voiceNative),
        ],
      );

      final ok = await CommandRegistry.executeButton(
        macro,
        controller: c,
        onTextInput: () => textOpened++,
        onQuickAccess: () => quickOpened++,
      );
      expect(ok, isTrue);
      expect(c.sentKeys, [KeyCode.home]);
      expect(c.launchedApps, ['https://www.netflix.com/title']);
      expect(textOpened, 1);
      expect(quickOpened, 1);
      expect(c.nativeVoiceToggles, 1);

      const invalid = CustomButtonConfig(
        name: 'Bad',
        label: 'Bad',
        commands: [
          RemoteCommandAction(
            kind: RemoteCommandKind.appLink,
            appUri: 'javascript:alert(1)',
          ),
        ],
      );
      final failed = await CommandRegistry.executeButton(
        invalid,
        controller: c,
        onTextInput: () => textOpened++,
        onQuickAccess: () => quickOpened++,
      );
      expect(failed, isFalse);
      expect(c.launchedApps, hasLength(1));
    });
  });

  group('LayoutEditorScreen and UserCustomLayoutView', () {
    testWidgets(
      'adds, resizes, prevents overlaps, undo/redos, sends zero TV commands in edit/preview',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2340);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        final c = _TestAtvController();
        addTearDown(c.dispose);

        await tester.pumpWidget(
          _wrapApp(c, const LayoutEditorScreen()),
        );
        await tester.pump();

        // Palette tap adds D-Pad (3x3 at col 0, row 0).
        await tester.tap(find.text('D-Pad'));
        await tester.pump();
        expect(find.text('D-Pad'), findsWidgets);

        // Select placed D-Pad item on canvas and resize wider (3->4).
        await tester.tap(find.byKey(const ValueKey('edit-item-item_1')));
        await tester.pump();
        expect(find.text('D-Pad (3×3)'), findsOneWidget);

        await tester.tap(find.text('W+'));
        await tester.pump();
        expect(find.text('D-Pad (4×3)'), findsOneWidget);

        // Add Home (snaps below D-Pad at col 0, row 3 since row 0..2 cols 0..3 full).
        await tester.tap(find.text('Home'));
        await tester.pump();
        expect(find.byKey(const ValueKey('edit-item-item_2')), findsOneWidget);

        // Select Home and move it Up into D-Pad -> overlap blocked!
        await tester.tap(find.byKey(const ValueKey('edit-item-item_2')));
        await tester.pump();
        await tester.tap(find.byTooltip('Move Up'));
        await tester.pump();
        expect(find.text('Target cells overlap another control.'), findsOneWidget);

        // Undo removes Home, then Redo restores Home.
        await tester.tap(find.byTooltip('Undo'));
        await tester.pump();
        expect(find.byKey(const ValueKey('edit-item-item_2')), findsNothing);

        await tester.tap(find.byTooltip('Redo'));
        await tester.pump();
        expect(find.byKey(const ValueKey('edit-item-item_2')), findsOneWidget);

        // Switch to Preview mode and tap Home -> shows preview banner/snackbar, sends 0 commands.
        await tester.tap(find.byTooltip('Preview'));
        await tester.pump();
        expect(find.textContaining('Preview Mode'), findsOneWidget);

        await tester.tap(find.text('Home'));
        await tester.pump();
        expect(c.sentKeys, isEmpty);
        expect(c.launchedApps, isEmpty);

        // Switch back to Edit and Save.
        await tester.tap(find.byTooltip('Edit'));
        await tester.pump();
        await tester.tap(find.text('Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(c.customLayouts, hasLength(1));
        expect(c.customLayouts.first.hasOverlaps(), isFalse);
        expect(c.layout, RemoteLayout.userCustom);
        expect(c.sentKeys, isEmpty);
      },
    );

    testWidgets(
      'creates a custom button, saves layout, and executes action from RemoteScreen',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2340);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        final c = _TestAtvController();
        addTearDown(c.dispose);

        await tester.pumpWidget(
          _wrapApp(c, const LayoutEditorScreen()),
        );
        await tester.pump();

        // Tap Custom palette item -> opens Custom Button Builder sheet.
        await tester.tap(find.text('Custom'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Custom Button'), findsOneWidget);

        // Set Label to "MyMute" and clear/add Mute step via custom URI or registry default.
        // Change button label field (second TextField in sheet).
        final labelField = find.widgetWithText(TextField, 'Action');
        await tester.enterText(labelField, 'MyNav');
        await tester.pump();

        await tester.tap(find.text('Save Button'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // Verify custom button is on the editor canvas and save layout.
        expect(find.text('MyNav'), findsWidgets);
        await tester.tap(find.text('Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(c.layout, RemoteLayout.userCustom);
        expect(c.activeCustomLayout?.items.first.type,
            GridControlType.customButton);

        // Render live RemoteScreen with saved userCustom layout & verify no permanent editor button.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pumpWidget(_wrapApp(c, const RemoteScreen()));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('MyNav'), findsOneWidget);
        expect(find.text('Create Your Own'), findsNothing);

        // Tapping custom button triggers its assigned command (default first entry = Up).
        await tester.tap(find.text('MyNav'));
        await tester.pump();
        expect(c.sentKeys, contains(KeyCode.dpadUp));
      },
    );

    testWidgets('SettingsScreen opens Create Your Own editor and manages saved layouts',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      final c = _TestAtvController();
      addTearDown(c.dispose);
      await c.saveCustomLayout(
        const CustomLayoutDef(
          id: 'saved_1',
          name: 'Bedroom',
          items: [
            LayoutGridItem(id: 'o1', type: GridControlType.ok, col: 0, row: 0),
          ],
          updatedAt: 100,
        ),
        activate: false,
      );

      await tester.pumpWidget(_wrapApp(c, const SettingsScreen()));
      await tester.pump();

      expect(find.text('Bedroom'), findsOneWidget);
      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);

      await tester.tap(find.text('Create Your Own'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(LayoutEditorScreen), findsOneWidget);
    });

    testWidgets(
      'Control Palette scrolls horizontally and supports tap/vertical-drag placement after scrolling',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2340);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        final c = _TestAtvController();
        addTearDown(c.dispose);

        await tester.pumpWidget(_wrapApp(c, const LayoutEditorScreen()));
        await tester.pump();

        // Controls far to the right (Netflix) are initially outside viewport.
        expect(find.text('Netflix'), findsNothing);

        // Horizontal swipe/drag on the palette ListView scrolls cleanly.
        final paletteScroll = find.byType(ListView);
        await tester.drag(paletteScroll, const Offset(-450, 0));
        await tester.pump();
        await tester.drag(paletteScroll, const Offset(-450, 0));
        await tester.pump();

        // Scroll until Netflix chip is visible in the palette.
        await tester.scrollUntilVisible(
          find.text('Netflix'),
          120,
          scrollable: find.descendant(
            of: paletteScroll,
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pump();
        expect(find.text('Netflix'), findsOneWidget);

        // Vertical drag from the scrolled palette item places it onto the grid canvas
        // without fighting horizontal scroll!
        final netflixPos = tester.getCenter(find.text('Netflix'));
        final gridCenter = tester.getCenter(find.byType(LayoutBuilder).first);
        final drag = await tester.startGesture(netflixPos);
        await tester.pump(const Duration(milliseconds: 40));
        // Move vertically upward onto the canvas first, then to target cell.
        await drag.moveBy(const Offset(0, -140));
        await tester.pump(const Duration(milliseconds: 40));
        await drag.moveTo(gridCenter);
        await tester.pump(const Duration(milliseconds: 40));
        await drag.up();
        await tester.pump();

        // Also verify tap-to-add after horizontal scroll places Power reliably.
        await tester.scrollUntilVisible(
          find.text('Power'),
          120,
          scrollable: find.descendant(
            of: paletteScroll,
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pump();
        await tester.tap(find.text('Power'));
        await tester.pump();

        // At least Netflix or Power is now placed on the edit canvas.
        expect(find.byKey(const ValueKey('edit-item-item_1')), findsOneWidget);
      },
    );
  });
}
