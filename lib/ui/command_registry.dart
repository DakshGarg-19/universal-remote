import 'package:material_ui/material_ui.dart';

import '../atv/atv_controller.dart';
import '../atv/key_codes.dart';
import 'layout_models.dart';

/// A single validated action exposed to user-created custom buttons.
class CommandRegistryEntry {
  final String id;
  final String label;
  final String category;
  final RemoteCommandAction action;

  const CommandRegistryEntry({
    required this.id,
    required this.label,
    required this.category,
    required this.action,
  });
}

/// Typed, allowlisted command registry backed solely by verified
/// Android TV Remote v2 / [AtvController] operations.
class CommandRegistry {
  static final List<CommandRegistryEntry> entries = [
    // Navigation
    const CommandRegistryEntry(
      id: 'nav_up',
      label: 'D-Pad Up',
      category: 'Navigation',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.dpadUp,
        label: 'Up',
      ),
    ),
    const CommandRegistryEntry(
      id: 'nav_down',
      label: 'D-Pad Down',
      category: 'Navigation',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.dpadDown,
        label: 'Down',
      ),
    ),
    const CommandRegistryEntry(
      id: 'nav_left',
      label: 'D-Pad Left',
      category: 'Navigation',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.dpadLeft,
        label: 'Left',
      ),
    ),
    const CommandRegistryEntry(
      id: 'nav_right',
      label: 'D-Pad Right',
      category: 'Navigation',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.dpadRight,
        label: 'Right',
      ),
    ),
    const CommandRegistryEntry(
      id: 'nav_ok',
      label: 'OK / Select',
      category: 'Navigation',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.dpadCenter,
        label: 'OK',
      ),
    ),
    const CommandRegistryEntry(
      id: 'nav_back',
      label: 'Back',
      category: 'Navigation',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.back,
        label: 'Back',
      ),
    ),
    const CommandRegistryEntry(
      id: 'nav_home',
      label: 'Home',
      category: 'Navigation',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.home,
        label: 'Home',
      ),
    ),
    const CommandRegistryEntry(
      id: 'nav_menu',
      label: 'Menu',
      category: 'Navigation',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.menu,
        label: 'Menu',
      ),
    ),

    // Volume
    const CommandRegistryEntry(
      id: 'vol_up',
      label: 'Volume Up',
      category: 'Volume',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.volumeUp,
        label: 'Vol +',
      ),
    ),
    const CommandRegistryEntry(
      id: 'vol_down',
      label: 'Volume Down',
      category: 'Volume',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.volumeDown,
        label: 'Vol -',
      ),
    ),
    const CommandRegistryEntry(
      id: 'vol_mute',
      label: 'Mute',
      category: 'Volume',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.mute,
        label: 'Mute',
      ),
    ),

    // Media
    const CommandRegistryEntry(
      id: 'media_play_pause',
      label: 'Play / Pause',
      category: 'Media',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.mediaPlayPause,
        label: 'Play/Pause',
      ),
    ),
    const CommandRegistryEntry(
      id: 'media_play',
      label: 'Play',
      category: 'Media',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.mediaPlay,
        label: 'Play',
      ),
    ),
    const CommandRegistryEntry(
      id: 'media_pause',
      label: 'Pause',
      category: 'Media',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.mediaPause,
        label: 'Pause',
      ),
    ),
    const CommandRegistryEntry(
      id: 'media_stop',
      label: 'Stop',
      category: 'Media',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.mediaStop,
        label: 'Stop',
      ),
    ),
    const CommandRegistryEntry(
      id: 'media_next',
      label: 'Next Track',
      category: 'Media',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.mediaNext,
        label: 'Next',
      ),
    ),
    const CommandRegistryEntry(
      id: 'media_prev',
      label: 'Previous Track',
      category: 'Media',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.mediaPrevious,
        label: 'Prev',
      ),
    ),
    const CommandRegistryEntry(
      id: 'media_rew',
      label: 'Rewind',
      category: 'Media',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.mediaRewind,
        label: 'Rewind',
      ),
    ),
    const CommandRegistryEntry(
      id: 'media_ff',
      label: 'Fast Forward',
      category: 'Media',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.mediaFastForward,
        label: 'FF',
      ),
    ),

    // TV Controls
    const CommandRegistryEntry(
      id: 'tv_power',
      label: 'Power',
      category: 'TV',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.power,
        label: 'Power',
      ),
    ),
    const CommandRegistryEntry(
      id: 'tv_input',
      label: 'Input / Source',
      category: 'TV',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.input,
        label: 'Input',
      ),
    ),
    const CommandRegistryEntry(
      id: 'tv_guide',
      label: 'TV Guide',
      category: 'TV',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.guide,
        label: 'Guide',
      ),
    ),
    const CommandRegistryEntry(
      id: 'tv_info',
      label: 'Info',
      category: 'TV',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.info,
        label: 'Info',
      ),
    ),
    const CommandRegistryEntry(
      id: 'tv_settings',
      label: 'TV Settings',
      category: 'TV',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.settings,
        label: 'TV Settings',
      ),
    ),
    const CommandRegistryEntry(
      id: 'tv_captions',
      label: 'Captions',
      category: 'TV',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.captions,
        label: 'Captions',
      ),
    ),
    const CommandRegistryEntry(
      id: 'tv_ch_up',
      label: 'Channel Up',
      category: 'TV',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.channelUp,
        label: 'Ch +',
      ),
    ),
    const CommandRegistryEntry(
      id: 'tv_ch_down',
      label: 'Channel Down',
      category: 'TV',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.key,
        keyCode: KeyCode.channelDown,
        label: 'Ch -',
      ),
    ),

    // Streaming Apps
    for (final app in TvAppShortcut.defaults)
      CommandRegistryEntry(
        id: 'app_${app.id}',
        label: app.name,
        category: 'Streaming Apps',
        action: RemoteCommandAction(
          kind: RemoteCommandKind.appLink,
          appUri: app.uri,
          label: app.name,
        ),
      ),

    // Utilities
    const CommandRegistryEntry(
      id: 'util_text_input',
      label: 'Open Text Input',
      category: 'Utilities',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.textInput,
        label: 'Text Input',
      ),
    ),
    const CommandRegistryEntry(
      id: 'util_voice_native',
      label: 'Native TV Voice',
      category: 'Utilities',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.voiceNative,
        label: 'TV Voice',
      ),
    ),
    const CommandRegistryEntry(
      id: 'util_quick_access',
      label: 'TV Apps Quick Access',
      category: 'Utilities',
      action: RemoteCommandAction(
        kind: RemoteCommandKind.quickAccess,
        label: 'TV Apps',
      ),
    ),
  ];

  /// Validates a single [RemoteCommandAction], returning `null` if valid or a
  /// clear user-facing error message if unsupported/unsafe.
  static String? validateAction(RemoteCommandAction action) {
    if (action.delayMs < 0 || action.delayMs > 2000) {
      return 'Step delay must be between 0 and 2000 ms.';
    }
    switch (action.kind) {
      case RemoteCommandKind.key:
        if (action.keyCode == null ||
            !RemoteCommandAction.allowedKeyCodes.contains(action.keyCode)) {
          return 'Unsupported Android TV key code: ${action.keyCode}.';
        }
        return null;
      case RemoteCommandKind.appLink:
        final uri = action.appUri?.trim() ?? '';
        if (uri.isEmpty) {
          return 'TV App URI cannot be empty.';
        }
        if (!RemoteCommandAction.hasSafeAppScheme(uri)) {
          return 'App URI must use https://, http://, vnd.youtube://, or netflix://.';
        }
        return null;
      case RemoteCommandKind.textInput:
      case RemoteCommandKind.voiceNative:
      case RemoteCommandKind.quickAccess:
        return null;
    }
  }

  /// Validates a complete [CustomButtonConfig], returning `null` when valid.
  static String? validateButton(CustomButtonConfig config) {
    if (config.label.trim().isEmpty) {
      return 'Button label is required.';
    }
    if (config.commands.isEmpty) {
      return 'Assign at least one supported TV command.';
    }
    if (config.commands.length > CustomButtonConfig.maxCommands) {
      return 'A button macro can have at most ${CustomButtonConfig.maxCommands} steps.';
    }
    for (var i = 0; i < config.commands.length; i++) {
      final err = validateAction(config.commands[i]);
      if (err != null) return 'Step ${i + 1}: $err';
    }
    return null;
  }

  /// Executes every validated step in [config] using verified [AtvController]
  /// operations. Returns `false` and sends nothing if validation fails.
  static Future<bool> executeButton(
    CustomButtonConfig config, {
    required AtvController controller,
    required VoidCallback onTextInput,
    required VoidCallback onQuickAccess,
  }) async {
    if (!config.isValid) return false;
    for (final step in config.commands) {
      if (!step.isValid) return false;
      if (step.delayMs > 0) {
        await Future<void>.delayed(Duration(milliseconds: step.delayMs));
      }
      switch (step.kind) {
        case RemoteCommandKind.key:
          controller.sendKey(step.keyCode!);
        case RemoteCommandKind.appLink:
          controller.launchApp(step.appUri!.trim());
        case RemoteCommandKind.textInput:
          onTextInput();
        case RemoteCommandKind.voiceNative:
          await controller.toggleNativeVoice();
        case RemoteCommandKind.quickAccess:
          onQuickAccess();
      }
    }
    return true;
  }
}
