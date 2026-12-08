import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../atv/diagnostics.dart';

/// Direction-aware icon helpers. In RTL, "back" should visually point to the
/// right, so these return the mirrored icon based on the ambient text
/// direction (set by the Localized widget).
class DirIcons {
  static IconData back(BuildContext context) =>
      Directionality.of(context) == TextDirection.rtl
          ? Icons.arrow_forward_rounded
          : Icons.arrow_back_rounded;

  static IconData chevronBack(BuildContext context) =>
      Directionality.of(context) == TextDirection.rtl
          ? Icons.chevron_right_rounded
          : Icons.chevron_left_rounded;

  static IconData chevronForward(BuildContext context) =>
      Directionality.of(context) == TextDirection.rtl
          ? Icons.chevron_left_rounded
          : Icons.chevron_right_rounded;
}

/// Centralised design tokens for the "Modern Dark + Glass" aesthetic.
class AppTheme {
  AppTheme._();

  // --- Palette ---
  static const Color bg0 = Color(0xFF07080C); // deepest background
  static const Color bg1 = Color(0xFF0D0F16); // base background
  static const Color surface = Color(0xFF14171F); // raised surface
  static const Color glassTint = Color(0x14FFFFFF); // 8% white glass fill
  static const Color glassStroke = Color(0x1FFFFFFF); // hairline border

  static const Color accent = Color(0xFF5B8CFF); // primary blue
  static const Color accent2 = Color(0xFF9B6BFF); // violet
  static const Color accentPink = Color(0xFFFF6BC1);
  static const Color success = Color(0xFF3DD68C);
  static const Color warning = Color(0xFFFFC24B);
  static const Color danger = Color(0xFFFF5C73);

  static const Color textHi = Color(0xFFF2F4F8);
  static const Color textMid = Color(0xFFAAB2C5);
  static const Color textLo = Color(0xFF6B7280);

  // --- Gradients ---
  static const LinearGradient accentGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [accent, accent2],
  );

  static const RadialGradient bgGlow = RadialGradient(
    center: Alignment(0, -0.7),
    radius: 1.3,
    colors: [Color(0xFF1A2140), bg1, bg0],
    stops: [0.0, 0.55, 1.0],
  );

  // --- Radii / spacing ---
  static const double rSm = 14;
  static const double rMd = 22;
  static const double rLg = 30;
  static const double rXl = 40;

  // --- Shadows ---
  static List<BoxShadow> get softShadow => [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.45),
          blurRadius: 24,
          offset: const Offset(0, 10),
        ),
      ];

  static List<BoxShadow> glow(Color color, {double strength = 0.5}) => [
        BoxShadow(
          color: color.withValues(alpha: strength),
          blurRadius: 28,
          spreadRadius: -4,
        ),
      ];

  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.dark,
    ).copyWith(
      surface: surface,
      primary: accent,
      secondary: accent2,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg1,
      fontFamily: 'SF Pro Display',
      textTheme: const TextTheme().apply(
        bodyColor: textHi,
        displayColor: textHi,
      ),
      splashFactory: InkSparkle.splashFactory,
    );
  }
}

/// Discrete subtle haptic profiles exposed by [Haptics].
enum HapticKind { tap, nav, select, confirm, heavy, power }

/// Haptic helpers tuned per interaction type for a subtle, tactile remote feel.
/// All calls are no-ops when [enabled] is false (user setting) and debounced
/// so nested gesture handlers or fast long-press repeats never over-vibrate.
class Haptics {
  static const MethodChannel _channel =
      MethodChannel('com.molood.atv_remote/haptics');

  static const int defaultCooldownMs = 85;
  static final Stopwatch _clock = Stopwatch()..start();

  @visibleForTesting
  static int Function()? clockMsOverride;

  static bool enabled = true;
  static int _lastMs = -1000;

  /// Optional test hook invoked whenever a haptic passes enablement + debounce.
  static void Function(HapticKind kind)? testObserver;

  static void resetForTest() {
    _lastMs = -1000;
    testObserver = null;
    clockMsOverride = null;
  }

  static int _nowMs() => clockMsOverride?.call() ?? _clock.elapsedMilliseconds;

