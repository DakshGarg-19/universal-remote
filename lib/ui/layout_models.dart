import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../atv/key_codes.dart';

/// Schema version for persisted remote layouts.
class LayoutSchema {
  static const int currentVersion = 2;
}

/// Supported safe TV action types for user-created custom buttons and macros.
enum RemoteCommandKind { key, appLink, textInput, voiceNative, quickAccess }

/// A single validated command step executed by a custom remote button.
class RemoteCommandAction {
  final RemoteCommandKind kind;
  final int? keyCode;
  final String? appUri;
  final String label;
  final int delayMs;

  const RemoteCommandAction({
    required this.kind,
    this.keyCode,
    this.appUri,
    this.label = '',
    this.delayMs = 0,
  });

  static final Set<int> allowedKeyCodes = {
    KeyCode.dpadUp,
    KeyCode.dpadDown,
    KeyCode.dpadLeft,
    KeyCode.dpadRight,
    KeyCode.dpadCenter,
    KeyCode.home,
    KeyCode.back,
    KeyCode.power,
    KeyCode.menu,
    KeyCode.search,
    KeyCode.assist,
    KeyCode.volumeUp,
    KeyCode.volumeDown,
    KeyCode.mute,
    KeyCode.volumeMute,
    KeyCode.mediaPlayPause,
    KeyCode.mediaPlay,
    KeyCode.mediaPause,
    KeyCode.mediaStop,
    KeyCode.mediaNext,
    KeyCode.mediaPrevious,
    KeyCode.mediaRewind,
    KeyCode.mediaFastForward,
    KeyCode.channelUp,
    KeyCode.channelDown,
    KeyCode.input,
    KeyCode.settings,
    KeyCode.guide,
    KeyCode.info,
    KeyCode.captions,
    keyCodeDelete,
    keyCodeEnter,
    for (var d = 0; d <= 9; d++) KeyCode.digit(d),
  };

  static bool hasSafeAppScheme(String uri) {
    final trimmed = uri.trim().toLowerCase();
    return trimmed.startsWith('https://') ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('vnd.youtube://') ||
        trimmed.startsWith('netflix://');
  }

  bool get isValid {
    if (delayMs < 0 || delayMs > 2000) return false;
    switch (kind) {
      case RemoteCommandKind.key:
        return keyCode != null && allowedKeyCodes.contains(keyCode);
      case RemoteCommandKind.appLink:
        return appUri != null &&
            appUri!.trim().isNotEmpty &&
            hasSafeAppScheme(appUri!);
      case RemoteCommandKind.textInput:
      case RemoteCommandKind.voiceNative:
      case RemoteCommandKind.quickAccess:
        return true;
    }
  }

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        if (keyCode != null) 'keyCode': keyCode,
        if (appUri != null) 'appUri': appUri,
        'label': label,
        'delayMs': delayMs,
      };

  factory RemoteCommandAction.fromJson(Map<String, dynamic> j) =>
      RemoteCommandAction(
        kind: RemoteCommandKind.values.firstWhere(
          (k) => k.name == j['kind'],
          orElse: () => RemoteCommandKind.key,
        ),
        keyCode: j['keyCode'] as int?,
        appUri: j['appUri'] as String?,
        label: (j['label'] as String?) ?? '',
        delayMs: (j['delayMs'] as int?) ?? 0,
      );
}

/// Curated safe icon library for user-created custom buttons.
class CustomButtonIcons {
  static const Map<String, IconData> all = {
    'bolt': Icons.bolt_rounded,
    'tv': Icons.tv_rounded,
    'home': Icons.home_rounded,
    'back': Icons.arrow_back_rounded,
    'power': Icons.power_settings_new_rounded,
    'play': Icons.play_arrow_rounded,
    'movie': Icons.movie_rounded,
    'apps': Icons.apps_rounded,
    'volume': Icons.volume_up_rounded,
    'mute': Icons.volume_off_rounded,
    'search': Icons.search_rounded,
    'mic': Icons.mic_rounded,
    'keyboard': Icons.keyboard_rounded,
    'input': Icons.input_rounded,
    'star': Icons.star_rounded,
    'settings': Icons.settings_rounded,
  };

  static IconData resolve(String iconId) => all[iconId] ?? Icons.bolt_rounded;
}

/// Configuration for a user-created custom remote button (single action or
/// bounded macro sequence).
class CustomButtonConfig {
  static const int maxCommands = 8;

  final String name;
  final String label;
  final String iconId;
  final int colorValue;
  final List<RemoteCommandAction> commands;

  const CustomButtonConfig({
    required this.name,
    required this.label,
    this.iconId = 'bolt',
    this.colorValue = 0xFF23DDF5,
    required this.commands,
  });

  bool get isValid =>
      label.trim().isNotEmpty &&
      commands.isNotEmpty &&
      commands.length <= maxCommands &&
      commands.every((c) => c.isValid);

