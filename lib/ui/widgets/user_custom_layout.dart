import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../atv/atv_controller.dart';
import '../../atv/diagnostics.dart';
import '../../atv/key_codes.dart';
import '../../atv/remote_client.dart';
import '../../i18n/strings.dart';
import '../command_registry.dart';
import '../layout_models.dart';
import '../theme.dart';
import 'glass.dart';

/// Live operational (or safe preview-only) renderer for a user-created
/// [CustomLayoutDef].
class UserCustomLayoutView extends StatelessWidget {
  final CustomLayoutDef layout;
  final AtvController controller;
  final VoidCallback onTextInput;
  final VoidCallback onQuickAccess;
  final bool previewMode;

  const UserCustomLayoutView({
    super.key,
    required this.layout,
    required this.controller,
    required this.onTextInput,
    required this.onQuickAccess,
    this.previewMode = false,
  });

  void _previewFeedback(BuildContext context, String label) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 900),
          backgroundColor: AppTheme.surface,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.rSm),
          ),
          content: Text('Preview: $label (no TV command sent)'),
        ),
      );
  }

  void _sendKey(BuildContext context, int keyCode, String label) {
    if (previewMode) {
      _previewFeedback(context, label);
      return;
    }
    CommandLatencyTracker.instance.markUiPress(keyCode);
    controller.sendKey(keyCode);
  }

  void _launchApp(BuildContext context, String appId, String fallbackLabel) {
    if (previewMode) {
      _previewFeedback(context, fallbackLabel);
      return;
    }
    final app = controller.appShortcuts.firstWhere(
      (a) => a.id == appId,
      orElse: () => TvAppShortcut.defaults.firstWhere(
        (a) => a.id == appId,
        orElse: () => TvAppShortcut.defaults.first,
      ),
    );
    controller.launchTvApp(app);
  }

  @override
  Widget build(BuildContext context) {
    const gap = 8.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = math.max(1, layout.columns);
        final rows = math.max(1, layout.rows);
        final availW = math.max(80.0, constraints.maxWidth);
        final availH = math.max(80.0, constraints.maxHeight);
        final cellW = math.max(24.0, (availW - gap * (cols - 1)) / cols);
        final cellH = math.max(24.0, (availH - gap * (rows - 1)) / rows);

        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (final item in layout.items)
              if (item.withinBounds(cols, rows))
                Positioned(
                  key: ValueKey('user-item-${item.id}'),
                  left: item.col * (cellW + gap),
                  top: item.row * (cellH + gap),
                  width: item.colSpan * cellW + (item.colSpan - 1) * gap,
                  height: item.rowSpan * cellH + (item.rowSpan - 1) * gap,
                  child: _GridControlTile(
                    item: item,
                    controller: controller,
                    previewMode: previewMode,
                    onSendKey: (kc, lbl) => _sendKey(context, kc, lbl),
                    onTextInput: () {
                      if (previewMode) {
                        _previewFeedback(context, 'Text Input');
                      } else {
                        onTextInput();
                      }
                    },
                    onQuickAccess: () {
                      if (previewMode) {
                        _previewFeedback(context, 'TV Apps Quick Access');
                      } else {
                        onQuickAccess();
                      }
                    },
                    onLaunchApp: (id, lbl) => _launchApp(context, id, lbl),
                    onPreview: (lbl) => _previewFeedback(context, lbl),
                  ),
                ),
          ],
        );
      },
    );
  }
}

class _GridControlTile extends StatelessWidget {
  final LayoutGridItem item;
  final AtvController controller;
  final bool previewMode;
  final void Function(int keyCode, String label) onSendKey;
  final VoidCallback onTextInput;
  final VoidCallback onQuickAccess;
  final void Function(String appId, String label) onLaunchApp;
  final void Function(String label) onPreview;

