import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'diagnostics.dart';
import 'framing.dart';
import 'key_codes.dart';
import 'messages.dart';
import '../proto/protobuf.dart';

enum RemoteConnectionState { disconnected, connecting, connected }

/// Thrown when the TV accepts the TLS socket and drops it before sending any
/// control handshake message — i.e. it no longer recognises our certificate.
class RemoteNotPairedException implements Exception {
  const RemoteNotPairedException();
  @override
  String toString() => 'TV did not accept the connection (not paired)';
}

/// Thrown when the TV is slow or unreachable during the initial handshake,
/// without dropping the socket (network/TV startup issue, NOT unpairing).
class RemoteConnectionTimeoutException implements Exception {
  const RemoteConnectionTimeoutException();
  @override
  String toString() => 'Timed out waiting for the TV handshake';
}

/// Thrown when the TV replies with a remote_error frame.
class RemoteProtocolErrorException implements Exception {
  final String detail;
  const RemoteProtocolErrorException([this.detail = 'TV protocol error']);
  @override
  String toString() => detail;
}

/// Thrown when the TV doesn't open a voice session (voice not supported / busy).
class RemoteVoiceUnavailable implements Exception {
  const RemoteVoiceUnavailable();
  @override
  String toString() => 'Voice search isn\'t available on this TV';
}

/// Persistent control connection to the Android TV on port 6466.
///
/// After connecting (presenting the same client cert used for pairing) the TV
/// sends a configure request; we reply with our device info and set_active,
/// then keep the socket open, answering pings, and send key/app messages on
/// demand.
class RemoteClient {
  static const int port = 6466;

  final String host;
  final SecurityContext context;

  SecureSocket? _socket;
  final MessageFramer _framer = MessageFramer();
  StreamSubscription? _sub;

  final _stateController =
      StreamController<RemoteConnectionState>.broadcast();
  RemoteConnectionState _state = RemoteConnectionState.disconnected;

  RemoteClient({required this.host, required this.context});

  RemoteConnectionState get state => _state;
  Stream<RemoteConnectionState> get stateStream => _stateController.stream;

  void _setState(RemoteConnectionState s) {
    _state = s;
    if (!_stateController.isClosed) _stateController.add(s);
  }

  // Completes once the TV sends its first handshake message (proof that it
  // recognises our certificate). Used to distinguish a real paired connection
  // from a bare TLS socket the TV will silently drop.
  Completer<void>? _handshake;
  int? tvFeatures;
  int _negotiatedFeatures = RemoteMessages.activeFeatures;
  RemoteTextFieldStatus? imeStatus;
  int _imeCounter = 0;
  final _imeController = StreamController<RemoteTextFieldStatus?>.broadcast();
  final _voiceEventController = StreamController<RemoteVoiceEvent>.broadcast();
  final Map<int, Uint8List> _keyFrameCache = <int, Uint8List>{};
  bool _tcpNoDelay = false;
  int activeVoiceSampleRate = 8000;
  int _voiceFramesSent = 0;
  int _voiceBytesSent = 0;

  bool get tcpNoDelayEnabled => _tcpNoDelay;
  Stream<RemoteTextFieldStatus?> get imeStatusStream => _imeController.stream;
  Stream<RemoteVoiceEvent> get voiceEventStream => _voiceEventController.stream;

