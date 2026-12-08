import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../atv/atv_controller.dart';
import '../i18n/strings.dart';
import 'command_registry.dart';
import 'layout_models.dart';
import 'theme.dart';
import 'widgets/aurora_background.dart';
import 'widgets/glass.dart';
import 'widgets/user_custom_layout.dart';

/// Visual grid remote layout editor launched strictly from
/// Settings -> Remote Layout -> Create Your Own (or editing a saved layout).
class LayoutEditorScreen extends StatefulWidget {
  final CustomLayoutDef? initial;
  const LayoutEditorScreen({super.key, this.initial});

  @override
  State<LayoutEditorScreen> createState() => _LayoutEditorScreenState();
}

class _LayoutEditorScreenState extends State<LayoutEditorScreen> {
  late CustomLayoutDef _draft;
  late final TextEditingController _nameCtrl;
  final List<CustomLayoutDef> _undoStack = [];
  final List<CustomLayoutDef> _redoStack = [];
  String? _selectedItemId;
  bool _previewMode = false;
  int _nextIdSeq = 1;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now().millisecondsSinceEpoch;
    _draft = widget.initial ??
        CustomLayoutDef(
          id: 'custom_$now',
          name: 'My Remote',
          columns: 4,
          rows: 7,
          items: const [],
          updatedAt: now,
        );
    _nextIdSeq = _draft.items.length + 1;
    _nameCtrl = TextEditingController(text: _draft.name);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _commit(CustomLayoutDef next) {
    _undoStack.add(_draft);
    if (_undoStack.length > 40) _undoStack.removeAt(0);
    _redoStack.clear();
    setState(() {
      _draft = next;
      if (_selectedItemId != null &&
          !_draft.items.any((e) => e.id == _selectedItemId)) {
        _selectedItemId = null;
      }
    });
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    Haptics.select();
    _redoStack.add(_draft);
    setState(() {
      _draft = _undoStack.removeLast();
      _nameCtrl.text = _draft.name;
    });
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    Haptics.select();
    _undoStack.add(_draft);
    setState(() {
      _draft = _redoStack.removeLast();
      _nameCtrl.text = _draft.name;
    });
  }

  bool _canPlace(LayoutGridItem candidate, {String? ignoreId}) {
    if (!candidate.withinBounds(_draft.columns, _draft.rows)) return false;
    for (final existing in _draft.items) {
      if (ignoreId != null && existing.id == ignoreId) continue;
      if (candidate.overlaps(existing)) return false;
    }
    return true;
  }

  LayoutGridItem? _findFirstSlot(GridControlType type,
      {CustomButtonConfig? customButton}) {
    final (spanW, spanH) = type.defaultSpan;
    for (var r = 0; r <= _draft.rows - spanH; r++) {
      for (var c = 0; c <= _draft.columns - spanW; c++) {
        final item = LayoutGridItem(
          id: 'item_$_nextIdSeq',
          type: type,
          col: c,
          row: r,
          colSpan: spanW,
          rowSpan: spanH,
          customButton: customButton,
        );
        if (_canPlace(item)) return item;
      }
    }
    return null;
  }

