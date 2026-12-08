import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import 'diagnostics.dart';

/// Captures microphone audio as raw 16-bit PCM, 8kHz, mono — exactly the
/// format the Android TV voice protocol expects — and pushes chunks to a sink.
///
/// On Android, drives a dedicated native `AudioRecord` (`VOICE_RECOGNITION`
/// source with automatic `MIC` & 16kHz->8kHz fallback) via platform channel so
/// capture initialization, non-zero amplitude, and thread teardown are
/// deterministic across repeated voice sessions.
class VoiceMic {
  static const MethodChannel _nativeMethod =
      MethodChannel('com.molood.atv_remote/audio_capture');
  static const EventChannel _nativeStream =
      EventChannel('com.molood.atv_remote/audio_capture_stream');

  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<dynamic>? _sub;
  bool _usingNative = false;
  bool _nativeUnsupported = false;

  int chunksCaptured = 0;
  int totalBytesCaptured = 0;
  int nonZeroChunks = 0;
  int maxPeakAmplitude = 0;
  int activeSampleRate = 8000;

  bool get _preferNative =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      !_nativeUnsupported;

  Future<bool> ensurePermission() async {
    if (_preferNative) {
      try {
        final has = await _nativeMethod.invokeMethod<bool>('hasPermission');
        if (has == true) return true;
        final req =
            await _nativeMethod.invokeMethod<bool>('requestPermission');
        DiagnosticLog.instance.record('audio', 'permission request=$req');
        return req == true;
      } on MissingPluginException {
        _nativeUnsupported = true;
      }
    }
    final granted = await _recorder.hasPermission();
    DiagnosticLog.instance.record('audio', 'plugin permission=$granted');
    return granted;
  }

  /// Starts streaming 16-bit mono PCM chunks at [sampleRate] Hz to [onChunk].
  Future<void> start(
    void Function(Uint8List pcm) onChunk, {
    int sampleRate = 8000,
    void Function(Object error)? onError,
  }) async {
    await stop();
    chunksCaptured = 0;
    totalBytesCaptured = 0;
    nonZeroChunks = 0;
    maxPeakAmplitude = 0;
    activeSampleRate = sampleRate;

    if (_preferNative) {
      try {
        _usingNative = true;
        final res = await _nativeMethod.invokeMethod<Object?>(
          'start',
          {'sampleRate': sampleRate},
        );
        if (res is Map) {
          activeSampleRate = (res['actualSampleRate'] as int?) ?? sampleRate;
          DiagnosticLog.instance.record(
            'audio',
            'native start ok src=${res['audioSource']} req=$sampleRate actual=$activeSampleRate decimated=${res['decimated']} minBuf=${res['minBufferSize']} buf=${res['bufferSize']}',
          );
        }
        _sub = _nativeStream.receiveBroadcastStream().listen(
          (event) {
            if (event is Uint8List) {
              _recordStatsAndEmit(event, onChunk);
            } else if (event is List<int>) {
              _recordStatsAndEmit(Uint8List.fromList(event), onChunk);
            }
          },
          onError: (Object err, StackTrace st) {
            DiagnosticLog.instance.record('audio', 'native stream error=$err');
            onError?.call(err);
          },
          cancelOnError: false,
        );
        return;
      } on MissingPluginException {
        _nativeUnsupported = true;
        _usingNative = false;
      } catch (e) {
        _usingNative = false;
        DiagnosticLog.instance.record('audio', 'native start failed err=$e');
        rethrow;
      }
    }

    _usingNative = false;
    var needsDecimate = false;
    Stream<Uint8List> stream;
    try {
      stream = await _recorder.startStream(
        RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: sampleRate,
          numChannels: 1,
          echoCancel: false,
          noiseSuppress: false,
          autoGain: false,
        ),
      );
    } catch (_) {
      if (sampleRate != 8000) rethrow;
      needsDecimate = true;
      activeSampleRate = 16000;
      stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          echoCancel: false,
          noiseSuppress: false,
          autoGain: false,
        ),
      );
    }
    DiagnosticLog.instance.record(
      'audio',
      'plugin start req=$sampleRate decimate=$needsDecimate',
    );
    _sub = stream.listen(
      (chunk) {
        final out = needsDecimate ? decimate16kTo8k(chunk) : chunk;
        _recordStatsAndEmit(out, onChunk);
      },
      onError: (Object err) {
        DiagnosticLog.instance.record('audio', 'plugin stream error=$err');
        onError?.call(err);
      },
      cancelOnError: false,
    );
  }

  void _recordStatsAndEmit(Uint8List pcm, void Function(Uint8List pcm) onChunk) {
    if (pcm.isEmpty) return;
    chunksCaptured++;
    totalBytesCaptured += pcm.length;
    var peak = 0;
    for (var i = 0; i + 1 < pcm.length; i += 2) {
      final raw = pcm[i] | (pcm[i + 1] << 8);
      final signed = raw >= 0x8000 ? raw - 0x10000 : raw;
      final a = signed.abs();
      if (a > peak) peak = a;
    }
    if (peak > maxPeakAmplitude) maxPeakAmplitude = peak;
    if (peak >= 120) nonZeroChunks++;
    if (chunksCaptured == 1) {
      DiagnosticLog.instance.record(
        'audio',
        'first chunk bytes=${pcm.length} peak=$peak',
      );
    }
    onChunk(pcm);
  }

  /// Downsamples 16-bit little-endian mono PCM from 16 kHz to 8 kHz (2:1).
  static Uint8List decimate16kTo8k(Uint8List pcm16) {
    final samples = pcm16.length ~/ 2;
    final outSamples = samples ~/ 2;
    if (outSamples == 0) return Uint8List(0);
    final out = Uint8List(outSamples * 2);
    for (var i = 0; i < outSamples; i++) {
      final src = i * 4;
      out[i * 2] = pcm16[src];
      out[i * 2 + 1] = pcm16[src + 1];
    }
    return out;
  }

  Future<void> stop() async {
    final hadSub = _sub != null;
    await _sub?.cancel();
    _sub = null;
    if (_usingNative) {
      _usingNative = false;
      try {
        final stats = await _nativeMethod.invokeMethod<Object?>('stop');
        if (stats is Map) {
          DiagnosticLog.instance.record(
            'audio',
            'native stop chunks=${stats['chunksCaptured']} bytes=${stats['totalBytes']} nonZero=${stats['nonZeroChunks']} peak=${stats['maxPeak']}${stats['error'] != null ? ' err=${stats['error']}' : ''}',
          );
          return;
        }
      } catch (e) {
        DiagnosticLog.instance.record('audio', 'native stop err=$e');
      }
      return;
    }
    try {
      await _recorder.stop();
    } catch (_) {}
    if (hadSub || chunksCaptured > 0) {
      DiagnosticLog.instance.record(
        'audio',
        'plugin stop chunks=$chunksCaptured bytes=$totalBytesCaptured nonZero=$nonZeroChunks peak=$maxPeakAmplitude',
      );
    }
  }

  Future<void> dispose() async {
    await stop();
    try {
      await _recorder.dispose();
    } catch (_) {}
  }
}