  Future<void> connect() async {
    _setState(RemoteConnectionState.connecting);
    try {
      _socket = await SecureSocket.connect(
        host,
        port,
        context: context,
        onBadCertificate: (_) => true,
        timeout: const Duration(seconds: 10),
      );
      try {
        _socket!.setOption(SocketOption.tcpNoDelay, true);
        _tcpNoDelay = true;
      } catch (_) {
        _tcpNoDelay = false;
      }
      DiagnosticLog.instance.record(
        'conn',
        'socket open tcpNoDelay=$_tcpNoDelay',
      );
    } catch (e) {
      _setState(RemoteConnectionState.disconnected);
      rethrow;
    }
    _handshake = Completer<void>();
    _sub = _socket!.listen(
      _onData,
      onError: (_) => _onClose(),
      onDone: _onClose,
    );

    // Wait for the TV to begin the control handshake. An unpaired client gets
    // its socket dropped without any message; a timeout means the TV is slow
    // or busy, not necessarily unpaired.
    try {
      await _handshake!.future.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      _onClose();
      throw const RemoteConnectionTimeoutException();
    } catch (_) {
      _onClose();
      throw const RemoteNotPairedException();
    }
    // The TV can send its first message and close the socket in the same
    // event-loop turn; if _onClose already tore us down, don't announce a
    // "connected" state that immediately reverts to disconnected.
    if (_socket == null) throw const RemoteNotPairedException();
    _setState(RemoteConnectionState.connected);
  }

  void _onData(Uint8List data) {
    for (final payload in _framer.addBytes(data)) {
      final msg = RemoteIncoming.parse(payload);
      // Any valid message from the TV proves the handshake started.
      if (_handshake != null && !_handshake!.isCompleted) {
        _handshake!.complete();
      }
      if (msg.field != 8) {
        CommandLatencyTracker.instance.markTvResponse(msg.field);
      }
      switch (msg.field) {
        case 1: // remote_configure -> record features and reply with ours
          _parseTvConfigure(payload);
          _negotiatedFeatures = ((tvFeatures ?? 0) & RemoteMessages.featureIme) != 0
              ? (RemoteMessages.activeFeatures | RemoteMessages.featureIme)
              : RemoteMessages.activeFeatures;
          DiagnosticLog.instance.record(
            'proto',
            'rx configure tvFeatures=$tvFeatures replyFeatures=$_negotiatedFeatures',
          );
          _raw(RemoteMessages.configure(features: _negotiatedFeatures));
          break;
        case 2: // remote_set_active -> echo active features back
          _raw(RemoteMessages.setActive(_negotiatedFeatures));
          break;
        case 3: // remote_error -> log and ignore safely if already connected
          DiagnosticLog.instance.record('proto', 'rx remote_error bytes=${payload.length}');
          break;
        case 8: // remote_ping_request -> ping_response
          _raw(RemoteMessages.pingResponse(msg.pingVal ?? 1));
          break;
        case 20: // remote_ime_key_inject
        case 22: // remote_ime_show_request
          if (msg.imeHide) {
            imeStatus = null;
            if (!_imeController.isClosed) _imeController.add(null);
            DiagnosticLog.instance.record('ime', 'rx hide (field=${msg.field})');
          } else if (msg.textFieldStatus != null) {
            imeStatus = msg.textFieldStatus;
            if (msg.imeCounter != null) {
              _imeCounter = msg.imeCounter!;
            } else if (imeStatus!.imeCounter > 0) {
              _imeCounter = imeStatus!.imeCounter;
            }
            DiagnosticLog.instance.record(
              'ime',
              'rx field=${msg.field} imeCounter=$_imeCounter fieldCounter=${imeStatus!.counterField} len=${imeStatus!.value.length} pkg=${imeStatus!.appPackage}',
            );
            if (!_imeController.isClosed) _imeController.add(imeStatus);
          }
          break;
        case 23: // remote_ime_hide_request
          imeStatus = null;
          if (!_imeController.isClosed) _imeController.add(null);
          DiagnosticLog.instance.record('ime', 'rx hide (field=23)');
          break;
        case 21: // remote_ime_batch_edit ack/update
          if (msg.imeCounter != null) {
            _imeCounter = msg.imeCounter!;
          }
          DiagnosticLog.instance.record(
            'ime',
            'rx batch_ack imeCounter=$_imeCounter',
          );
          break;
        case 30: // remote_voice_begin -> response to our start OR passive TV-initiated
          final sid = msg.voiceSessionId ?? 0;
          final sr = msg.voiceSampleRate ?? 8000;
          DiagnosticLog.instance.record(
            'proto',
            'rx voice_begin sid=$sid sr=$sr pkg=${msg.voicePackageName ?? ""} awaitingAck=${_voiceBegin != null && !_voiceBegin!.isCompleted}',
          );
          if (_voiceBegin != null && !_voiceBegin!.isCompleted) {
            activeVoiceSampleRate = sr;
            _voiceBegin!.complete(sid);
          } else if (!_voiceEventController.isClosed) {
            _voiceEventController.add(RemoteVoiceBeginEvent(
              sessionId: sid,
              packageName: msg.voicePackageName ?? '',
              sampleRate: sr,
            ));
          }
          break;
        case 32: // remote_voice_end -> TV terminated voice session
          final sid = msg.voiceEndSessionId ?? _voiceSession ?? 0;
          final matchesActive =
              _voiceSession == null || sid == 0 || sid == _voiceSession;
          DiagnosticLog.instance.record(
            'proto',
            'rx voice_end sid=$sid activeSid=$_voiceSession matches=$matchesActive',
          );
          if (matchesActive) {
            _voiceBuf.clear();
            _voiceSession = null;
            if (!_voiceEventController.isClosed) {
              _voiceEventController.add(RemoteVoiceEndEvent(sessionId: sid));
            }
          }
          break;
        default:
          // remote_start, volume updates, ime, etc. — no action.
          break;
      }
    }
  }

