import 'dart:async';

import 'package:atv_remote/appliances/appliance_controller.dart';
import 'package:atv_remote/atv/atv_controller.dart';
import 'package:atv_remote/atv/backend.dart';
import 'package:atv_remote/atv/messages.dart';
import 'package:atv_remote/atv/on_device_speech.dart';
import 'package:atv_remote/atv/paired_tv.dart';
import 'package:atv_remote/atv/secret_store.dart';
import 'package:atv_remote/atv/voice_mic.dart';
import 'package:atv_remote/i18n/strings.dart';
import 'package:atv_remote/proto/protobuf.dart';
import 'package:atv_remote/ui/layout_models.dart';
import 'package:atv_remote/ui/remote_screen.dart';
import 'package:atv_remote/ui/theme.dart';
import 'package:atv_remote/ui/widgets/tv_apps_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecrets extends SecretStore {
  final Map<String, TvSecrets> _tvs = {};

  @override
  Future<TvSecrets> read(String id) async => _tvs[id] ?? const TvSecrets();

  @override
  Future<void> write(String id, TvSecrets secrets) async {
    _tvs[id] = secrets;
  }

  @override
  Future<void> delete(String id) async {
    _tvs.remove(id);
  }
}

Future<AtvController> _connectedController({
  required _FakeControlBackend backend,
  VoiceMic? mic,
  OnDeviceSpeech? speech,
}) async {
  final secrets = _MemSecrets();
  const tv = PairedTv(
    host: '192.168.1.42',
    name: 'Acer TV',
    lastUsed: 1000,
    protocol: RemoteProtocol.googleTv,
    deviceId: 'mdns:AcerTV',
    certPem: 'CERT',
    keyPem: 'KEY',
  );
  SharedPreferences.setMockInitialValues({
    'atv_paired_tvs': PairedTv.encodeList([tv]),
  });
  await secrets.write(tv.id, tv.secrets);
  final c = AtvController(
    secrets: secrets,
    backendFactory: (_) => backend,
    mic: mic,
    speech: speech,
  );
  await c.load();
  await c.connect();
  return c;
}

class _FakeMic extends VoiceMic {
  bool granted = true;
  bool started = false;
  void Function(Uint8List pcm)? _onChunk;

  @override
  Future<bool> ensurePermission() async => granted;

  @override
  Future<void> start(void Function(Uint8List pcm) onChunk) async {
    started = true;
    _onChunk = onChunk;
  }

  void emitSpeech() {
    _onChunk?.call(Uint8List.fromList([0x00, 0x08, 0x00, 0x08]));
  }

  @override
  Future<void> stop() async {
    started = false;
    _onChunk = null;
  }

  @override
  Future<void> dispose() async {}
}

class _FakeSpeech extends OnDeviceSpeech {
  bool available;
  bool started = false;
  bool stopped = false;
  bool cancelled = false;
  void Function(String text)? _onPartial;
  void Function(String text)? _onFinal;
  void Function(String msg)? _onError;
  VoidCallback? _onEnd;

  _FakeSpeech({this.available = true})
      : super(channel: const MethodChannel('test/speech'));

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> start({
    required void Function(String text) onPartial,
    required void Function(String text) onFinal,
    required void Function(String message) onError,
    VoidCallback? onReady,
    VoidCallback? onEnd,
  }) async {
    if (!available) return false;
    started = true;
    stopped = false;
    cancelled = false;
    _onPartial = onPartial;
    _onFinal = onFinal;
    _onError = onError;
    _onEnd = onEnd;
    onReady?.call();
    return true;
  }

  void emitPartial(String t) => _onPartial?.call(t);

  void emitFinal(String t) {
    _onFinal?.call(t);
    _onEnd?.call();
  }

  void emitError(String msg) {
    _onError?.call(msg);
    _onEnd?.call();
  }

  @override
  Future<void> stop() async {
    stopped = true;
  }

  @override
  Future<void> cancel() async {
    cancelled = true;
    started = false;
  }

  @override
  void dispose() {}
}

