import 'package:flutter/services.dart';

/// Client for Android's strictly on-device speech recognizer (`SpeechRecognizer`
/// on Android 12+). Never falls back to cloud transcription and never records
/// or saves audio files.
class OnDeviceSpeech {
  static const String channelName = 'com.molood.atv_remote/speech';

  final MethodChannel _channel;
  void Function(String text)? _onPartial;
  void Function(String text)? _onFinal;
  void Function(String message)? _onError;
  VoidCallback? _onReady;
  VoidCallback? _onEnd;
  bool _handlerInstalled = false;

  OnDeviceSpeech({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  void _ensureHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onReady':
          _onReady?.call();
          break;
        case 'onPartialResult':
          final text = (call.arguments as String?) ?? '';
          _onPartial?.call(text);
          break;
        case 'onFinalResult':
          final text = (call.arguments as String?) ?? '';
          _onFinal?.call(text);
          break;
        case 'onError':
          final msg = (call.arguments as String?) ?? 'Recognition failed';
          _onError?.call(msg);
          break;
        case 'onEnd':
          _onEnd?.call();
          break;
      }
    });
  }

  Future<bool> isAvailable() async {
    try {
      final ok = await _channel.invokeMethod<bool>('isOnDeviceAvailable');
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> start({
    required void Function(String text) onPartial,
    required void Function(String text) onFinal,
    required void Function(String message) onError,
    VoidCallback? onReady,
    VoidCallback? onEnd,
  }) async {
    _ensureHandler();
    _onPartial = onPartial;
    _onFinal = onFinal;
    _onError = onError;
    _onReady = onReady;
    _onEnd = onEnd;
    try {
      final started = await _channel.invokeMethod<bool>('startDictation');
      return started == true;
    } on PlatformException catch (e) {
      onError(e.message ?? 'On-device speech recognition unavailable.');
      return false;
    } catch (_) {
      onError('On-device speech recognition unavailable.');
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stopDictation');
    } catch (_) {}
  }

  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancelDictation');
    } catch (_) {}
  }

  void dispose() {
    if (_handlerInstalled) {
      _channel.setMethodCallHandler(null);
      _handlerInstalled = false;
    }
    cancel();
  }
}
