import 'dart:collection';

/// Lightweight in-memory ring-buffer diagnostic logger for field debugging
/// (haptics, audio capture, voice sessions, IME events, text sync).
///
/// Privacy rule: callers must NEVER pass raw user-typed text or raw audio bytes.
/// Only lengths, session IDs, counters, sample rates, peak amplitudes, and error
/// strings are recorded.
class DiagnosticLog {
  DiagnosticLog._();

  static final DiagnosticLog instance = DiagnosticLog._();

  static const int maxEntries = 300;
  final ListQueue<String> _entries = ListQueue<String>(maxEntries);

  int get length => _entries.length;

  List<String> get entries => List.unmodifiable(_entries);

  void record(String category, String message) {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final ms = now.millisecond.toString().padLeft(3, '0');
    final line = '$hh:$mm:$ss.$ms [$category] $message';
    if (_entries.length >= maxEntries) {
      _entries.removeFirst();
    }
    _entries.addLast(line);
  }

  String exportText() =>
      _entries.isEmpty ? 'No diagnostic events recorded yet.' : _entries.join('\n');

  void clear() => _entries.clear();
}

/// Token tracking a single dispatched remote command across monotonic stages:
/// UI press -> command creation -> protobuf framing -> socket write.
class CommandDispatchToken {
  final int keyCode;
  final String direction;
  final int tCreateUs;
  final int? uiPressUs;
  int tSerializeUs;

  CommandDispatchToken({
    required this.keyCode,
    required this.direction,
    required this.tCreateUs,
    this.uiPressUs,
  }) : tSerializeUs = tCreateUs;
}

/// Recorded monotonic latency breakdown for a single remote command dispatch.
class CommandLatencySample {
  final int keyCode;
  final String direction;
  final int uiToCreateUs;
  final int serializeUs;
  final int socketWriteUs;
  final int totalDispatchUs;
  final bool cached;
  final bool tcpNoDelay;

  const CommandLatencySample({
    required this.keyCode,
    required this.direction,
    required this.uiToCreateUs,
    required this.serializeUs,
    required this.socketWriteUs,
    required this.totalDispatchUs,
    required this.cached,
    required this.tcpNoDelay,
  });
}

/// Monotonic microsecond latency tracker for remote key commands.
/// Separates local dispatch latency (press -> socket write) from optional
/// TV-side response time.
class CommandLatencyTracker {
  CommandLatencyTracker._();

  static final CommandLatencyTracker instance = CommandLatencyTracker._();
  static const int maxSamples = 100;

  final Stopwatch _clock = Stopwatch()..start();
  final ListQueue<CommandLatencySample> _samples = ListQueue(maxSamples);

  int? _pendingPressKeyCode;
  int _pendingPressUs = 0;

  int? _lastDispatchUs;
  int? _lastDispatchKey;
  bool _awaitingTvResponse = false;

  int get nowUs => _clock.elapsedMicroseconds;
  List<CommandLatencySample> get samples => List.unmodifiable(_samples);

  void reset() {
    _samples.clear();
    _pendingPressKeyCode = null;
    _pendingPressUs = 0;
    _lastDispatchUs = null;
    _lastDispatchKey = null;
    _awaitingTvResponse = false;
  }

  /// Marks the moment the UI pointer/gesture handler starts dispatching [keyCode].
  void markUiPress(int keyCode) {
    _pendingPressKeyCode = keyCode;
    _pendingPressUs = _clock.elapsedMicroseconds;
  }

  CommandDispatchToken beginDispatch(int keyCode, String direction) {
    final tCreateUs = _clock.elapsedMicroseconds;
    int? uiPressUs;
    if (_pendingPressKeyCode == keyCode &&
        tCreateUs - _pendingPressUs <= 50000) {
      uiPressUs = _pendingPressUs;
    }
    _pendingPressKeyCode = null;
    return CommandDispatchToken(
      keyCode: keyCode,
      direction: direction,
      tCreateUs: tCreateUs,
      uiPressUs: uiPressUs,
    );
  }

  void markSerialized(CommandDispatchToken token) {
    token.tSerializeUs = _clock.elapsedMicroseconds;
  }

  CommandLatencySample finishSocketWrite(
    CommandDispatchToken token, {
    required bool cached,
    required bool tcpNoDelay,
  }) {
    final tWriteUs = _clock.elapsedMicroseconds;
    final uiToCreateUs =
        token.uiPressUs != null ? token.tCreateUs - token.uiPressUs! : 0;
    final serializeUs = token.tSerializeUs - token.tCreateUs;
    final socketWriteUs = tWriteUs - token.tSerializeUs;
    final startUs = token.uiPressUs ?? token.tCreateUs;
    final totalDispatchUs = tWriteUs - startUs;

    final sample = CommandLatencySample(
      keyCode: token.keyCode,
      direction: token.direction,
      uiToCreateUs: uiToCreateUs,
      serializeUs: serializeUs,
      socketWriteUs: socketWriteUs,
      totalDispatchUs: totalDispatchUs,
      cached: cached,
      tcpNoDelay: tcpNoDelay,
    );

    if (_samples.length >= maxSamples) {
      _samples.removeFirst();
    }
    _samples.addLast(sample);

    _lastDispatchUs = tWriteUs;
    _lastDispatchKey = token.keyCode;
    _awaitingTvResponse = true;

    DiagnosticLog.instance.record(
      'latency',
      'tx key=${token.keyCode} dir=${token.direction} ui=${(uiToCreateUs / 1000).toStringAsFixed(2)}ms ser=${(serializeUs / 1000).toStringAsFixed(2)}ms write=${(socketWriteUs / 1000).toStringAsFixed(2)}ms total=${(totalDispatchUs / 1000).toStringAsFixed(2)}ms cached=$cached noDelay=$tcpNoDelay',
    );
    return sample;
  }

  /// Records the first non-ping frame received from the TV after a command write.
  void markTvResponse(int incomingField) {
    if (!_awaitingTvResponse || _lastDispatchUs == null) return;
    final deltaUs = _clock.elapsedMicroseconds - _lastDispatchUs!;
    _awaitingTvResponse = false;
    if (deltaUs < 0 || deltaUs > 2000000) return;
    DiagnosticLog.instance.record(
      'latency',
      'rx field=$incomingField afterKey=$_lastDispatchKey tvResp=${(deltaUs / 1000).toStringAsFixed(2)}ms',
    );
  }

  String summary() {
    if (_samples.isEmpty) return 'No command samples yet.';
    final totals = _samples.map((s) => s.totalDispatchUs).toList()..sort();
    final sum = totals.fold<int>(0, (a, b) => a + b);
    final avgMs = (sum / totals.length) / 1000.0;
    final p95Idx = ((totals.length - 1) * 0.95).round();
    final p95Ms = totals[p95Idx] / 1000.0;
    final maxMs = totals.last / 1000.0;
    final cachedCount = _samples.where((s) => s.cached).length;
    final cachePct = ((cachedCount / _samples.length) * 100).round();
    final noDelay = _samples.last.tcpNoDelay;
    return 'n=${totals.length} avg=${avgMs.toStringAsFixed(2)}ms p95=${p95Ms.toStringAsFixed(2)}ms max=${maxMs.toStringAsFixed(2)}ms cache=$cachePct% noDelay=$noDelay';
  }
}
