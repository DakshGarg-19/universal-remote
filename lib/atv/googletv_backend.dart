import 'dart:io';

import 'backend.dart';
import 'key_codes.dart';
import 'remote_client.dart';

/// Adapts the existing Google/Android TV [RemoteClient] to [RemoteBackend].
class GoogleTvBackend
    implements RemoteBackend, ImeCapableBackend, VoiceSessionBackend {
  final RemoteClient _client;

  GoogleTvBackend({required String host, required SecurityContext context})
      : _client = RemoteClient(host: host, context: context);

  @override
  RemoteProtocol get protocol => RemoteProtocol.googleTv;

  @override
  Stream<RemoteConnectionState> get stateStream => _client.stateStream;

  @override
  RemoteConnectionState get state => _client.state;

  @override
  bool get isConnected => _client.state == RemoteConnectionState.connected;

  @override
  Future<void> connect() => _client.connect();

  @override
  void sendKey(int keyCode) => _client.sendKey(keyCode);

  @override
  void launchApp(String uri) => _client.launchApp(uri);

  @override
  void sendText(String text) => _client.sendText(text);

  @override
  void backspace() => _client.backspace();

  @override
  void enter() => _client.enter();

  @override
  RemoteTextFieldStatus? get imeStatus => _client.imeStatus;

  @override
  Stream<RemoteTextFieldStatus?> get imeStatusStream => _client.imeStatusStream;

  @override
  bool sendImeReplace({
    required int replaceStart,
    required int replaceEnd,
    required String text,
  }) =>
      _client.sendImeReplace(
        replaceStart: replaceStart,
        replaceEnd: replaceEnd,
        text: text,
      );

  @override
  void invalidateIme() => _client.invalidateIme();

  // Google TV has no mouse channel; map a click to DPAD_CENTER.
  @override
  void moveCursor(double dx, double dy) {}

  @override
  void click() => _client.sendKey(KeyCode.dpadCenter);

  @override
  Future<bool> startVoice() async {
    try {
      await _client.startVoice();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void sendVoiceChunk(List<int> pcm) => _client.sendVoiceChunk(pcm);

  @override
  void endVoice() => _client.endVoice();

  @override
  Stream<RemoteVoiceEvent> get voiceEventStream => _client.voiceEventStream;

  @override
  int get activeVoiceSampleRate => _client.activeVoiceSampleRate;

  @override
  void acceptVoiceSession(int sessionId, {int sampleRate = 8000}) =>
      _client.acceptVoiceSession(sessionId, sampleRate: sampleRate);

  @override
  void rejectVoiceSession(int sessionId) =>
      _client.rejectVoiceSession(sessionId);

  @override
  void disconnect() => _client.disconnect();

  @override
  void dispose() => _client.dispose();
}