  const _GridControlTile({
    required this.item,
    required this.controller,
    required this.previewMode,
    required this.onSendKey,
    required this.onTextInput,
    required this.onQuickAccess,
    required this.onLaunchApp,
    required this.onPreview,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    switch (item.type) {
      case GridControlType.dpad:
        return _GridDpad(
          onKey: (kc, lbl) => onSendKey(kc, lbl),
        );
      case GridControlType.volumeRocker:
        return _GridVolumeRocker(
          onUp: () => onSendKey(KeyCode.volumeUp, 'Vol +'),
          onDown: () => onSendKey(KeyCode.volumeDown, 'Vol -'),
        );
      case GridControlType.connectionBadge:
        return _GridConnectionBadge(controller: controller);
      case GridControlType.mic:
        return _GridMicButton(
          controller: controller,
          previewMode: previewMode,
          onPreview: onPreview,
        );
      case GridControlType.customButton:
        final cfg = item.customButton;
        final color = Color(cfg?.colorValue ?? AppTheme.accent.toARGB32());
        final label = cfg?.label ?? item.type.defaultLabel;
        final icon = CustomButtonIcons.resolve(cfg?.iconId ?? 'bolt');
        return _GridActionTile(
          icon: icon,
          label: label,
          accent: color,
          haptic: HapticStyle.tap,
          onTap: () {
            if (previewMode) {
              onPreview(label);
              return;
            }
            if (cfg != null) {
              CommandRegistry.executeButton(
                cfg,
                controller: controller,
                onTextInput: onTextInput,
                onQuickAccess: onQuickAccess,
              );
            }
          },
        );
      case GridControlType.ok:
        return _GridActionTile(
          icon: Icons.radio_button_checked_rounded,
          label: s.ok,
          accent: AppTheme.accent,
          haptic: HapticStyle.confirm,
          triggerOnDown: true,
          onTap: () => onSendKey(KeyCode.dpadCenter, s.ok),
        );
      case GridControlType.back:
        return _GridActionTile(
          icon: Icons.arrow_back_rounded,
          label: s.back,
          haptic: HapticStyle.confirm,
          triggerOnDown: true,
          onTap: () => onSendKey(KeyCode.back, s.back),
        );
      case GridControlType.home:
        return _GridActionTile(
          icon: Icons.home_rounded,
          label: s.home,
          haptic: HapticStyle.confirm,
          triggerOnDown: true,
          onTap: () => onSendKey(KeyCode.home, s.home),
        );
      case GridControlType.volumeUp:
        return _GridActionTile(
          icon: Icons.volume_up_rounded,
          label: 'Vol +',
          repeatOnHold: true,
          haptic: HapticStyle.nav,
          onTap: () => onSendKey(KeyCode.volumeUp, 'Vol +'),
        );
      case GridControlType.volumeDown:
        return _GridActionTile(
          icon: Icons.volume_down_rounded,
          label: 'Vol -',
          repeatOnHold: true,
          haptic: HapticStyle.nav,
          onTap: () => onSendKey(KeyCode.volumeDown, 'Vol -'),
        );
      case GridControlType.mute:
        return _GridActionTile(
          icon: Icons.volume_off_rounded,
          label: s.mute,
          haptic: HapticStyle.tap,
          triggerOnDown: true,
          onTap: () => onSendKey(KeyCode.mute, s.mute),
        );
      case GridControlType.textInput:
        return _GridActionTile(
          icon: Icons.keyboard_rounded,
          label: s.textInput,
          haptic: HapticStyle.tap,
          onTap: onTextInput,
        );
      case GridControlType.quickAccess:
        return _GridActionTile(
          icon: Icons.apps_rounded,
          label: s.quickAccess,
          accent: AppTheme.accent,
          haptic: HapticStyle.tap,
          onTap: onQuickAccess,
        );
      case GridControlType.appYouTube:
        return _GridActionTile(
          icon: Icons.play_circle_fill_rounded,
          label: 'YouTube',
          accent: const Color(0xFFFF0033),
          onTap: () => onLaunchApp('youtube', 'YouTube'),
        );
      case GridControlType.appJioHotstar:
        return _GridActionTile(
          icon: Icons.auto_awesome_rounded,
          label: 'JioHotstar',
          accent: const Color(0xFF1F80E0),
          onTap: () => onLaunchApp('jiohotstar', 'JioHotstar'),
        );
      case GridControlType.appPrimeVideo:
        return _GridActionTile(
          icon: Icons.movie_rounded,
          label: 'Prime',
          accent: const Color(0xFF00A8E1),
          onTap: () => onLaunchApp('prime_video', 'Amazon Prime Video'),
        );
      case GridControlType.appNetflix:
        return _GridActionTile(
          icon: Icons.local_movies_rounded,
          label: 'Netflix',
          accent: const Color(0xFFE50914),
          onTap: () => onLaunchApp('netflix', 'Netflix'),
        );
      case GridControlType.power:
        return _GridActionTile(
          icon: Icons.power_settings_new_rounded,
          label: s.power,
          accent: AppTheme.accentPink,
          haptic: HapticStyle.power,
          onTap: () => onSendKey(KeyCode.power, s.power),
        );
      case GridControlType.guide:
        return _GridActionTile(
          icon: Icons.live_tv_rounded,
          label: s.guide,
          haptic: HapticStyle.tap,
          triggerOnDown: true,
          onTap: () => onSendKey(KeyCode.guide, s.guide),
        );
      case GridControlType.input:
        return _GridActionTile(
          icon: Icons.input_rounded,
          label: s.input,
          haptic: HapticStyle.tap,
          triggerOnDown: true,
          onTap: () => onSendKey(KeyCode.input, s.input),
        );
      case GridControlType.info:
        return _GridActionTile(
          icon: Icons.info_outline_rounded,
          label: s.info,
          haptic: HapticStyle.tap,
          triggerOnDown: true,
          onTap: () => onSendKey(KeyCode.info, s.info),
        );
      case GridControlType.tvSettings:
        return _GridActionTile(
          icon: Icons.settings_input_component_rounded,
          label: 'TV Setup',
          haptic: HapticStyle.tap,
          triggerOnDown: true,
          onTap: () => onSendKey(KeyCode.settings, 'TV Settings'),
        );
      case GridControlType.playPause:
        return _GridActionTile(
          icon: Icons.play_arrow_rounded,
          label: 'Play',
          haptic: HapticStyle.tap,
          triggerOnDown: true,
          onTap: () => onSendKey(KeyCode.mediaPlayPause, 'Play/Pause'),
        );
    }
  }
}

class _GridActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? accent;
  final HapticStyle haptic;
  final bool repeatOnHold;
  final bool triggerOnDown;
  final VoidCallback? onTap;