class _FakeControlBackend implements RemoteBackend, ImeCapableBackend {
  final _stateCtrl = StreamController<RemoteConnectionState>.broadcast();
  final _imeCtrl = StreamController<RemoteTextFieldStatus?>.broadcast();
  RemoteConnectionState _state = RemoteConnectionState.disconnected;
  RemoteTextFieldStatus? _ime;

  final List<int> keys = [];
  final List<String> texts = [];
  final List<String> launchedUris = [];
  final List<(int, int, String)> imeReplacements = [];
  int backspaces = 0;
  bool voiceSupported = true;
  bool voiceOpen = false;
  int voiceChunks = 0;

  @override
  RemoteProtocol get protocol => RemoteProtocol.googleTv;

  @override
  Stream<RemoteConnectionState> get stateStream => _stateCtrl.stream;

  @override
  RemoteConnectionState get state => _state;

  @override
  bool get isConnected => _state == RemoteConnectionState.connected;

  @override
  RemoteTextFieldStatus? get imeStatus => _ime;

  @override
  Stream<RemoteTextFieldStatus?> get imeStatusStream => _imeCtrl.stream;

  void pushImeStatus(RemoteTextFieldStatus? s) {
    _ime = s;
    _imeCtrl.add(s);
  }

  void pushDisconnect() {
    _state = RemoteConnectionState.disconnected;
    _ime = null;
    _imeCtrl.add(null);
    _stateCtrl.add(_state);
  }

  @override
  Future<void> connect() async {
    _state = RemoteConnectionState.connected;
    _stateCtrl.add(_state);
  }

  @override
  void sendKey(int keyCode) => keys.add(keyCode);

  @override
  void launchApp(String uri) => launchedUris.add(uri);

  @override
  void sendText(String text) => texts.add(text);

  @override
  void backspace() => backspaces++;

  @override
  void enter() {}

  @override
  bool sendImeReplace({
    required int replaceStart,
    required int replaceEnd,
    required String text,
  }) {
    if (_ime == null) return false;
    imeReplacements.add((replaceStart, replaceEnd, text));
    final cur = _ime!.value;
    final s = replaceStart.clamp(0, cur.length);
    final e = replaceEnd.clamp(s, cur.length);
    final next = cur.replaceRange(s, e, text);
    _ime = RemoteTextFieldStatus(
      counterField: _ime!.counterField,
      value: next,
      start: s + text.length,
      end: s + text.length,
      label: _ime!.label,
    );
    return true;
  }

  @override
  Future<bool> startVoice() async {
    if (!voiceSupported) return false;
    voiceOpen = true;
    return true;
  }

  @override
  void sendVoiceChunk(List<int> pcm) => voiceChunks++;

  @override
  void endVoice() => voiceOpen = false;

  @override
  void moveCursor(double dx, double dy) {}

  @override
  void click() {}

  @override
  void disconnect() => pushDisconnect();

  @override
  void dispose() {
    _stateCtrl.close();
    _imeCtrl.close();
  }
}

class _MicGestureSpyController extends AtvController {
  int modeACalls = 0;
  int modeBCalls = 0;
  final PairedTv _tv = const PairedTv(
    host: '192.168.1.42',
    name: 'Acer TV',
    lastUsed: 1700000000000,
    protocol: RemoteProtocol.googleTv,
    deviceId: 'mdns:AcerTV',
  );

  _MicGestureSpyController() : super(secrets: _MemSecrets()) {
    loading = false;
    onboarded = true;
    stage = AppStage.remote;
    connection = RemoteConnectionState.connected;
    layout = RemoteLayout.custom;
    hapticsEnabled = false;
    pairedTvs = [_tv];
  }

  @override
  PairedTv? get activeTv => _tv;

  @override
  String get tvName => _tv.name;

  @override
  Future<void> connect() async {}

  @override
  Future<bool> toggleNativeVoice() async {
    modeACalls++;
    return true;
  }

  @override
  Future<bool> startPhoneDictation() async {
    modeBCalls++;
    voiceMode = VoiceMode.phoneDictation;
    notifyListeners();
    return true;
  }