  void _parseTvConfigure(Uint8List payload) {
    try {
      final top = ProtoReader(payload).readAll();
      final cfgBytes = top[1]?.bytes;
      if (cfgBytes != null) {
        final cfg = ProtoReader(cfgBytes).readAll();
        tvFeatures = cfg[1]?.varint ?? tvFeatures;
      }
    } catch (_) {}
  }

  void _onClose() {
    if (_handshake != null && !_handshake!.isCompleted) {
      _handshake!.completeError(const RemoteNotPairedException());
    }
    if (_voiceBegin != null && !_voiceBegin!.isCompleted) {
      _voiceBegin!.complete(-1);
    }
    _voiceBuf.clear();
    _voiceSession = null;
    _voiceBegin = null;
    _sub?.cancel();
    _sub = null;
    _socket?.destroy();
    _socket = null;
    _tcpNoDelay = false;
    imeStatus = null;
    _imeCounter = 0;
    if (!_imeController.isClosed) _imeController.add(null);
    _setState(RemoteConnectionState.disconnected);
  }

  void _raw(Uint8List payload) => _rawFramed(frame(payload));

  void _rawFramed(Uint8List wired) {
    final s = _socket;
    if (s == null) return;
    try {
      s.add(wired);
    } catch (e) {
      DiagnosticLog.instance.record('proto', 'socket write error=$e');
      _onClose();
    }
  }

  void _sendKeyInject(int keyCode, int direction, String dirLabel) {
    final token = CommandLatencyTracker.instance.beginDispatch(keyCode, dirLabel);
    final cacheKey = (keyCode << 3) | (direction & 0x7);
    var wired = _keyFrameCache[cacheKey];
    final cached = wired != null;
    if (wired == null) {
      wired = frame(RemoteMessages.keyInject(
        keyCode: keyCode,
        direction: direction,
      ));
      _keyFrameCache[cacheKey] = wired;
    }
    CommandLatencyTracker.instance.markSerialized(token);
    _rawFramed(wired);
    CommandLatencyTracker.instance.finishSocketWrite(
      token,
      cached: cached,
      tcpNoDelay: _tcpNoDelay,
    );
  }

  // --- public control surface ---

  /// Sends a key press (a SHORT down+up). The TV expects START_LONG/END_LONG
  /// pairs or a single SHORT; SHORT works for taps.
  void sendKey(int keyCode) {
    _sendKeyInject(keyCode, KeyDirection.short, 'short');
    if ((keyCode == KeyCode.home || keyCode == KeyCode.back) &&
        imeStatus != null) {
      imeStatus = null;
      if (!_imeController.isClosed) _imeController.add(null);
    }
  }

  /// Press-and-hold start.
  void keyDown(int keyCode) =>
      _sendKeyInject(keyCode, KeyDirection.startLong, 'down');