  void _showMsg(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 1600),
          backgroundColor: AppTheme.surface,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.rSm),
          ),
          content: Text(message),
        ),
      );
  }

  Future<void> _addControlAt(
    GridControlType type, {
    int? targetCol,
    int? targetRow,
  }) async {
    CustomButtonConfig? customCfg;
    if (type == GridControlType.customButton) {
      customCfg = await _openCustomButtonBuilder();
      if (!mounted || customCfg == null) return;
    }

    LayoutGridItem? placed;
    if (targetCol != null && targetRow != null) {
      final (spanW, spanH) = type.defaultSpan;
      final clampedCol =
          targetCol.clamp(0, math.max(0, _draft.columns - spanW)).toInt();
      final clampedRow =
          targetRow.clamp(0, math.max(0, _draft.rows - spanH)).toInt();
      final candidate = LayoutGridItem(
        id: 'item_$_nextIdSeq',
        type: type,
        col: clampedCol,
        row: clampedRow,
        colSpan: spanW,
        rowSpan: spanH,
        customButton: customCfg,
      );
      if (_canPlace(candidate)) {
        placed = candidate;
      } else {
        _showMsg('Cannot place here: space overlaps another control.');
        return;
      }
    } else {
      placed = _findFirstSlot(type, customButton: customCfg);
      if (placed == null) {
        _showMsg('No free space left on the ${_draft.columns}×${_draft.rows} grid.');
        return;
      }
    }

    _nextIdSeq++;
    Haptics.tap();
    _commit(_draft.copyWith(items: [..._draft.items, placed]));
    setState(() => _selectedItemId = placed!.id);
  }

  void _moveItem(String itemId, int toCol, int toRow) {
    final idx = _draft.items.indexWhere((e) => e.id == itemId);
    if (idx < 0) return;
    final current = _draft.items[idx];
    final clampedCol =
        toCol.clamp(0, math.max(0, _draft.columns - current.colSpan)).toInt();
    final clampedRow =
        toRow.clamp(0, math.max(0, _draft.rows - current.rowSpan)).toInt();
    if (clampedCol == current.col && clampedRow == current.row) return;

    final moved = current.copyWith(col: clampedCol, row: clampedRow);
    if (!_canPlace(moved, ignoreId: current.id)) {
      _showMsg('Target cells overlap another control.');
      return;
    }
    Haptics.nav();
    final updated = List<LayoutGridItem>.from(_draft.items);
    updated[idx] = moved;
    _commit(_draft.copyWith(items: updated));
  }

  void _resizeSelected(int dCols, int dRows) {
    final item = _selectedItem;
    if (item == null || !item.type.isResizable) return;
    final nextW = (item.colSpan + dCols).clamp(1, _draft.columns - item.col);
    final nextH = (item.rowSpan + dRows).clamp(1, _draft.rows - item.row);
    if (nextW == item.colSpan && nextH == item.rowSpan) return;
    final resized = item.copyWith(colSpan: nextW, rowSpan: nextH);
    if (!_canPlace(resized, ignoreId: item.id)) {
      _showMsg('Cannot resize: would overlap another control.');
      return;
    }
    Haptics.tap();
    final updated = _draft.items.map((e) => e.id == item.id ? resized : e).toList();
    _commit(_draft.copyWith(items: updated));
  }

  Future<void> _editSelectedCustomButton() async {
    final item = _selectedItem;
    if (item == null || item.type != GridControlType.customButton) return;
    final edited = await _openCustomButtonBuilder(initial: item.customButton);
    if (!mounted || edited == null) return;
    final updated = _draft.items
        .map((e) => e.id == item.id ? e.copyWith(customButton: edited) : e)
        .toList();
    _commit(_draft.copyWith(items: updated));
  }

  void _removeSelected() {
    final id = _selectedItemId;
    if (id == null) return;
    Haptics.heavy();
    _commit(_draft.copyWith(
      items: _draft.items.where((e) => e.id != id).toList(),
    ));
  }

  void _changeGridSize(int cols, int rows) {
    for (final item in _draft.items) {
      if (!item.withinBounds(cols, rows)) {
        _showMsg('Move or remove controls outside $cols×$rows first.');
        return;
      }
    }
    Haptics.select();
    _commit(_draft.copyWith(columns: cols, rows: rows));
  }

  void _loadStarterTemplate() {
    Haptics.select();
    final starter = [
      const LayoutGridItem(
        id: 'tpl_status',
        type: GridControlType.connectionBadge,
        col: 0,
        row: 0,
        colSpan: 2,
        rowSpan: 1,
      ),
      const LayoutGridItem(
        id: 'tpl_mute',
        type: GridControlType.mute,
        col: 2,
        row: 0,
      ),
      const LayoutGridItem(
        id: 'tpl_power',
        type: GridControlType.power,
        col: 3,
        row: 0,
      ),
      const LayoutGridItem(
        id: 'tpl_dpad',
        type: GridControlType.dpad,
        col: 0,
        row: 1,
        colSpan: 3,
        rowSpan: 3,
      ),
      const LayoutGridItem(
        id: 'tpl_vol',
        type: GridControlType.volumeRocker,
        col: 3,
        row: 1,
        colSpan: 1,
        rowSpan: 2,
      ),
      const LayoutGridItem(
        id: 'tpl_mic',
        type: GridControlType.mic,
        col: 3,
        row: 3,
      ),
      const LayoutGridItem(
        id: 'tpl_back',
        type: GridControlType.back,
        col: 0,
        row: 4,
      ),
      const LayoutGridItem(
        id: 'tpl_home',
        type: GridControlType.home,
        col: 1,
        row: 4,
      ),
      const LayoutGridItem(
        id: 'tpl_apps',
        type: GridControlType.quickAccess,
        col: 2,
        row: 4,
      ),
      const LayoutGridItem(
        id: 'tpl_text',
        type: GridControlType.textInput,
        col: 3,
        row: 4,
      ),
    ];
    _nextIdSeq = 20;
    _commit(_draft.copyWith(columns: 4, rows: 7, items: starter));
  }

  void _clearCanvas() {
    Haptics.heavy();
    _commit(_draft.copyWith(items: const []));
  }

  Future<CustomButtonConfig?> _openCustomButtonBuilder({
    CustomButtonConfig? initial,
  }) {
    return showModalBottomSheet<CustomButtonConfig>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _CustomButtonBuilderSheet(initial: initial),
    );
  }

  LayoutGridItem? get _selectedItem {
    if (_selectedItemId == null) return null;
    for (final e in _draft.items) {
      if (e.id == _selectedItemId) return e;
    }
    return null;
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      _showMsg('Please enter a layout name.');
      return;
    }
    if (_draft.hasOverlaps()) {
      _showMsg('Resolve overlapping controls before saving.');
      return;
    }
    for (final item in _draft.items) {
      if (item.type == GridControlType.customButton) {
        final cfg = item.customButton;
        if (cfg == null) {
          _showMsg('Custom button is missing a command configuration.');
          return;
        }
        final err = CommandRegistry.validateButton(cfg);
        if (err != null) {
          _showMsg(err);
          return;
        }
      }
    }
    final c = context.read<AtvController>();
    final saved = _draft.copyWith(
      name: name,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await c.saveCustomLayout(saved, activate: true);
    Haptics.confirm();
    if (mounted) Navigator.pop(context, saved);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final c = context.watch<AtvController>();
    final selected = _selectedItem;

    return Scaffold(
      backgroundColor: AppTheme.bg0,
      body: AuroraBackground(
        child: SafeArea(
          child: Column(
            children: [
              // Top bar: back/cancel, name input, undo/redo, grid size, preview, save.
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 12, 6),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: Icons.close_rounded,
                      size: 38,
                      iconSize: 20,
                      tooltip: s.cancel,
                      onTap: () => Navigator.pop(context),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 38,
                        child: TextField(
                          controller: _nameCtrl,
                          style: const TextStyle(
                            color: AppTheme.textHi,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Layout name',
                            hintStyle:
                                const TextStyle(color: AppTheme.textLo),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            filled: true,
                            fillColor: AppTheme.glassTint,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(
                                  color: AppTheme.glassStroke),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(
                                  color: AppTheme.glassStroke),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(Icons.undo_rounded, size: 20),
                      color:
                          _undoStack.isEmpty ? AppTheme.textLo : AppTheme.textHi,
                      tooltip: 'Undo',
                      onPressed: _undoStack.isEmpty ? null : _undo,
                    ),
                    IconButton(
                      icon: const Icon(Icons.redo_rounded, size: 20),
                      color:
                          _redoStack.isEmpty ? AppTheme.textLo : AppTheme.textHi,
                      tooltip: 'Redo',
                      onPressed: _redoStack.isEmpty ? null : _redo,
                    ),
                    IconButton(
                      icon: Icon(
                        _previewMode
                            ? Icons.edit_rounded
                            : Icons.visibility_rounded,
                        size: 20,
                      ),
                      color:
                          _previewMode ? AppTheme.accent : AppTheme.textHi,
                      tooltip: _previewMode ? 'Edit' : 'Preview',
                      onPressed: () {
                        Haptics.select();
                        setState(() => _previewMode = !_previewMode);
                      },
                    ),
                    PopupMenuButton<String>(
                      icon: const Icon(Icons.tune_rounded,
                          size: 20, color: AppTheme.textHi),
                      color: AppTheme.surface,
                      tooltip: 'Grid Options',
                      onSelected: (value) {
                        if (value == 'template') {
                          _loadStarterTemplate();
                        } else if (value == 'clear') {
                          _clearCanvas();
                        } else if (value == '4x7') {
                          _changeGridSize(4, 7);
                        } else if (value == '3x6') {
                          _changeGridSize(3, 6);
                        } else if (value == '5x8') {
                          _changeGridSize(5, 8);
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                            value: '3x6', child: Text('Grid 3×6 (Large)')),
                        PopupMenuItem(
                            value: '4x7', child: Text('Grid 4×7 (Standard)')),
                        PopupMenuItem(
                            value: '5x8', child: Text('Grid 5×8 (Dense)')),
                        PopupMenuDivider(),
                        PopupMenuItem(
                            value: 'template',
                            child: Text('Load Starter Template')),
                        PopupMenuItem(
                            value: 'clear', child: Text('Clear Canvas')),
                      ],
                    ),
                    const SizedBox(width: 2),
                    Pressable(
                      onTap: _save,
                      haptic: HapticStyle.confirm,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          gradient: AppTheme.accentGradient,
                        ),
                        child: Text(
                          s.save,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Mode banner + Selected control inspector.
              if (_previewMode)
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppTheme.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: AppTheme.accent.withValues(alpha: 0.45)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.visibility_rounded,
                          size: 16, color: AppTheme.accent),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Preview Mode — taps simulate controls without sending TV commands.',
                          style:
                              TextStyle(color: AppTheme.textHi, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                )
              else if (selected != null)
                _SelectedInspector(
                  item: selected,
                  onNudge: (dc, dr) =>
                      _moveItem(selected.id, selected.col + dc, selected.row + dr),
                  onResize: _resizeSelected,
                  onEditCustom: selected.type == GridControlType.customButton
                      ? _editSelectedCustomButton
                      : null,
                  onRemove: _removeSelected,
                ),

              // Canvas area (portrait phone frame, adapts cleanly to compact/landscape viewports).
              Expanded(
                child: LayoutBuilder(
                  builder: (_, canvasBox) {
                    final frame = AspectRatio(
                      aspectRatio: 9 / 15,
                      child: GlassPanel(
                        radius: AppTheme.rLg,
                        padding: const EdgeInsets.all(10),
                        child: _previewMode
                            ? UserCustomLayoutView(
                                layout: _draft,
                                controller: c,
                                previewMode: true,
                                onTextInput: () {},
                                onQuickAccess: () {},
                              )
                            : _EditableGridCanvas(
                                draft: _draft,
                                selectedId: _selectedItemId,
                                onSelect: (id) =>
                                    setState(() => _selectedItemId = id),
                                onDropNew: (type, col, row) => _addControlAt(
                                  type,
                                  targetCol: col,
                                  targetRow: row,
                                ),
                                onMoveExisting: _moveItem,
                              ),
                      ),
                    );
                    if (canvasBox.maxHeight < 260) {
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: Center(
                          child: SizedBox(height: 360, child: frame),
                        ),
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Center(child: frame),
                    );
                  },
                ),
              ),

              // Control Palette (Edit mode only).
              if (!_previewMode)
                _ControlPalette(
                  onTapType: (t) => _addControlAt(t),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditableGridCanvas extends StatelessWidget {
  final CustomLayoutDef draft;
  final String? selectedId;
  final ValueChanged<String?> onSelect;
  final void Function(GridControlType type, int col, int row) onDropNew;
  final void Function(String id, int col, int row) onMoveExisting;

  const _EditableGridCanvas({
    required this.draft,
    required this.selectedId,
    required this.onSelect,
    required this.onDropNew,
    required this.onMoveExisting,
  });

  @override
  Widget build(BuildContext context) {
    const gap = 6.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = math.max(1, draft.columns);
        final rows = math.max(1, draft.rows);
        final cellW = math.max(20.0, (constraints.maxWidth - gap * (cols - 1)) / cols);
        final cellH = math.max(20.0, (constraints.maxHeight - gap * (rows - 1)) / rows);

        return Stack(
          children: [
            // Snap cells (each cell is a DragTarget for palette drops or item moves).
            for (var r = 0; r < rows; r++)
              for (var c = 0; c < cols; c++)
                Positioned(
                  left: c * (cellW + gap),
                  top: r * (cellH + gap),
                  width: cellW,
                  height: cellH,
                  child: DragTarget<Object>(
                    onWillAcceptWithDetails: (_) => true,
                    onAcceptWithDetails: (details) {
                      final data = details.data;
                      if (data is GridControlType) {
                        onDropNew(data, c, r);
                      } else if (data is String) {
                        onMoveExisting(data, c, r);
                      }
                    },
                    builder: (_, candidateData, _) {
                      final hovered = candidateData.isNotEmpty;
                      return GestureDetector(
                        onTap: () => onSelect(null),
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            color: hovered
                                ? AppTheme.accent.withValues(alpha: 0.22)
                                : Colors.white.withValues(alpha: 0.03),
                            border: Border.all(
                              color: hovered
                                  ? AppTheme.accent
                                  : Colors.white.withValues(alpha: 0.08),
                              width: hovered ? 1.4 : 1,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),

            if (draft.items.isEmpty)
              const IgnorePointer(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Text(
                      'Drag or tap controls below to build your remote',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textLo, fontSize: 13),
                    ),
                  ),
                ),
              ),

            // Placed controls (Draggable<String> to move across grid).
            for (final item in draft.items)
              if (item.withinBounds(cols, rows))
                Positioned(
                  key: ValueKey('edit-item-${item.id}'),
                  left: item.col * (cellW + gap),
                  top: item.row * (cellH + gap),
                  width: item.colSpan * cellW + (item.colSpan - 1) * gap,
                  height: item.rowSpan * cellH + (item.rowSpan - 1) * gap,
                  child: Draggable<String>(
                    data: item.id,
                    feedback: Material(
                      color: Colors.transparent,
                      child: SizedBox(
                        width: item.colSpan * cellW,
                        height: item.rowSpan * cellH,
                        child: _PlacedEditTile(
                          item: item,
                          selected: true,
                        ),
                      ),
                    ),
                    childWhenDragging: Opacity(
                      opacity: 0.3,
                      child: _PlacedEditTile(
                        item: item,
                        selected: item.id == selectedId,
                      ),
                    ),
                    child: GestureDetector(
                      onTap: () {
                        Haptics.select();
                        onSelect(item.id);
                      },
                      child: _PlacedEditTile(
                        item: item,
                        selected: item.id == selectedId,
                      ),
                    ),
                  ),
                ),
          ],
        );
      },
    );
  }
}

class _PlacedEditTile extends StatelessWidget {
  final LayoutGridItem item;
  final bool selected;

  const _PlacedEditTile({required this.item, required this.selected});

  @override
  Widget build(BuildContext context) {
    final label = item.customButton?.label ?? item.type.defaultLabel;
    final icon = item.type == GridControlType.customButton
        ? CustomButtonIcons.resolve(item.customButton?.iconId ?? 'bolt')
        : _paletteIcon(item.type);
    final accent = item.type == GridControlType.customButton
        ? Color(item.customButton?.colorValue ?? AppTheme.accent.toARGB32())
        : AppTheme.accent;

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: selected
            ? accent.withValues(alpha: 0.24)
            : AppTheme.surface.withValues(alpha: 0.9),
        border: Border.all(
          color: selected ? accent : AppTheme.glassStroke,
          width: selected ? 1.8 : 1.0,
        ),
      ),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: selected ? accent : AppTheme.textHi),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.textHi,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectedInspector extends StatelessWidget {
  final LayoutGridItem item;
  final void Function(int dc, int dr) onNudge;
  final void Function(int dw, int dh) onResize;
  final VoidCallback? onEditCustom;
  final VoidCallback onRemove;

  const _SelectedInspector({
    required this.item,
    required this.onNudge,
    required this.onResize,
    this.onEditCustom,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final title = item.customButton?.label ?? item.type.defaultLabel;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.glassStroke),
      ),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '$title (${item.colSpan}×${item.rowSpan})',
            style: const TextStyle(
              color: AppTheme.accent,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          IconButton(
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.chevron_left_rounded, size: 18),
            tooltip: 'Move Left',
            onPressed: () => onNudge(-1, 0),
          ),
          IconButton(
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 18),
            tooltip: 'Move Up',
            onPressed: () => onNudge(0, -1),
          ),
          IconButton(
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
            tooltip: 'Move Down',
            onPressed: () => onNudge(0, 1),
          ),
          IconButton(
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.chevron_right_rounded, size: 18),
            tooltip: 'Move Right',
            onPressed: () => onNudge(1, 0),
          ),
          if (item.type.isResizable) ...[
            _MiniChip(label: 'W-', onTap: () => onResize(-1, 0)),
            _MiniChip(label: 'W+', onTap: () => onResize(1, 0)),
            _MiniChip(label: 'H-', onTap: () => onResize(0, -1)),
            _MiniChip(label: 'H+', onTap: () => onResize(0, 1)),
          ],
          if (onEditCustom != null)
            _MiniChip(label: 'Edit Action', onTap: onEditCustom!),
          IconButton(
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.delete_outline_rounded,
                size: 18, color: AppTheme.danger),
            tooltip: 'Remove',
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

class _MiniChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _MiniChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          color: AppTheme.glassTint,
          border: Border.all(color: AppTheme.glassStroke),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: AppTheme.textHi,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _PaletteScrollBehavior extends MaterialScrollBehavior {
  const _PaletteScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

class _ControlPalette extends StatefulWidget {
  final ValueChanged<GridControlType> onTapType;
  const _ControlPalette({required this.onTapType});

  @override
  State<_ControlPalette> createState() => _ControlPaletteState();
}

class _ControlPaletteState extends State<_ControlPalette> {
  final ScrollController _scrollCtrl = ScrollController();

  static final List<GridControlType> _orderedTypes = [
    GridControlType.customButton,
    GridControlType.dpad,
    GridControlType.home,
    GridControlType.back,
    ...GridControlType.values.where((t) =>
        t != GridControlType.customButton &&
        t != GridControlType.dpad &&
        t != GridControlType.home &&
        t != GridControlType.back),
  ];

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      radius: AppTheme.rLg,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Row(
            children: [
              Expanded(
                child: Text(
                  'CONTROL PALETTE (TAP OR DRAG)',
                  style: TextStyle(
                    color: AppTheme.textLo,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                  ),
                ),
              ),
              Text(
                'Swipe ↔ · Drag ↑',
                style: TextStyle(
                  color: AppTheme.textLo,
                  fontSize: 10,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 70,
            child: ScrollConfiguration(
              behavior: const _PaletteScrollBehavior(),
              child: Scrollbar(
                controller: _scrollCtrl,
                thumbVisibility: true,
                thickness: 3,
                radius: const Radius.circular(2),
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: ListView.separated(
                    controller: _scrollCtrl,
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    itemCount: _orderedTypes.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      final type = _orderedTypes[i];
                      final chip = GestureDetector(
                        onTap: () => widget.onTapType(type),
                        child: Container(
                          width: 78,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 6),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            color: type == GridControlType.customButton
                                ? AppTheme.accent.withValues(alpha: 0.16)
                                : AppTheme.glassTint,
                            border: Border.all(
                              color: type == GridControlType.customButton
                                  ? AppTheme.accent
                                  : AppTheme.glassStroke,
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                _paletteIcon(type),
                                size: 18,
                                color: type == GridControlType.customButton
                                    ? AppTheme.accent
                                    : AppTheme.textHi,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                type.defaultLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.textHi,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                      return Draggable<GridControlType>(
                        affinity: Axis.vertical,
                        data: type,
                        feedback: Material(
                          color: Colors.transparent,
                          child: Opacity(opacity: 0.9, child: chip),
                        ),
                        child: chip,
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomButtonBuilderSheet extends StatefulWidget {
  final CustomButtonConfig? initial;
  const _CustomButtonBuilderSheet({this.initial});

  @override
  State<_CustomButtonBuilderSheet> createState() =>
      _CustomButtonBuilderSheetState();
}

class _CustomButtonBuilderSheetState extends State<_CustomButtonBuilderSheet> {
  static const _colors = [
    0xFF23DDF5,
    0xFF7B61FF,
    0xFFFF4D8D,
    0xFF2EE59D,
    0xFFFFB547,
    0xFFFF5252,
    0xFFE8EEF8,
  ];

  late final TextEditingController _nameCtrl;
  late final TextEditingController _labelCtrl;
  late final TextEditingController _uriCtrl;
  late String _iconId;
  late int _colorValue;
  late List<RemoteCommandAction> _steps;
  int _selectedRegistryIdx = 0;
  int _selectedDelayMs = 0;

  @override
  void initState() {
    super.initState();
    final init = widget.initial;
    _nameCtrl = TextEditingController(text: init?.name ?? 'Custom Action');
    _labelCtrl = TextEditingController(text: init?.label ?? 'Action');
    _uriCtrl = TextEditingController();
    _iconId = init?.iconId ?? 'bolt';
    _colorValue = init?.colorValue ?? _colors.first;
    _steps = List.of(
      init?.commands ?? [CommandRegistry.entries.first.action],
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _labelCtrl.dispose();
    _uriCtrl.dispose();
    super.dispose();
  }

  CustomButtonConfig _buildCandidate() => CustomButtonConfig(
        name: _nameCtrl.text.trim(),
        label: _labelCtrl.text.trim(),
        iconId: _iconId,
        colorValue: _colorValue,
        commands: List.unmodifiable(_steps),
      );

  void _addRegistryStep() {
    if (_steps.length >= CustomButtonConfig.maxCommands) return;
    final entry = CommandRegistry.entries[_selectedRegistryIdx];
    setState(() {
      _steps.add(RemoteCommandAction(
        kind: entry.action.kind,
        keyCode: entry.action.keyCode,
        appUri: entry.action.appUri,
        label: entry.action.label,
        delayMs: _selectedDelayMs,
      ));
    });
  }

  void _addCustomUriStep() {
    if (_steps.length >= CustomButtonConfig.maxCommands) return;
    final uri = _uriCtrl.text.trim();
    final action = RemoteCommandAction(
      kind: RemoteCommandKind.appLink,
      appUri: uri,
      label: 'App Link',
      delayMs: _selectedDelayMs,
    );
    final err = CommandRegistry.validateAction(action);
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    setState(() {
      _steps.add(action);
      _uriCtrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final candidate = _buildCandidate();
    final validationError = CommandRegistry.validateButton(candidate);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      margin: const EdgeInsets.all(10),
      padding: EdgeInsets.fromLTRB(18, 16, 18, 16 + bottomInset),
      decoration: BoxDecoration(
        color: AppTheme.bg1,
        borderRadius: BorderRadius.circular(AppTheme.rXl),
        border: Border.all(color: AppTheme.glassStroke),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.bolt_rounded, color: AppTheme.accent),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Custom Button',
                    style: TextStyle(
                      color: AppTheme.textHi,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded,
                      color: AppTheme.textMid),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _nameCtrl,
                    onChanged: (_) => setState(() {}),
                    style: const TextStyle(color: AppTheme.textHi),
                    decoration: const InputDecoration(
                      labelText: 'Name',
                      labelStyle: TextStyle(color: AppTheme.textMid),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _labelCtrl,
                    onChanged: (_) => setState(() {}),
                    style: const TextStyle(color: AppTheme.textHi),
                    decoration: const InputDecoration(
                      labelText: 'Button Label',
                      labelStyle: TextStyle(color: AppTheme.textMid),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text(
              'Icon & Accent',
              style: TextStyle(
                  color: AppTheme.textMid,
                  fontSize: 12,
                  fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: CustomButtonIcons.all.entries.map((e) {
                final active = e.key == _iconId;
                return GestureDetector(
                  onTap: () => setState(() => _iconId = e.key),
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9),
                      color: active
                          ? Color(_colorValue).withValues(alpha: 0.25)
                          : AppTheme.glassTint,
                      border: Border.all(
                        color: active ? Color(_colorValue) : AppTheme.glassStroke,
                      ),
                    ),
                    child: Icon(e.value,
                        size: 18,
                        color: active ? Color(_colorValue) : AppTheme.textHi),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            Row(
              children: _colors.map((cv) {
                final active = cv == _colorValue;
                return GestureDetector(
                  onTap: () => setState(() => _colorValue = cv),
                  child: Container(
                    width: 26,
                    height: 26,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(cv),
                      border: Border.all(
                        color: active ? Colors.white : Colors.transparent,
                        width: 2.2,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            Text(
              'Commands (${_steps.length}/${CustomButtonConfig.maxCommands})',
              style: const TextStyle(
                  color: AppTheme.textMid,
                  fontSize: 12,
                  fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < _steps.length; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppTheme.glassTint,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.glassStroke),
                ),
                child: Row(
                  children: [
                    Text(
                      '${i + 1}. ${_steps[i].label.isNotEmpty ? _steps[i].label : _steps[i].kind.name}'
                      '${_steps[i].delayMs > 0 ? ' (+${_steps[i].delayMs}ms)' : ''}',
                      style: const TextStyle(
                          color: AppTheme.textHi, fontSize: 13),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded,
                          size: 18, color: AppTheme.danger),
                      onPressed: () => setState(() => _steps.removeAt(i)),
                    ),
                  ],
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: _selectedRegistryIdx,
                    isExpanded: true,
                    dropdownColor: AppTheme.surface,
                    style: const TextStyle(color: AppTheme.textHi, fontSize: 13),
                    items: [
                      for (var i = 0; i < CommandRegistry.entries.length; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text(
                            '${CommandRegistry.entries[i].category}: ${CommandRegistry.entries[i].label}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _selectedRegistryIdx = v);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                DropdownButton<int>(
                  value: _selectedDelayMs,
                  dropdownColor: AppTheme.surface,
                  style: const TextStyle(color: AppTheme.textMid, fontSize: 12),
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('0ms')),
                    DropdownMenuItem(value: 200, child: Text('200ms')),
                    DropdownMenuItem(value: 500, child: Text('500ms')),
                    DropdownMenuItem(value: 1000, child: Text('1000ms')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedDelayMs = v);
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.add_circle_rounded,
                      color: AppTheme.accent),
                  tooltip: 'Add Step',
                  onPressed: _addRegistryStep,
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _uriCtrl,
                    style: const TextStyle(color: AppTheme.textHi, fontSize: 12),
                    decoration: const InputDecoration(
                      hintText: 'Or app URI (https://...)',
                      hintStyle: TextStyle(color: AppTheme.textLo),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _addCustomUriStep,
                  child: const Text('Add URI'),
                ),
              ],
            ),
            if (validationError != null) ...[
              const SizedBox(height: 8),
              Text(
                validationError,
                style: const TextStyle(color: AppTheme.danger, fontSize: 12),
              ),
            ],
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: validationError == null
                  ? () => Navigator.pop(context, candidate)
                  : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.accent,
                foregroundColor: Colors.black,
              ),
              child: const Text('Save Button'),
            ),
          ],
        ),
      ),
    );
  }
}

IconData _paletteIcon(GridControlType type) => switch (type) {
      GridControlType.dpad => Icons.gamepad_rounded,
      GridControlType.ok => Icons.radio_button_checked_rounded,
      GridControlType.back => Icons.arrow_back_rounded,
      GridControlType.home => Icons.home_rounded,
      GridControlType.volumeUp => Icons.volume_up_rounded,
      GridControlType.volumeDown => Icons.volume_down_rounded,
      GridControlType.volumeRocker => Icons.graphic_eq_rounded,
      GridControlType.mute => Icons.volume_off_rounded,
      GridControlType.textInput => Icons.keyboard_rounded,
      GridControlType.mic => Icons.mic_rounded,
      GridControlType.quickAccess => Icons.apps_rounded,
      GridControlType.appYouTube => Icons.play_circle_fill_rounded,
      GridControlType.appJioHotstar => Icons.auto_awesome_rounded,
      GridControlType.appPrimeVideo => Icons.movie_rounded,
      GridControlType.appNetflix => Icons.local_movies_rounded,
      GridControlType.power => Icons.power_settings_new_rounded,
      GridControlType.guide => Icons.live_tv_rounded,
      GridControlType.input => Icons.input_rounded,
      GridControlType.info => Icons.info_outline_rounded,
      GridControlType.tvSettings => Icons.settings_input_component_rounded,
      GridControlType.playPause => Icons.play_arrow_rounded,
      GridControlType.connectionBadge => Icons.wifi_rounded,
      GridControlType.customButton => Icons.bolt_rounded,
    };
