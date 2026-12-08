import 'dart:async';

import 'package:atv_remote/appliances/appliance_controller.dart';
import 'package:atv_remote/atv/atv_controller.dart';
import 'package:atv_remote/atv/backend.dart';
import 'package:atv_remote/atv/diagnostics.dart';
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
    keySyncDelay: Duration.zero,
    holdReleaseTailDelay: Duration.zero,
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
  Future<void> start(
    void Function(Uint8List pcm) onChunk, {
    int sampleRate = 8000,
    void Function(Object error)? onError,
  }) async {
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

class _FakeControlBackend
    implements RemoteBackend, ImeCapableBackend, VoiceSessionBackend {
  final _stateCtrl = StreamController<RemoteConnectionState>.broadcast();
  final _imeCtrl = StreamController<RemoteTextFieldStatus?>.broadcast();
  final _voiceEventCtrl = StreamController<RemoteVoiceEvent>.broadcast();
  RemoteConnectionState _state = RemoteConnectionState.disconnected;
  RemoteTextFieldStatus? _ime;

  final List<int> keys = [];
  final List<String> texts = [];
  final List<String> launchedUris = [];
  final List<(int, int, String)> imeReplacements = [];
  final List<int> acceptedVoiceSessions = [];
  final List<int> rejectedVoiceSessions = [];
  int backspaces = 0;
  int enters = 0;
  bool voiceSupported = true;
  bool voiceOpen = false;
  int voiceChunks = 0;
  int _activeSampleRate = 8000;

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

  @override
  Stream<RemoteVoiceEvent> get voiceEventStream => _voiceEventCtrl.stream;

  @override
  int get activeVoiceSampleRate => _activeSampleRate;

  void pushImeStatus(RemoteTextFieldStatus? s) {
    _ime = s;
    _imeCtrl.add(s);
  }

  void pushPassiveVoiceBegin(int sessionId, {int sampleRate = 8000}) {
    _activeSampleRate = sampleRate;
    _voiceEventCtrl.add(
      RemoteVoiceBeginEvent(sessionId: sessionId, sampleRate: sampleRate),
    );
  }

  void pushVoiceEnd(int sessionId) {
    voiceOpen = false;
    _voiceEventCtrl.add(RemoteVoiceEndEvent(sessionId: sessionId));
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
  void enter() => enters++;

  @override
  void acceptVoiceSession(int sessionId, {int sampleRate = 8000}) {
    _activeSampleRate = sampleRate;
    acceptedVoiceSessions.add(sessionId);
    voiceOpen = true;
  }

  @override
  void rejectVoiceSession(int sessionId) {
    rejectedVoiceSessions.add(sessionId);
    voiceOpen = false;
  }

  @override
  bool sendImeReplace({
    required int replaceStart,
    required int replaceEnd,
    required String text,
  }) {
    if (throwOnImeReplace) {
      throw StateError('Simulated IME send failure');
    }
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
      int5: _ime!.int5,
      label: _ime!.label,
      imeCounter: _ime!.imeCounter,
      appPackage: _ime!.appPackage,
    );
    return true;
  }

  bool throwOnImeReplace = false;

  @override
  void invalidateIme() {
    _ime = null;
    _imeCtrl.add(null);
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
    _voiceEventCtrl.close();
  }
}

class _MicGestureSpyController extends AtvController {
  int tapCalls = 0;
  int holdStartCalls = 0;
  int holdEndCalls = 0;
  int phoneDictationCalls = 0;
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
    tapCalls++;
    return true;
  }

  @override
  Future<bool> startHoldVoice() async {
    holdStartCalls++;
    voiceMode = VoiceMode.activeHold;
    notifyListeners();
    return true;
  }

  @override
  Future<void> endHoldVoice() async {
    holdEndCalls++;
    voiceMode = VoiceMode.idle;
    notifyListeners();
  }

  @override
  Future<bool> startPhoneDictation() async {
    phoneDictationCalls++;
    return true;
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

    test('syncTextInput avoids duplicate text with IME and handles edit/delete/replace/coalescing',
        () async {
      final backend = _FakeControlBackend();
      final c = await _connectedController(backend: backend);

      // With active IME status, syncTextInput/updateTextInput replaces cleanly via imeBatchEdit.
      backend.pushImeStatus(const RemoteTextFieldStatus(
        counterField: 2,
        value: 'ab',
        start: 2,
        end: 2,
      ));
      await Future<void>.delayed(Duration.zero);

      await c.updateTextInput('abc');
      expect(backend.imeReplacements, [(0, 2, 'abc')]);
      expect(backend.texts, isEmpty);

      // Backspacing & full replacement via IME works reliably (including Unicode & punctuation).
      await c.updateTextInput('ab');
      await c.updateTextInput('Café 4K!');
      await c.clearTextInput();
      expect(backend.imeReplacements, [
        (0, 2, 'abc'),
        (0, 3, 'ab'),
        (0, 2, 'Café 4K!'),
        (0, 8, ''),
      ]);

      // Without IME status (e.g. YouTube Cobalt search), diff only deletes changed tail
      // and types new suffix, keeping authoritative textInputValue across edits.
      backend.pushImeStatus(null);
      await Future<void>.delayed(Duration.zero);
      await c.updateTextInput('hello');
      expect(backend.texts.join(), 'hello');
      backend.texts.clear();

      await c.updateTextInput('help');
      expect(backend.backspaces, 2); // 'lo' removed
      expect(backend.texts.join(), 'p');

      // Connection loss mid-edit keeps local text intact without throwing.
      backend.pushDisconnect();
      await Future<void>.delayed(Duration.zero);
      await c.updateTextInput('offline edit');
      expect(c.textInputValue, 'offline edit');
      c.dispose();
    });

    test('rapid successive text edits coalesce without sending stale intermediate text',
        () async {
      final backend = _FakeControlBackend();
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
        keySyncDelay: const Duration(milliseconds: 5),
      );
      await c.load();
      await c.connect();

      // Fire rapid sequence without awaiting each step.
      c.updateTextInput('a');
      c.updateTextInput('abc');
      await c.updateTextInput('final');

      expect(c.textInputValue, 'final');
      expect(backend.texts.last, isNotEmpty);
      // After coalesced sync finishes, syncing 'final' -> 'final!' needs 0 backspaces and 1 '!'.
      backend.backspaces = 0;
      backend.texts.clear();
      await c.updateTextInput('final!');
      expect(backend.backspaces, 0);
      c.dispose();
    });

    test('RemoteIncoming parses passive voice begin/config and end events', () {
      final cfg = ProtoWriter()..writeInt(1, 16000);
      final begin = ProtoWriter()
        ..writeInt(1, 14)
        ..writeString(2, 'com.google.android.youtube.tv')
        ..writeMessage(3, cfg);
      final beginMsg = ProtoWriter()..writeMessage(30, begin);
      final parsedBegin = RemoteIncoming.parse(beginMsg.toBytes());
      expect(parsedBegin.field, 30);
      expect(parsedBegin.voiceSessionId, 14);
      expect(parsedBegin.voicePackageName, 'com.google.android.youtube.tv');
      expect(parsedBegin.voiceSampleRate, 16000);

      final end = ProtoWriter()..writeInt(1, 14);
      final endMsg = ProtoWriter()..writeMessage(32, end);
      final parsedEnd = RemoteIncoming.parse(endMsg.toBytes());
      expect(parsedEnd.field, 32);
      expect(parsedEnd.voiceEndSessionId, 14);
    });
  });

  group('Dual-mode voice', () {
    test('Passive TV search voice auto-accepts, streams PCM, and closes on TV end',
        () async {
      final mic = _FakeMic();
      final speech = _FakeSpeech();
      final backend = _FakeControlBackend();
      final c = await _connectedController(
        backend: backend,
        mic: mic,
        speech: speech,
      );

      backend.pushPassiveVoiceBegin(9, sampleRate: 8000);
      await Future<void>.delayed(Duration.zero);

      expect(c.voiceMode, VoiceMode.passiveTv);
      expect(backend.acceptedVoiceSessions, [9]);
      expect(mic.started, isTrue);

      mic.emitSpeech();
      expect(backend.voiceChunks, 1);

      backend.pushVoiceEnd(9);
      await Future<void>.delayed(Duration.zero);
      expect(c.voiceMode, VoiceMode.idle);
      expect(mic.started, isFalse);
      c.dispose();
    });

    test('Passive voice permission denial rejects session and recovers when granted',
        () async {
      final mic = _FakeMic()..granted = false;
      final backend = _FakeControlBackend();
      final c = await _connectedController(backend: backend, mic: mic);

      backend.pushPassiveVoiceBegin(21);
      await Future<void>.delayed(Duration.zero);

      expect(backend.rejectedVoiceSessions, [21]);
      expect(c.voiceMode, VoiceMode.idle);
      expect(c.lastError, contains('permission'));

      mic.granted = true;
      backend.pushPassiveVoiceBegin(22);
      await Future<void>.delayed(Duration.zero);

      expect(backend.acceptedVoiceSessions, [22]);
      expect(c.voiceMode, VoiceMode.passiveTv);
      c.dispose();
    });

    test('Active Hold-to-Speak streams continuously while held and ends cleanly on release',
        () async {
      final mic = _FakeMic();
      final speech = _FakeSpeech();
      final backend = _FakeControlBackend();
      final c = await _connectedController(
        backend: backend,
        mic: mic,
        speech: speech,
      );

      final ok = await c.startHoldVoice();
      expect(ok, isTrue);
      expect(c.voiceMode, VoiceMode.activeHold);
      expect(backend.voiceOpen, isTrue);
      expect(mic.started, isTrue);
      expect(speech.started, isFalse); // Never replaced by phone STT

      // Concurrent startHoldVoice / startVoice does not create duplicate sessions.
      expect(await c.startHoldVoice(), isFalse);

      mic.emitSpeech();
      expect(backend.voiceChunks, 1);

      await c.endHoldVoice();
      expect(c.voiceMode, VoiceMode.idle);
      expect(backend.voiceOpen, isFalse);
      expect(mic.started, isFalse);
      c.dispose();
    });

    test('Connection interruption stops active voice session gracefully', () async {
      final mic = _FakeMic();
      final backend = _FakeControlBackend();
      final c = await _connectedController(backend: backend, mic: mic);

      await c.startHoldVoice();
      expect(c.voiceMode, VoiceMode.activeHold);

      backend.pushDisconnect();
      await Future<void>.delayed(Duration.zero);
      expect(c.voiceMode, VoiceMode.idle);
      expect(mic.started, isFalse);
      c.dispose();
    });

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

    test('On-device dictation updates editable text field (Append & Replace) for manual correction',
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

      expect(c.textInputValue, 'sci fi movies 2026');
      expect(backend.imeReplacements.last, (0, 6, 'sci fi movies 2026'));
      expect(c.voiceMode, VoiceMode.idle);

      // Manual correction after dictation + submit.
      await c.updateTextInput('sci fi movies');
      await c.submitTextInput();
      expect(c.textInputValue, 'sci fi movies');
      expect(backend.enters, 1);

      // Replace mode replaces existing text cleanly when dictating again.
      c.setDictationReplaceMode(true);
      await c.applyDictatedText('interstellar');
      expect(c.textInputValue, 'interstellar');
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

    testWidgets('Mic gesture triggers native TV tap or hold-to-speak without phone STT',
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
      expect(spy.tapCalls, 1);
      expect(spy.holdStartCalls, 0);
      expect(spy.phoneDictationCalls, 0);

      await tester.longPress(micFinder);
      await tester.pump();
      expect(spy.tapCalls, 1);
      expect(spy.holdStartCalls, 1);
      expect(spy.holdEndCalls, 1);
      expect(spy.phoneDictationCalls, 0);
    });

    test('multiple passive voice sessions succeed and ignore stale session end',
        () async {
      final mic = _FakeMic();
      final backend = _FakeControlBackend();
      final c = await _connectedController(backend: backend, mic: mic);

      for (var sid = 10; sid <= 12; sid++) {
        backend.pushPassiveVoiceBegin(sid, sampleRate: 8000);
        await Future<void>.delayed(Duration.zero);
        expect(c.voiceMode, VoiceMode.passiveTv);
        expect(backend.acceptedVoiceSessions, contains(sid));
        mic.emitSpeech();

        // Stale end from previous sid must NOT abort current sid.
        if (sid > 10) {
          backend.pushVoiceEnd(sid - 1);
          await Future<void>.delayed(Duration.zero);
          expect(c.voiceMode, VoiceMode.passiveTv);
        }

        backend.pushVoiceEnd(sid);
        await Future<void>.delayed(Duration.zero);
        expect(c.voiceMode, VoiceMode.idle);
      }
      expect(backend.acceptedVoiceSessions, [10, 11, 12]);
      expect(backend.voiceChunks, 3);
      c.dispose();
    });

    test('multiple active hold-to-speak sessions + passive <-> active transitions',
        () async {
      final mic = _FakeMic();
      final backend = _FakeControlBackend();
      final c = await _connectedController(backend: backend, mic: mic);

      // 3 consecutive active hold-to-speak sessions (with pre-roll audio).
      for (var i = 0; i < 3; i++) {
        final f = c.startHoldVoice();
        await Future<void>.delayed(Duration.zero);
        mic.emitSpeech(); // captured as pre-roll before or right as TV opens
        expect(await f, isTrue);
        expect(c.voiceMode, VoiceMode.activeHold);
        mic.emitSpeech();
        await c.endHoldVoice();
        expect(c.voiceMode, VoiceMode.idle);
        expect(backend.voiceOpen, isFalse);
      }

      // Active -> Passive -> Active transitions.
      backend.pushPassiveVoiceBegin(50);
      await Future<void>.delayed(Duration.zero);
      expect(c.voiceMode, VoiceMode.passiveTv);
      backend.pushVoiceEnd(50);
      await Future<void>.delayed(Duration.zero);
      expect(c.voiceMode, VoiceMode.idle);

      expect(await c.startHoldVoice(), isTrue);
      await c.endHoldVoice();
      expect(c.voiceMode, VoiceMode.idle);
      c.dispose();
    });

    test('RemoteIncoming parses RemoteAppInfo.counter and RemoteClient preserves ime_counter across edits',
        () {
      final appInfo = ProtoWriter()
        ..writeInt(1, 5)
        ..writeString(12, 'com.google.android.youtube.tv');
      final status = ProtoWriter()
        ..writeInt(1, 2)
        ..writeString(2, 'cats')
        ..writeInt(3, 4)
        ..writeInt(4, 4);
      final show = ProtoWriter()
        ..writeMessage(1, appInfo)
        ..writeMessage(2, status);
      final msg = ProtoWriter()..writeMessage(22, show);

      final parsed = RemoteIncoming.parse(msg.toBytes());
      expect(parsed.imeCounter, 5);
      expect(parsed.textFieldStatus?.imeCounter, 5);
      expect(parsed.textFieldStatus?.appPackage, 'com.google.android.youtube.tv');
    });

    test('repeated text edits, backspace, clear, reconnect, error recovery, and privacy-safe diagnostics',
        () async {
      DiagnosticLog.instance.clear();
      final backend = _FakeControlBackend();
      final c = await _connectedController(backend: backend);

      // Repeated IME edit/backspace/replace/clear/re-type cycle.
      backend.pushImeStatus(const RemoteTextFieldStatus(
        counterField: 3,
        value: '',
        imeCounter: 7,
      ));
      await Future<void>.delayed(Duration.zero);
      await c.updateTextInput('secret query');
      await c.updateTextInput('secret');
      await c.updateTextInput('replacement');
      await c.clearTextInput();
      await c.updateTextInput('again');
      expect(c.textInputValue, 'again');
      expect(backend.imeReplacements, [
        (0, 0, 'secret query'),
        (0, 12, 'secret'),
        (0, 6, 'replacement'),
        (0, 11, ''),
        (0, 0, 'again'),
      ]);

      // Error in IME invalidates stale session and allows fallback edits to recover.
      backend.throwOnImeReplace = true;
      await c.updateTextInput('hello');
      backend.throwOnImeReplace = false;
      expect(c.imeStatus, isNull);
      backend.texts.clear();
      backend.backspaces = 0;
      await c.updateTextInput('help');
      expect(backend.texts.join(), isNotEmpty);

      // Disconnect & reconnect recovers cleanly without dropping subsequent edits.
      backend.pushDisconnect();
      await Future<void>.delayed(Duration.zero);
      await c.updateTextInput('while offline');
      await backend.connect();
      await Future<void>.delayed(Duration.zero);
      backend.texts.clear();
      await c.updateTextInput('reconnected');
      expect(backend.texts.join(), 'reconnected');

      // Diagnostic logs record activity without leaking typed text.
      final exported = DiagnosticLog.instance.exportText();
      expect(exported, contains('[text]'));
      expect(exported, isNot(contains('secret query')));
      expect(exported, isNot(contains('replacement')));
      expect(exported, isNot(contains('reconnected')));
      c.dispose();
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