  Map<String, dynamic> toJson() => {
        'name': name,
        'label': label,
        'iconId': iconId,
        'colorValue': colorValue,
        'commands': commands.map((c) => c.toJson()).toList(),
      };

  factory CustomButtonConfig.fromJson(Map<String, dynamic> j) =>
      CustomButtonConfig(
        name: (j['name'] as String?) ?? 'Custom',
        label: (j['label'] as String?) ?? 'Action',
        iconId: (j['iconId'] as String?) ?? 'bolt',
        colorValue: (j['colorValue'] as int?) ?? 0xFF23DDF5,
        commands: (j['commands'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(RemoteCommandAction.fromJson)
            .toList(),
      );
}

/// Supported controls available in the visual grid layout editor.
enum GridControlType {
  dpad,
  ok,
  back,
  home,
  volumeUp,
  volumeDown,
  volumeRocker,
  mute,
  textInput,
  mic,
  quickAccess,
  appYouTube,
  appJioHotstar,
  appPrimeVideo,
  appNetflix,
  power,
  guide,
  input,
  info,
  tvSettings,
  playPause,
  connectionBadge,
  customButton,
}

extension GridControlMeta on GridControlType {
  String get defaultLabel => switch (this) {
        GridControlType.dpad => 'D-Pad',
        GridControlType.ok => 'OK',
        GridControlType.back => 'Back',
        GridControlType.home => 'Home',
        GridControlType.volumeUp => 'Vol +',
        GridControlType.volumeDown => 'Vol -',
        GridControlType.volumeRocker => 'VOL',
        GridControlType.mute => 'Mute',
        GridControlType.textInput => 'Text Input',
        GridControlType.mic => 'Mic',
        GridControlType.quickAccess => 'TV Apps',
        GridControlType.appYouTube => 'YouTube',
        GridControlType.appJioHotstar => 'JioHotstar',
        GridControlType.appPrimeVideo => 'Prime Video',
        GridControlType.appNetflix => 'Netflix',
        GridControlType.power => 'Power',
        GridControlType.guide => 'Guide',
        GridControlType.input => 'Input',
        GridControlType.info => 'Info',
        GridControlType.tvSettings => 'TV Settings',
        GridControlType.playPause => 'Play/Pause',
        GridControlType.connectionBadge => 'Status',
        GridControlType.customButton => 'Custom',
      };

  (int colSpan, int rowSpan) get defaultSpan => switch (this) {
        GridControlType.dpad => (3, 3),
        GridControlType.volumeRocker => (1, 2),
        GridControlType.connectionBadge => (2, 1),
        _ => (1, 1),
      };

  bool get isResizable => switch (this) {
        GridControlType.dpad ||
        GridControlType.volumeRocker ||
        GridControlType.connectionBadge ||
        GridControlType.textInput ||
        GridControlType.quickAccess ||
        GridControlType.customButton =>
          true,
        _ => false,
      };
}

/// One placed control on a user-created grid layout canvas.
class LayoutGridItem {
  final String id;
  final GridControlType type;
  final int col;
  final int row;
  final int colSpan;
  final int rowSpan;
  final CustomButtonConfig? customButton;

  const LayoutGridItem({
    required this.id,
    required this.type,
    required this.col,
    required this.row,
    this.colSpan = 1,
    this.rowSpan = 1,
    this.customButton,
  });

  bool overlaps(LayoutGridItem other) {
    if (identical(this, other) || id == other.id) return false;
    final xOverlap = col < other.col + other.colSpan &&
        col + colSpan > other.col;
    final yOverlap = row < other.row + other.rowSpan &&
        row + rowSpan > other.row;
    return xOverlap && yOverlap;
  }

  bool withinBounds(int columns, int rows) =>
      col >= 0 &&
      row >= 0 &&
      colSpan >= 1 &&
      rowSpan >= 1 &&
      col + colSpan <= columns &&
      row + rowSpan <= rows;

  LayoutGridItem copyWith({
    int? col,
    int? row,
    int? colSpan,
    int? rowSpan,
    CustomButtonConfig? customButton,
  }) =>
      LayoutGridItem(
        id: id,
        type: type,
        col: col ?? this.col,
        row: row ?? this.row,
        colSpan: colSpan ?? this.colSpan,
        rowSpan: rowSpan ?? this.rowSpan,
        customButton: customButton ?? this.customButton,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'col': col,
        'row': row,
        'colSpan': colSpan,
        'rowSpan': rowSpan,
        if (customButton != null) 'customButton': customButton!.toJson(),
      };

  factory LayoutGridItem.fromJson(Map<String, dynamic> j) => LayoutGridItem(
        id: (j['id'] as String?) ?? '',
        type: GridControlType.values.firstWhere(
          (t) => t.name == j['type'],
          orElse: () => GridControlType.ok,
        ),
        col: (j['col'] as int?) ?? 0,
        row: (j['row'] as int?) ?? 0,
        colSpan: (j['colSpan'] as int?) ?? 1,
        rowSpan: (j['rowSpan'] as int?) ?? 1,
        customButton: j['customButton'] is Map<String, dynamic>
            ? CustomButtonConfig.fromJson(
                j['customButton'] as Map<String, dynamic>,
              )
            : null,
      );
}

/// User-created remote layout saved locally per phone.
class CustomLayoutDef {
  final String id;
  final String name;
  final int columns;
  final int rows;
  final List<LayoutGridItem> items;
  final int updatedAt;

  const CustomLayoutDef({
    required this.id,
    required this.name,
    this.columns = 4,
    this.rows = 7,
    required this.items,
    required this.updatedAt,
  });

  bool hasOverlaps() {
    for (var i = 0; i < items.length; i++) {
      if (!items[i].withinBounds(columns, rows)) return true;
      for (var j = i + 1; j < items.length; j++) {
        if (items[i].overlaps(items[j])) return true;
      }
    }
    return false;
  }

  CustomLayoutDef copyWith({
    String? id,
    String? name,
    int? columns,
    int? rows,
    List<LayoutGridItem>? items,
    int? updatedAt,
  }) =>
      CustomLayoutDef(
        id: id ?? this.id,
        name: name ?? this.name,
        columns: columns ?? this.columns,
        rows: rows ?? this.rows,
        items: items ?? this.items,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'columns': columns,
        'rows': rows,
        'items': items.map((i) => i.toJson()).toList(),
        'updatedAt': updatedAt,
      };

  factory CustomLayoutDef.fromJson(Map<String, dynamic> j) => CustomLayoutDef(
        id: (j['id'] as String?) ?? '',
        name: (j['name'] as String?) ?? 'My Remote',
        columns: ((j['columns'] as int?) ?? 4).clamp(3, 6),
        rows: ((j['rows'] as int?) ?? 7).clamp(5, 10),
        items: (j['items'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(LayoutGridItem.fromJson)
            .toList(),
        updatedAt: (j['updatedAt'] as int?) ?? 0,
      );

  static String encodeList(List<CustomLayoutDef> list) =>
      jsonEncode(list.map((e) => e.toJson()).toList());

  static List<CustomLayoutDef> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map<String, dynamic>>()
          .map(CustomLayoutDef.fromJson)
          .where((l) => l.id.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }
}

/// Configurable TV application shortcut for Quick Access.
class TvAppShortcut {
  final String id;
  final String name;
  final String uri;
  final int accentColorValue;
  final String iconKey;

  const TvAppShortcut({
    required this.id,
    required this.name,
    required this.uri,
    required this.accentColorValue,
    required this.iconKey,
  });

  static const List<TvAppShortcut> defaults = [
    TvAppShortcut(
      id: 'youtube',
      name: 'YouTube',
      uri: 'https://www.youtube.com',
      accentColorValue: 0xFFFF0033,
      iconKey: 'youtube',
    ),
    TvAppShortcut(
      id: 'jiohotstar',
      name: 'JioHotstar',
      uri: 'https://www.hotstar.com',
      accentColorValue: 0xFF1F80E0,
      iconKey: 'jiohotstar',
    ),
    TvAppShortcut(
      id: 'prime_video',
      name: 'Amazon Prime Video',
      uri: 'https://app.primevideo.com',
      accentColorValue: 0xFF00A8E1,
      iconKey: 'prime_video',
    ),
    TvAppShortcut(
      id: 'netflix',
      name: 'Netflix',
      uri: 'https://www.netflix.com/title',
      accentColorValue: 0xFFE50914,
      iconKey: 'netflix',
    ),
  ];

  TvAppShortcut copyWith({String? name, String? uri}) => TvAppShortcut(
        id: id,
        name: name ?? this.name,
        uri: uri ?? this.uri,
        accentColorValue: accentColorValue,
        iconKey: iconKey,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'uri': uri,
        'accentColorValue': accentColorValue,
        'iconKey': iconKey,
      };

  factory TvAppShortcut.fromJson(Map<String, dynamic> j) => TvAppShortcut(
        id: (j['id'] as String?) ?? '',
        name: (j['name'] as String?) ?? 'App',
        uri: (j['uri'] as String?) ?? '',
        accentColorValue: (j['accentColorValue'] as int?) ?? 0xFF23DDF5,
        iconKey: (j['iconKey'] as String?) ?? 'tv',
      );

  static String encodeList(List<TvAppShortcut> list) =>
      jsonEncode(list.map((e) => e.toJson()).toList());

  static List<TvAppShortcut> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return List.of(defaults);
    try {
      final list = jsonDecode(raw) as List;
      final parsed = list
          .whereType<Map<String, dynamic>>()
          .map(TvAppShortcut.fromJson)
          .where((a) => a.id.isNotEmpty && a.uri.isNotEmpty)
          .toList();
      return parsed.isEmpty ? List.of(defaults) : parsed;
    } catch (_) {
      return List.of(defaults);
    }
  }
}