  @override
  Future<void> finishPhoneDictation() async {
    voiceMode = VoiceMode.idle;
    notifyListeners();
  }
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

  group('Android TV IME protobuf & sync', () {
    test('RemoteIncoming parses field 22 RemoteImeShowRequest', () {
      final status = ProtoWriter()
        ..writeInt(1, 7)
        ..writeString(2, 'cats')
        ..writeInt(3, 4)
        ..writeInt(4, 4)
        ..writeString(6, 'Search');
      final showReq = ProtoWriter()..writeMessage(2, status);
      final msg = ProtoWriter()..writeMessage(22, showReq);

      final parsed = RemoteIncoming.parse(msg.toBytes());
      expect(parsed.field, 22);
      expect(parsed.textFieldStatus, isNotNull);
      expect(parsed.textFieldStatus!.counterField, 7);
      expect(parsed.textFieldStatus!.value, 'cats');
      expect(parsed.textFieldStatus!.start, 4);
      expect(parsed.textFieldStatus!.label, 'Search');
    });

    test('RemoteMessages.imeBatchEdit encodes field 21 cleanly', () {
      final bytes = RemoteMessages.imeBatchEdit(
        imeCounter: 3,
        fieldCounter: 7,
        start: 0,
        end: 4,
        text: 'dogs',
      );
      final top = ProtoReader(bytes).readAll();
      expect(top[21]?.bytes, isNotNull);
      final batch = ProtoReader(top[21]!.bytes!).readAll();
      expect(batch[1]?.varint, 3);
      expect(batch[2]?.varint, 7);
      final edit = ProtoReader(batch[3]!.bytes!).readAll();
      expect(edit[1]?.varint, 1);
      final obj = ProtoReader(edit[2]!.bytes!).readAll();
      expect(obj[1]?.varint, 0);
      expect(obj[2]?.varint, 4);
      expect(decodeUtf8(obj[3]!.bytes!), 'dogs');
    });

    test('syncTextInput avoids duplicate text with IME and falls back cleanly',
        () async {
      final backend = _FakeControlBackend();
      final c = await _connectedController(backend: backend);

      // With active IME status, syncTextInput uses imeBatchEdit
      backend.pushImeStatus(const RemoteTextFieldStatus(
        counterField: 2,
        value: 'ab',
        start: 2,
        end: 2,
      ));
      await Future<void>.delayed(Duration.zero);

      c.syncTextInput(previous: 'ab', current: 'abc');
      expect(backend.imeReplacements, [(0, 2, 'abc')]);
      expect(backend.texts, isEmpty);

      // Without IME status, minimal diff only sends newly added/deleted suffix
      backend.pushImeStatus(null);
      await Future<void>.delayed(Duration.zero);
      c.syncTextInput(previous: 'hello', current: 'help');
      expect(backend.backspaces, 2);
      expect(backend.texts, ['p']);
      c.dispose();
    });
  });