  /// Press-and-hold release.
  void keyUp(int keyCode) =>
      _sendKeyInject(keyCode, KeyDirection.endLong, 'up');

  /// Launches an app via deep link.
  void launchApp(String uri) {
    if (imeStatus != null) {
      imeStatus = null;
      if (!_imeController.isClosed) _imeController.add(null);
    }
    _raw(RemoteMessages.appLink(uri));
  }

  /// Types text into the focused field on the TV by sending one key event per
  /// character. Characters with no direct keycode are skipped.
  void sendText(String text) {
    for (final ch in text.split('')) {
      final code = keyCodeForChar(ch);
      if (code != null) sendKey(code);
    }
  }

  /// Replaces [replaceStart..replaceEnd] in the active TV input field via
  /// Android TV Remote v2 IME batch edit. Returns false when no active IME
  /// status has been reported by the TV so callers can fall back to key inject.
  bool sendImeReplace({
    required int replaceStart,
    required int replaceEnd,
    required String text,
  }) {
    final status = imeStatus;
    if (_socket == null || status == null) return false;
    final cur = status.value;
    final s = replaceStart.clamp(0, cur.length);
    final e = replaceEnd.clamp(s, cur.length);
    final nextVal = cur.replaceRange(s, e, text);
    final cursor = s + text.length;
    final imeCtr = status.imeCounter > 0 ? status.imeCounter : _imeCounter;
    DiagnosticLog.instance.record(
      'ime',
      'tx batch imeCounter=$imeCtr fieldCounter=${status.counterField} range=$s..$e newLen=${text.length}',
    );
    _raw(RemoteMessages.imeBatchEdit(
      imeCounter: imeCtr,
      fieldCounter: status.counterField,
      start: s,
      end: e,
      text: text,
    ));
    imeStatus = RemoteTextFieldStatus(
      counterField: status.counterField,
      value: nextVal,
      start: cursor,
      end: cursor,
      int5: status.int5,
      label: status.label,
      imeCounter: imeCtr,
      appPackage: status.appPackage,
    );
    return true;
  }

  /// Clears cached IME status so subsequent typing falls back to direct key
  /// events when a TV app ignores IME batch edits.
  void invalidateIme() {
    if (imeStatus != null) {
      DiagnosticLog.instance.record('ime', 'invalidate stale IME session');
      imeStatus = null;
      if (!_imeController.isClosed) _imeController.add(null);
    }
  }

  /// Sends a backspace.
  void backspace() => sendKey(keyCodeDelete);

  /// Sends enter / confirm.
  void enter() => sendKey(keyCodeEnter);

  // --- Voice ---

  Completer<int>? _voiceBegin;
  int? _voiceSession;

  /// Starts a voice session: sends KEYCODE_SEARCH (with KEYCODE_ASSIST fallback),
  /// waits for the TV's remote_voice_begin, echoes it back, and returns the
  /// session id. Throws [RemoteVoiceUnavailable] if the TV doesn't open one.
  Future<int> startVoice() async {
    if (_socket == null) throw const RemoteNotPairedException();
    _voiceBegin = Completer<int>();
    DiagnosticLog.instance.record('proto', 'tx KEYCODE_SEARCH for voice');
    sendKey(KeyCode.search);
    var sid = await _voiceBegin!.future
        .timeout(const Duration(seconds: 3), onTimeout: () => -1);
    if (sid < 0) {
      if (_socket == null) {
        _voiceBegin = null;
        throw const RemoteNotPairedException();
      }
      _voiceBegin = Completer<int>();
      DiagnosticLog.instance.record('proto', 'tx KEYCODE_ASSIST fallback');
      sendKey(KeyCode.assist);
      sid = await _voiceBegin!.future
          .timeout(const Duration(milliseconds: 2500), onTimeout: () => -1);
    }
    _voiceBegin = null;
    if (sid < 0) {
      DiagnosticLog.instance.record('proto', 'voice start timed out (no sid)');
      throw const RemoteVoiceUnavailable();
    }
    _voiceSession = sid;
    _voiceBuf.clear();
    _voiceFramesSent = 0;
    _voiceBytesSent = 0;
    DiagnosticLog.instance.record('proto', 'tx echo voice_begin sid=$sid');
    _raw(RemoteMessages.voiceBegin(sid)); // echo begin -> ready to stream
    return sid;
  }

