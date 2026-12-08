import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../atv/atv_controller.dart';
import '../atv/diagnostics.dart';
import '../i18n/strings.dart';
import 'layout_editor_screen.dart';
import 'layout_models.dart';
import 'theme.dart';
import 'widgets/aurora_background.dart';
import 'widgets/glass.dart';

/// Settings — remote layout, haptics, language, about.
class SettingsScreen extends StatelessWidget {
  final VoidCallback? onOpenLayoutEditor;
  const SettingsScreen({super.key, this.onOpenLayoutEditor});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<AtvController>();
    final s = S.of(context);
    return Scaffold(
      backgroundColor: AppTheme.bg0,
      body: AuroraBackground(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 14, 16, 8),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: Icons.chevron_left_rounded,
                      size: 42,
                      iconSize: 26,
                      onTap: () => Navigator.pop(context),
                      tooltip: s.back,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      s.settings,
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textHi,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  children: [
                    _SectionLabel(s.remoteLayout),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: _LayoutCard(
                        layout: RemoteLayout.classic,
                        selected: c.layout == RemoteLayout.classic,
                        onTap: () => c.setLayout(RemoteLayout.classic),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: _LayoutCard(
                        layout: RemoteLayout.custom,
                        selected: c.layout == RemoteLayout.custom,
                        onTap: () => c.setLayout(RemoteLayout.custom),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _LayoutCard(
                        layout: RemoteLayout.userCustom,
                        selected: c.layout == RemoteLayout.userCustom,
                        onTap: () => _openEditor(context, c),
                      ),
                    ),
                    if (c.customLayouts.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      _SectionLabel(s.savedCustomLayouts),
                      ...c.customLayouts.map((def) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _SavedCustomLayoutRow(
                              def: def,
                              selected: c.layout == RemoteLayout.userCustom &&
                                  c.activeCustomLayoutId == def.id,
                              onSelect: () => c.selectCustomLayout(def.id),
                              onEdit: () {
                                Haptics.select();
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        LayoutEditorScreen(initial: def),
                                  ),
                                );
                              },
                              onDuplicate: () {
                                Haptics.tap();
                                c.duplicateCustomLayout(def.id);
                              },
                              onDelete: () {
                                Haptics.heavy();
                                c.deleteCustomLayout(def.id);
                              },
                            ),
                          )),
                    ],
                    if (c.layout != RemoteLayout.classic)
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton.icon(
                          onPressed: () {
                            Haptics.select();
                            c.resetLayoutToDefault();
                          },
                          icon: const Icon(Icons.restart_alt_rounded,
                              size: 18, color: AppTheme.textMid),
                          label: Text(
                            s.resetToDefault,
                            style: const TextStyle(color: AppTheme.textMid),
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),
                    _SectionLabel(s.language),
                    GlassPanel(
                      radius: AppTheme.rMd,
                      padding: const EdgeInsets.all(6),
                      child: Row(
                        children: AppLang.values.map((l) {
                          final active = c.lang == l;
                          return Expanded(
                            child: GestureDetector(
                              onTap: () {
                                Haptics.select();
                                c.setLang(l);
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  borderRadius:
                                      BorderRadius.circular(AppTheme.rSm),
                                  gradient:
                                      active ? AppTheme.accentGradient : null,
                                ),
                                child: Text(
                                  l.nativeName,
                                  style: TextStyle(
                                    color: active
                                        ? Colors.white
                                        : AppTheme.textMid,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 15,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 20),
                    _SectionLabel(s.feedback),
                    GlassPanel(
                      radius: AppTheme.rMd,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 6),
                      child: Row(
                        children: [
                          const Icon(Icons.vibration_rounded,
                              color: AppTheme.textHi, size: 22),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(s.hapticFeedback,
                                style: const TextStyle(
                                    color: AppTheme.textHi, fontSize: 16)),
                          ),
                          Switch(
                            value: c.hapticsEnabled,
                            activeThumbColor: Colors.white,
                            activeTrackColor: AppTheme.accent,
                            onChanged: (v) {
                              c.setHaptics(v);
                              if (v) Haptics.confirm();
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    GlassPanel(
                      radius: AppTheme.rMd,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      child: Row(
                        children: [
                          const Icon(Icons.bug_report_outlined,
                              color: AppTheme.accent, size: 22),
                          const SizedBox(width: 14),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Diagnostics',
                                    style: TextStyle(
                                        color: AppTheme.textHi, fontSize: 15)),
                                Text('Test vibration & inspect runtime logs',
                                    style: TextStyle(
                                        color: AppTheme.textMid, fontSize: 12)),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              final res = await Haptics.runDiagnosticTest();
                              if (!context.mounted) return;
                              final summary =
                                  'vib=${res['executed']} (${res['method']}) · hw=${res['hasVibrator']} · amp=${res['hasAmplitudeControl']} · usage=${res['usage']} · pwrSave=${res['powerSaveMode']} · osTouch=${res['systemTouchHaptics']}';
                              ScaffoldMessenger.of(context)
                                ..hideCurrentSnackBar()
                                ..showSnackBar(SnackBar(
                                  content: Text(summary),
                                  backgroundColor: AppTheme.surface,
                                  behavior: SnackBarBehavior.floating,
                                ));
                            },
                            child: const Text('Test Vib',
                                style: TextStyle(color: AppTheme.accent)),
                          ),
                          TextButton(
                            onPressed: () => _openDiagnosticsSheet(context),
                            child: const Text('Logs',
                                style: TextStyle(color: AppTheme.textHi)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    _SectionLabel(s.about),
                    GlassPanel(
                      radius: AppTheme.rMd,
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(AppTheme.rSm),
                              gradient: AppTheme.accentGradient,
                            ),
                            child: const Icon(Icons.settings_remote_rounded,
                                color: Colors.white, size: 24),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('NEON Remote',
                                    style: TextStyle(
                                        color: AppTheme.textHi,
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700)),
                                const SizedBox(height: 2),
                                Text(s.appTagline,
                                    style: const TextStyle(
                                        color: AppTheme.textMid, fontSize: 12)),
                                const SizedBox(height: 2),
                                Text(s.mitAttribution,
                                    style: const TextStyle(
                                        color: AppTheme.textLo, fontSize: 11)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text('v${c.appVersion}',
                              style: const TextStyle(
                                  color: AppTheme.textMid, fontSize: 13)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openDiagnosticsSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => const _DiagnosticsSheet(),
    );
  }

  void _openEditor(BuildContext context, AtvController c) {
    Haptics.select();
    if (onOpenLayoutEditor != null) {
      onOpenLayoutEditor!();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const LayoutEditorScreen()),
    );
  }
}

class _SavedCustomLayoutRow extends StatelessWidget {
  final CustomLayoutDef def;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;

  const _SavedCustomLayoutRow({
    required this.def,
    required this.selected,
    required this.onSelect,
    required this.onEdit,
    required this.onDuplicate,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onSelect,
      scale: 0.98,
      haptic: HapticStyle.select,
      child: GlassPanel(
        radius: AppTheme.rMd,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        border: selected
            ? Border.all(color: AppTheme.accent, width: 1.5)
            : null,
        child: Row(
          children: [
            Icon(
              selected ? Icons.check_circle_rounded : Icons.grid_view_rounded,
              color: selected ? AppTheme.accent : AppTheme.textMid,
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    def.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.textHi,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '${def.items.length} controls · ${def.columns}×${def.rows}',
                    style:
                        const TextStyle(color: AppTheme.textMid, fontSize: 12),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.edit_outlined,
                  size: 18, color: AppTheme.accent),
              tooltip: 'Edit',
              onPressed: onEdit,
            ),
            IconButton(
              icon: const Icon(Icons.copy_rounded,
                  size: 18, color: AppTheme.textMid),
              tooltip: S.of(context).duplicate,
              onPressed: onDuplicate,
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded,
                  size: 18, color: AppTheme.danger),
              tooltip: S.of(context).delete,
              onPressed: onDelete,
            ),
          ],
        ),
      ),
    );
  }
}

class _LayoutCard extends StatelessWidget {
  final RemoteLayout layout;
  final bool selected;
  final VoidCallback onTap;

  const _LayoutCard({
    required this.layout,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Pressable(
      scale: 0.97,
      haptic: HapticStyle.select,
      onTap: onTap,
      child: GlassPanel(
        radius: AppTheme.rLg,
        padding: const EdgeInsets.all(16),
        border: selected
            ? Border.all(color: AppTheme.accent, width: 1.6)
            : null,
        child: Row(
          children: [
            _LayoutThumb(layout: layout, selected: selected),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _label(S.of(context), layout),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textHi,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _desc(S.of(context), layout),
                    style: const TextStyle(
                        color: AppTheme.textMid, fontSize: 13, height: 1.3),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: selected ? AppTheme.accentGradient : null,
                border: selected
                    ? null
                    : Border.all(color: AppTheme.glassStroke, width: 2),
              ),
              child: selected
                  ? const Icon(Icons.check_rounded,
                      color: Colors.white, size: 18)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// A tiny schematic preview of each layout.
class _LayoutThumb extends StatelessWidget {
  final RemoteLayout layout;
  final bool selected;
  const _LayoutThumb({required this.layout, required this.selected});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 60,
      height: 84,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.rSm),
        color: Colors.black.withValues(alpha: 0.3),
        border: Border.all(color: AppTheme.glassStroke),
      ),
      child: CustomPaint(
        painter: _ThumbPainter(
          layout: layout,
          accent: selected ? AppTheme.accent : AppTheme.textMid,
        ),
      ),
    );
  }
}

class _ThumbPainter extends CustomPainter {
  final RemoteLayout layout;
  final Color accent;
  _ThumbPainter({required this.layout, required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final dot = Paint()..color = AppTheme.textLo;
    final hi = Paint()..color = accent;
    final w = size.width, h = size.height;

    void bar(double y, {int n = 4, Paint? p}) {
      final gap = w / (n + 1);
      for (var i = 1; i <= n; i++) {
        canvas.drawCircle(Offset(gap * i, y), 2.2, p ?? dot);
      }
    }

    void dpad(double cy, double r) {
      canvas.drawCircle(Offset(w / 2, cy), r, Paint()
        ..color = AppTheme.glassStroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5);
      canvas.drawCircle(Offset(w / 2, cy), r * 0.38, hi);
    }

    switch (layout) {
      case RemoteLayout.classic:
        // top row, centered dpad, and two side columns (VOL/CH)
        bar(h * 0.12);
        dpad(h * 0.45, w * 0.22);
        final side = Paint()
          ..color = accent.withValues(alpha: 0.5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5;
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(3, h * 0.72, w * 0.22, h * 0.24),
                const Radius.circular(3)),
            side);
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(w - w * 0.22 - 3, h * 0.72, w * 0.22, h * 0.24),
                const Radius.circular(3)),
            side);
        bar(h * 0.84, n: 1);
        break;
      case RemoteLayout.custom:
        // top row (3), centered dpad, left Home+Apps, right VOL pill
        bar(h * 0.12, n: 3);
        dpad(h * 0.45, w * 0.22);
        canvas.drawCircle(Offset(w * 0.18, h * 0.76), 3.0, hi);
        canvas.drawCircle(Offset(w * 0.18, h * 0.90), 3.0, hi);
        final vol = Paint()
          ..color = accent.withValues(alpha: 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6;
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(w - w * 0.24 - 3, h * 0.70, w * 0.24, h * 0.26),
                const Radius.circular(4)),
            vol);
        bar(h * 0.83, n: 1);
        break;
      case RemoteLayout.userCustom:
        final gridPaint = Paint()
          ..color = accent.withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2;
        for (var r = 0; r < 3; r++) {
          for (var c = 0; c < 2; c++) {
            canvas.drawRRect(
                RRect.fromRectAndRadius(
                    Rect.fromLTWH(
                      6 + c * (w * 0.42),
                      10 + r * (h * 0.25),
                      w * 0.34,
                      h * 0.18,
                    ),
                    const Radius.circular(3)),
                gridPaint);
          }
        }
        break;
    }
  }

  @override
  bool shouldRepaint(_ThumbPainter old) =>
      old.layout != layout || old.accent != accent;
}

String _label(S s, RemoteLayout l) => switch (l) {
      RemoteLayout.classic => s.layoutClassic,
      RemoteLayout.custom => s.layoutCustom,
      RemoteLayout.userCustom => s.layoutCreateYourOwn,
    };

String _desc(S s, RemoteLayout l) => switch (l) {
      RemoteLayout.classic => s.layoutClassicDesc,
      RemoteLayout.custom => s.layoutCustomDesc,
      RemoteLayout.userCustom => s.layoutCreateYourOwnDesc,
    };

/// Uppercase section header used between settings groups.
class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 12),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          color: AppTheme.textMid,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}

class _DiagnosticsSheet extends StatefulWidget {
  const _DiagnosticsSheet();

  @override
  State<_DiagnosticsSheet> createState() => _DiagnosticsSheetState();
}

class _DiagnosticsSheetState extends State<_DiagnosticsSheet> {
  Future<void> _probe(String usage) async {
    await Haptics.runDiagnosticTest(usage: usage);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final entries = DiagnosticLog.instance.entries.reversed.toList();
    final latencySummary = CommandLatencyTracker.instance.samples.isNotEmpty
        ? CommandLatencyTracker.instance.summary()
        : null;
    return Container(
      margin: const EdgeInsets.all(10),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.72,
      ),
      decoration: BoxDecoration(
        color: AppTheme.bg1,
        borderRadius: BorderRadius.circular(AppTheme.rXl),
        border: Border.all(color: AppTheme.glassStroke),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.bug_report_outlined, color: AppTheme.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Diagnostics (${entries.length})',
                  style: const TextStyle(
                    color: AppTheme.textHi,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: DiagnosticLog.instance.exportText()),
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Diagnostic logs copied to clipboard'),
                      backgroundColor: AppTheme.surface,
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
                child: const Text('Copy',
                    style: TextStyle(color: AppTheme.accent)),
              ),
              TextButton(
                onPressed: () {
                  DiagnosticLog.instance.clear();
                  setState(() {});
                },
                child: const Text('Clear',
                    style: TextStyle(color: AppTheme.textMid)),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, color: AppTheme.textMid),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          if (latencySummary != null) ...[
            const SizedBox(height: 4),
            Text(
              'Latency: $latencySummary',
              style: const TextStyle(
                color: AppTheme.success,
                fontSize: 11.5,
                fontFamily: 'monospace',
              ),
            ),
          ],
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            children: [
              ActionChip(
                label: const Text('PhysEmu', style: TextStyle(fontSize: 11)),
                onPressed: () => _probe('physical_emulation'),
              ),
              ActionChip(
                label: const Text('Touch', style: TextStyle(fontSize: 11)),
                onPressed: () => _probe('touch'),
              ),
              ActionChip(
                label: const Text('Media', style: TextStyle(fontSize: 11)),
                onPressed: () => _probe('media'),
              ),
              ActionChip(
                label: const Text('Default', style: TextStyle(fontSize: 11)),
                onPressed: () => _probe('default'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: entries.isEmpty
                ? const Center(
                    child: Text(
                      'No diagnostic events yet.\nUse buttons, voice, or text input first.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textMid, fontSize: 13),
                    ),
                  )
                : ListView.builder(
                    itemCount: entries.length,
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        entries[i],
                        style: const TextStyle(
                          color: AppTheme.textMid,
                          fontSize: 11.5,
                          fontFamily: 'monospace',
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