  group('Dual-mode voice', () {
    test('Mode A tap starts native TV voice, streams PCM, and toggles off',
        () async {
      final mic = _FakeMic();
      final speech = _FakeSpeech();
      final backend = _FakeControlBackend();
      final c = await _connectedController(
        backend: backend,
        mic: mic,
        speech: speech,
      );

      final started = await c.toggleNativeVoice();
      expect(started, isTrue);
      expect(c.voiceMode, VoiceMode.nativeTv);
      expect(backend.voiceOpen, isTrue);
      expect(mic.started, isTrue);
      expect(speech.started, isFalse);

      mic.emitSpeech();
      expect(backend.voiceChunks, 1);

      final stillOn = await c.toggleNativeVoice();
      expect(stillOn, isFalse);
      expect(c.voiceMode, VoiceMode.idle);
      expect(backend.voiceOpen, isFalse);
      expect(mic.started, isFalse);
      c.dispose();
    });

    test('Mode B hold dictates locally and inserts final transcript once',
        () async {
      final mic = _FakeMic();
      final speech = _FakeSpeech(available: true);
      final backend = _FakeControlBackend();
      final c = await _connectedController(
        backend: backend,
        mic: mic,
        speech: speech,
      );
      backend.pushImeStatus(const RemoteTextFieldStatus(
        counterField: 5,
        value: 'sci fi',
        start: 6,
        end: 6,
      ));
      await Future<void>.delayed(Duration.zero);

      final ok = await c.startPhoneDictation();
      expect(ok, isTrue);
      expect(c.voiceMode, VoiceMode.phoneDictation);
      expect(backend.voiceOpen, isFalse);

      // Partial speech stays local and must never be inserted into TV
      speech.emitPartial('movies');
      expect(c.dictationPartial, 'movies');
      expect(backend.imeReplacements, isEmpty);
      expect(backend.texts, isEmpty);

      await c.finishPhoneDictation();
      expect(speech.stopped, isTrue);
      speech.emitFinal('movies 2026');

      expect(backend.imeReplacements, [(6, 6, ' movies 2026')]);
      expect(c.voiceMode, VoiceMode.idle);
      c.dispose();
    });

    test('Mode B fails honestly without cloud fallback when unavailable',
        () async {
      final mic = _FakeMic();
      final speech = _FakeSpeech(available: false);
      final backend = _FakeControlBackend();
      final c = await _connectedController(
        backend: backend,
        mic: mic,
        speech: speech,
      );

      final ok = await c.startPhoneDictation();
      expect(ok, isFalse);
      expect(c.voiceMode, VoiceMode.idle);
      expect(c.lastError, contains('unavailable'));
      c.dispose();
    });

    testWidgets('Mic gesture cleanly separates Tap (Mode A) from Hold (Mode B)',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      final spy = _MicGestureSpyController();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AtvController>.value(value: spy),
            ChangeNotifierProvider<ApplianceController>.value(
              value: ApplianceController(secrets: _MemSecrets()),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Localized(lang: spy.lang, child: const RemoteScreen()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      final micFinder = find.byIcon(Icons.mic_none_rounded);
      await tester.tap(micFinder);
      await tester.pump();
      expect(spy.modeACalls, 1);
      expect(spy.modeBCalls, 0);

      await tester.longPress(micFinder);
      await tester.pump();
      expect(spy.modeACalls, 1); // Tap did NOT fire on hold release
      expect(spy.modeBCalls, 1);
    });
  });

  group('TV Apps Quick Access', () {
    test('launchTvApp launches all 4 TV apps and rejects unsafe links',
        () async {
      final backend = _FakeControlBackend();
      final c = await _connectedController(backend: backend);

      for (final app in TvAppShortcut.defaults) {
        final ok = await c.launchTvApp(app);
        expect(ok, isTrue);
      }
      expect(backend.launchedUris, [
        'https://www.youtube.com',
        'https://www.hotstar.com',
        'https://app.primevideo.com',
        'https://www.netflix.com/title',
      ]);

      final bad = await c.launchTvApp(const TvAppShortcut(
        id: 'bad',
        name: 'Bad',
        uri: 'javascript:alert(1)',
        accentColorValue: 0xFFFFFFFF,
        iconKey: 'tv',
      ));
      expect(bad, isFalse);
      c.dispose();
    });

    testWidgets('TvAppsQuickAccessSheet displays 4 apps and launches on tap',
        (tester) async {
      final backend = _FakeControlBackend();
      final c = await tester.runAsync(
        () => _connectedController(backend: backend),
      );
      expect(c, isNotNull);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AtvController>.value(value: c!),
          ],
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    onPressed: () => showModalBottomSheet(
                      context: ctx,
                      builder: (_) => TvAppsQuickAccessSheet(c: c),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('YouTube'), findsOneWidget);
      expect(find.text('JioHotstar'), findsOneWidget);
      expect(find.text('Amazon Prime Video'), findsOneWidget);
      expect(find.text('Netflix'), findsOneWidget);

      await tester.tap(find.text('JioHotstar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(backend.launchedUris, ['https://www.hotstar.com']);
      c.dispose();
    });
  });
}