  // The reference client sends chunks between the TV's 8KB min and 20KB max.
  // Using 8KB frames cuts initial voice buffering latency in half (~0.5s at
  // 8kHz PCM16) without injecting mid-stream silence padding.
  static const int _voiceFrame = 8 * 1024;
  static const int _voiceMax = 20 * 1024;
  final BytesBuilder _voiceBuf = BytesBuilder();

  /// Accepts an unsolicited (passive) TV voice session by echoing
  /// remote_voice_begin back to the TV.
  void acceptVoiceSession(int sessionId, {int sampleRate = 8000}) {
    if (_socket == null) return;
    _voiceSession = sessionId;
    activeVoiceSampleRate = sampleRate;
    _voiceBuf.clear();
    _voiceFramesSent = 0;
    _voiceBytesSent = 0;
    DiagnosticLog.instance.record(
      'proto',
      'tx accept passive voice_begin sid=$sessionId sr=$sampleRate',
    );
    _raw(RemoteMessages.voiceBegin(sessionId));
  }

  /// Rejects/closes an unsolicited TV voice session immediately.
  void rejectVoiceSession(int sessionId) {
    _voiceBuf.clear();
    _voiceSession = null;
    if (_socket != null) {
      DiagnosticLog.instance.record('proto', 'tx reject voice_end sid=$sessionId');
      _raw(RemoteMessages.voiceEnd(sessionId));
    }
  }

  /// Streams live 16-bit PCM (8kHz mono). Accumulates and emits contiguous
  /// 8KB frames as soon as enough audio is available (low latency), splitting
  /// anything over 20KB. No mid-stream zero-padding — frames stay valid,
  /// continuous PCM so the TV's recognizer hears uninterrupted speech.
  void sendVoiceChunk(List<int> pcm) {
    if (_voiceSession == null) return;
    _voiceBuf.add(pcm);
    while (_voiceBuf.length >= _voiceFrame) {
      final all = _voiceBuf.takeBytes();
      final take = all.length > _voiceMax ? _voiceMax : all.length;
      final frameBytes = all.sublist(0, take);
      _voiceFramesSent++;
      _voiceBytesSent += frameBytes.length;
      if (_voiceFramesSent == 1 || _voiceFramesSent % 5 == 0) {
        DiagnosticLog.instance.record(
          'proto',
          'tx voice_payload sid=$_voiceSession frame=$_voiceFramesSent len=${frameBytes.length} totalBytes=$_voiceBytesSent',
        );
      }
      _raw(RemoteMessages.voicePayload(_voiceSession!, frameBytes));
      if (take < all.length) _voiceBuf.add(all.sublist(take));
    }
  }

  /// Ends the active voice session, flushing any buffered tail (zero-padded to
  /// the minimum frame size, as the reference client does).
  void endVoice() {
    final sid = _voiceSession;
    if (sid != null) {
      if (_voiceBuf.length > 0) {
        var tail = _voiceBuf.takeBytes();
        if (tail.length < _voiceFrame) {
          tail = Uint8List(_voiceFrame)..setRange(0, tail.length, tail);
        }
        _voiceFramesSent++;
        _voiceBytesSent += tail.length;
        _raw(RemoteMessages.voicePayload(sid, tail));
      }
      DiagnosticLog.instance.record(
        'proto',
        'tx voice_end sid=$sid totalFrames=$_voiceFramesSent totalBytes=$_voiceBytesSent',
      );
      _raw(RemoteMessages.voiceEnd(sid));
    }
    _voiceBuf.clear();
    _voiceSession = null;
    _voiceBegin = null;
  }

  void disconnect() => _onClose();

  void dispose() {
    _onClose();
    _stateController.close();
    _imeController.close();
    _voiceEventController.close();
  }
}