  static bool _shouldFire({int minGapMs = defaultCooldownMs}) {
    if (!enabled) return false;
    final now = _nowMs();
    if (now - _lastMs < minGapMs) return false;
    _lastMs = now;
    return true;
  }

  static void _dispatch(HapticKind kind, {int minGapMs = defaultCooldownMs}) {
    if (!_shouldFire(minGapMs: minGapMs)) return;
    testObserver?.call(kind);
    DiagnosticLog.instance.record('haptics', 'trigger kind=${kind.name}');
    final isConfirm = kind == HapticKind.confirm ||
        kind == HapticKind.heavy ||
        kind == HapticKind.power;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      _channel.invokeMethod<Object?>('perform', {'kind': kind.name}).then(
        (res) {
          if (res is Map) {
            final executed = res['executed'] == true;
            DiagnosticLog.instance.record(
              'haptics',
              'native executed=$executed method=${res['method']} usage=${res['usage']} ms=${res['durationMs']} amp=${res['amplitude']} hasVib=${res['hasVibrator']} hasAmp=${res['hasAmplitudeControl']} osTouch=${res['systemTouchHaptics']} vibOn=${res['masterVibrateOn']} pwrSave=${res['powerSaveMode']} prim=${res['primitiveClickSupported']} sup=${res['effectSupported']} sdk=${res['sdkInt']}${res['error'] != null ? ' err=${res['error']}' : ''}',
            );
            if (!executed) _flutterFallback(isConfirm);
          } else if (res == false) {
            DiagnosticLog.instance.record('haptics', 'native returned false');
            _flutterFallback(isConfirm);
          }
        },
      ).catchError((Object e) {
        DiagnosticLog.instance.record('haptics', 'channel error=$e');
        _flutterFallback(isConfirm);
      });
      return;
    }
    _flutterFallback(isConfirm);
  }

  static void _flutterFallback(bool isConfirm) {
    if (isConfirm) {
      HapticFeedback.lightImpact();
    } else {
      HapticFeedback.selectionClick();
    }
  }

  /// Triggers a diagnostic pulse through the Android native Vibrator channel
  /// with configurable [usage] (`physical_emulation`, `touch`, `media`,
  /// `default`) and [mode] (`auto`, `predefined`, `primitive`).
  static Future<Map<String, dynamic>> runDiagnosticTest({
    String usage = 'physical_emulation',
    String mode = 'auto',
  }) async {
    DiagnosticLog.instance.record(
      'haptics',
      'diagnostic testVibrate usage=$usage mode=$mode',
    );
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final raw = await _channel.invokeMethod<Object?>(
          'testVibrate',
          {'usage': usage, 'mode': mode},
        );
        if (raw is Map) {
          final map = Map<String, dynamic>.from(raw);
          DiagnosticLog.instance.record(
            'haptics',
            'testVibrate result: executed=${map['executed']} method=${map['method']} usage=${map['usage']} hasVib=${map['hasVibrator']} hasAmp=${map['hasAmplitudeControl']} osTouch=${map['systemTouchHaptics']} vibOn=${map['masterVibrateOn']} pwrSave=${map['powerSaveMode']} prim=${map['primitiveClickSupported']} sup=${map['effectSupported']} sdk=${map['sdkInt']} err=${map['error']}',
          );
          return map;
        }
      } catch (e) {
        DiagnosticLog.instance.record('haptics', 'testVibrate error=$e');
        HapticFeedback.mediumImpact();
        return {'executed': false, 'method': 'exception', 'error': '$e'};
      }
    }
    HapticFeedback.mediumImpact();
    return {'executed': true, 'method': 'flutter_fallback'};
  }

  /// Standard button press — very light selection click.
  static void tap() => _dispatch(HapticKind.tap);

  /// D-pad / navigation step — subtle selection click.
  static void nav({int minGapMs = defaultCooldownMs}) =>
      _dispatch(HapticKind.nav, minGapMs: minGapMs);

  /// OK / confirm — gentle light impact.
  static void confirm() => _dispatch(HapticKind.confirm);

  /// Toggle / mode switch.
  static void select() => _dispatch(HapticKind.select);

  /// Important / destructive action.
  static void heavy() => _dispatch(HapticKind.heavy);

  /// Power button — subtle light impact (non-blocking).
  static void power() => _dispatch(HapticKind.power);
}