  const _GridActionTile({
    required this.icon,
    required this.label,
    this.accent,
    this.haptic = HapticStyle.tap,
    this.repeatOnHold = false,
    this.triggerOnDown = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tint = accent?.withValues(alpha: 0.16);
    final border = accent != null
        ? Border.all(color: accent!.withValues(alpha: 0.55), width: 1.1)
        : null;
    final body = GlassPanel(
      radius: AppTheme.rMd,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      tint: tint,
      border: border,
      child: Center(
        child: LayoutBuilder(
          builder: (_, box) {
            final compact = box.maxHeight < 52 || box.maxWidth < 52;
            return Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: compact ? 18 : 22,
                  color: accent ?? AppTheme.textHi,
                ),
                if (!compact) ...[
                  const SizedBox(height: 3),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.textMid,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );

    if (onTap == null) return body;
    return Semantics(
      button: true,
      label: label,
      child: repeatOnHold
          ? HoldRepeat(onTrigger: onTap!, haptic: haptic, child: body)
          : Pressable(
              onTap: onTap,
              haptic: haptic,
              scale: 0.94,
              triggerOnDown: triggerOnDown,
              child: body,
            ),
    );
  }
}

class _GridMicButton extends StatefulWidget {
  final AtvController controller;
  final bool previewMode;
  final void Function(String label) onPreview;

  const _GridMicButton({
    required this.controller,
    required this.previewMode,
    required this.onPreview,
  });

  @override
  State<_GridMicButton> createState() => _GridMicButtonState();
}

class _GridMicButtonState extends State<_GridMicButton> {
  Timer? _holdTimer;
  bool _pointerActive = false;
  bool _holdTriggered = false;

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  void _onDown(PointerDownEvent _) {
    _holdTimer?.cancel();
    _pointerActive = true;
    _holdTriggered = false;
    Haptics.confirm();
    _holdTimer = Timer(const Duration(milliseconds: 180), () {
      if (!_pointerActive) return;
      _holdTriggered = true;
      if (widget.previewMode) {
        widget.onPreview('Hold to Speak (TV Voice)');
        return;
      }
      widget.controller.startHoldVoice();
    });
  }

  void _onUp(PointerUpEvent _) {
    if (!_pointerActive) return;
    _pointerActive = false;
    _holdTimer?.cancel();
    _holdTimer = null;
    if (_holdTriggered) {
      _holdTriggered = false;
      if (!widget.previewMode) widget.controller.endHoldVoice();
    } else {
      if (widget.previewMode) {
        widget.onPreview('Native TV Voice');
        return;
      }
      widget.controller.toggleNativeVoice();
    }
  }

  void _onCancel(PointerCancelEvent _) {
    if (!_pointerActive) return;
    _pointerActive = false;
    _holdTimer?.cancel();
    _holdTimer = null;
    if (_holdTriggered) {
      _holdTriggered = false;
      if (!widget.previewMode) widget.controller.cancelHoldVoice();
    }
  }

  @override
  Widget build(BuildContext context) {
    final voiceMode =
        context.select<AtvController, VoiceMode>((x) => x.voiceMode);
    final active = voiceMode != VoiceMode.idle;
    final accent = voiceMode == VoiceMode.activeHold ||
            voiceMode == VoiceMode.passiveTv
        ? AppTheme.accent
        : (active ? AppTheme.danger : AppTheme.accent);

    return Semantics(
      button: true,
      label: 'Voice · Hold to Speak / Tap to Start',
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _onDown,
        onPointerUp: _onUp,
        onPointerCancel: _onCancel,
        child: _GridActionTile(
          icon: active ? Icons.mic_rounded : Icons.mic_none_rounded,
          label: active ? 'Listening' : 'Voice',
          accent: accent,
        ),
      ),
    );
  }
}

class _GridConnectionBadge extends StatelessWidget {
  final AtvController controller;
  const _GridConnectionBadge({required this.controller});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final conn = context
        .select<AtvController, RemoteConnectionState>((x) => x.connection);
    final (color, label) = switch (conn) {
      RemoteConnectionState.connected => (AppTheme.success, s.connected),
      RemoteConnectionState.connecting => (AppTheme.warning, s.connecting),
      RemoteConnectionState.disconnected => (AppTheme.danger, s.disconnected),
    };
    return GlassPanel(
      radius: AppTheme.rMd,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  controller.tvName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.textHi,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontSize: 10),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GridVolumeRocker extends StatelessWidget {
  final VoidCallback onUp;
  final VoidCallback onDown;
  const _GridVolumeRocker({required this.onUp, required this.onDown});

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      radius: AppTheme.rXl,
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              label: 'Volume Up',
              child: HoldRepeat(
                onTrigger: onUp,
                child: const Center(
                  child: Icon(Icons.add_rounded,
                      color: AppTheme.textHi, size: 22),
                ),
              ),
            ),
          ),
          const Text(
            'VOL',
            style: TextStyle(
              color: AppTheme.textMid,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1,
            ),
          ),
          Expanded(
            child: Semantics(
              button: true,
              label: 'Volume Down',
              child: HoldRepeat(
                onTrigger: onDown,
                child: const Center(
                  child: Icon(Icons.remove_rounded,
                      color: AppTheme.textHi, size: 22),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GridDpad extends StatelessWidget {
  final void Function(int keyCode, String label) onKey;
  const _GridDpad({required this.onKey});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return LayoutBuilder(
      builder: (_, box) {
        final d = math.max(96.0, math.min(box.maxWidth, box.maxHeight));
        final okSize = (d * 0.36).clamp(38.0, 86.0);
        return Center(
          child: SizedBox(
            width: d,
            height: d,
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const RadialGradient(
                  colors: [Color(0x28FFFFFF), Color(0x0DFFFFFF)],
                ),
                border: Border.all(color: AppTheme.glassStroke, width: 1.2),
                boxShadow: AppTheme.softShadow,
              ),
              child: Stack(
                children: [
                  Align(
                    alignment: const Alignment(0, -0.82),
                    child: _dir(Icons.keyboard_arrow_up_rounded, 'Up',
                        () => onKey(KeyCode.dpadUp, 'Up')),
                  ),
                  Align(
                    alignment: const Alignment(0, 0.82),
                    child: _dir(Icons.keyboard_arrow_down_rounded, 'Down',
                        () => onKey(KeyCode.dpadDown, 'Down')),
                  ),
                  Align(
                    alignment: const Alignment(-0.82, 0),
                    child: _dir(Icons.keyboard_arrow_left_rounded, 'Left',
                        () => onKey(KeyCode.dpadLeft, 'Left')),
                  ),
                  Align(
                    alignment: const Alignment(0.82, 0),
                    child: _dir(Icons.keyboard_arrow_right_rounded, 'Right',
                        () => onKey(KeyCode.dpadRight, 'Right')),
                  ),
                  Center(
                    child: Pressable(
                      onTap: () => onKey(KeyCode.dpadCenter, s.ok),
                      glow: AppTheme.accent,
                      scale: 0.9,
                      haptic: HapticStyle.confirm,
                      triggerOnDown: true,
                      child: Container(
                        width: okSize,
                        height: okSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: AppTheme.accentGradient,
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.accent.withValues(alpha: 0.35),
                              blurRadius: 16,
                            ),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          s.ok,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _dir(IconData icon, String label, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      child: SizedBox(
        width: 44,
        height: 44,
        child: HoldRepeat(
          onTrigger: onTap,
          initialDelay: const Duration(milliseconds: 500),
          interval: const Duration(milliseconds: 180),
          child: Center(child: Icon(icon, size: 28, color: AppTheme.textHi)),
        ),
      ),
    );
  }
}
