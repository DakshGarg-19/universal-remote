import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../atv/atv_controller.dart';
import '../atv/diagnostics.dart';
import '../atv/key_codes.dart';
import '../atv/remote_client.dart';
import '../i18n/strings.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'widgets/aurora_background.dart';
import 'widgets/glass.dart';
import 'widgets/tv_apps_sheet.dart';
import 'widgets/user_custom_layout.dart';

class RemoteScreen extends StatefulWidget {
  const RemoteScreen({super.key});

  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends State<RemoteScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = context.read<AtvController>();
      if (!c.isConnected) c.connect();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final c = context.read<AtvController>();
      if (!c.isConnected && !c.busy) c.connect();
    }
  }

  void _openTextInput(AtvController c) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _TextInputSheet(c: c),
    );
  }

  void _openQuickAccess(AtvController c) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => TvAppsQuickAccessSheet(c: c),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Read once (no rebuild on every notify). The header rebuilds itself on
    // connection changes; the body rebuilds only when the layout changes.
    final c = context.read<AtvController>();
    final layoutKey = context.select<AtvController, (RemoteLayout, String?, int?)>(
      (x) => (x.layout, x.activeCustomLayoutId, x.activeCustomLayout?.updatedAt),
    );
    final layout = layoutKey.$1;
    return Scaffold(
      backgroundColor: AppTheme.bg0,
      body: AuroraBackground(
        child: SafeArea(
          child: Stack(
            children: [
              Column(
                children: [
                  _Header(c: c),
                  _AuthRejectedBanner(c: c),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 2, 18, 12),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 350),
                        transitionBuilder: (child, a) => FadeTransition(
                          opacity: a,
                          child: SlideTransition(
                            position: Tween(
                              begin: const Offset(0, 0.03),
                              end: Offset.zero,
                            ).animate(a),
                            child: child,
                          ),
                        ),
                        child: KeyedSubtree(
                          key: ValueKey(layoutKey),
                          child: _buildLayout(c, layout),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              // Listening overlay while voice is active.
              const _ListeningOverlay(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLayout(AtvController c, RemoteLayout layout) {
    switch (layout) {
      case RemoteLayout.classic:
        return _ClassicLayout(
          c: c,
          onTextInput: () => _openTextInput(c),
        );
      case RemoteLayout.custom:
        return _CustomLayout(
          c: c,
          onTextInput: () => _openTextInput(c),
          onQuickAccess: () => _openQuickAccess(c),
        );
      case RemoteLayout.userCustom:
        final def = c.activeCustomLayout;
        if (def != null) {
          return UserCustomLayoutView(
            layout: def,
            controller: c,
            onTextInput: () => _openTextInput(c),
            onQuickAccess: () => _openQuickAccess(c),
          );
        }
        return _CustomLayout(
          c: c,
          onTextInput: () => _openTextInput(c),
          onQuickAccess: () => _openQuickAccess(c),
        );
    }
  }
}

// ============================ Header ============================

class _Header extends StatelessWidget {
  final AtvController c;
  const _Header({required this.c});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    // Rebuild only on connection-state changes (and name, which is stable).
    final conn = context
        .select<AtvController, RemoteConnectionState>((x) => x.connection);
    final (color, label) = switch (conn) {
      RemoteConnectionState.connected => (AppTheme.success, s.connected),
      RemoteConnectionState.connecting => (AppTheme.warning, s.connecting),
      RemoteConnectionState.disconnected => (AppTheme.danger, s.disconnected),
    };
    final connected = conn == RemoteConnectionState.connected;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 12, 4),
      child: Row(
        children: [
          GlassIconButton(
            icon: DirIcons.chevronBack(context),
            size: 42,
            iconSize: 26,
            onTap: () => c.backToDiscovery(),
            tooltip: S.of(context).switchTv,
          ),
          const SizedBox(width: 10),
          Expanded(
            // Tapping the name opens a quick switcher across saved TVs.
            child: InkWell(
              borderRadius: BorderRadius.circular(AppTheme.rSm),
              onTap: () => _openTvSwitcher(context, c),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          c.tvName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textHi,
                          ),
                        ),
                      ),
                      if (c.pairedTvs.length > 1) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.expand_more_rounded,
                            size: 22, color: AppTheme.textMid),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      _PulsingDot(color: color),
                      const SizedBox(width: 7),
                      Text(label, style: TextStyle(color: color, fontSize: 13)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (!connected)
            GlassIconButton(
              icon: Icons.refresh_rounded,
              size: 42,
              iconSize: 20,
              onTap: () => c.connect(),
            ),
          const SizedBox(width: 6),
          GlassIconButton(
            icon: Icons.settings_rounded,
            size: 42,
            iconSize: 20,
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              );
            },
            tooltip: S.of(context).settings,
          ),
          const SizedBox(width: 6),
          _MenuButton(c: c),
        ],
      ),
    );
  }
}

class _MenuButton extends StatelessWidget {
  final AtvController c;
  const _MenuButton({required this.c});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert_rounded, color: AppTheme.textHi),
      color: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.rSm),
      ),
      onSelected: (v) async {
        if (v == 'switch') {
          Haptics.tap();
          c.backToDiscovery();
        } else if (v == 'forget') {
          Haptics.heavy();
          final ok = await _confirmUnpair(context, c.tvName);
          if (ok) c.forget();
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'switch',
          child: Row(children: [
            const Icon(Icons.swap_horiz_rounded,
                size: 18, color: AppTheme.textHi),
            const SizedBox(width: 10),
            Text(s.switchTv, style: const TextStyle(color: AppTheme.textHi)),
          ]),
        ),
        PopupMenuItem(
          value: 'forget',
          child: Row(children: [
            const Icon(Icons.link_off_rounded, size: 18, color: AppTheme.danger),
            const SizedBox(width: 10),
            Text(s.unpairTv, style: const TextStyle(color: AppTheme.danger)),
          ]),
        ),
      ],
    );
  }

  Future<bool> _confirmUnpair(BuildContext context, String name) async {
    final s = S.of(context);
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.rMd),
        ),
        title: Text(s.unpairConfirmTitle,
            style: const TextStyle(color: AppTheme.textHi)),
        content: Text(
          s.unpairConfirmBody(name),
          style: const TextStyle(color: AppTheme.textMid),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            style: TextButton.styleFrom(foregroundColor: AppTheme.textMid),
            child: Text(s.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppTheme.danger),
            child: Text(s.unpair),
          ),
        ],
      ),
    );
    return result ?? false;
  }
}

/// Opens the quick TV switcher: a bottom sheet of all saved TVs. Tapping one
/// switches to it; each row can be renamed. Also offers "add another TV".
void _openTvSwitcher(BuildContext context, AtvController c) {
  Haptics.tap();
  showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    // Dim the remote behind so the floating sheet reads as a distinct surface.
    barrierColor: Colors.black.withValues(alpha: 0.6),
    builder: (_) => _TvSwitcherSheet(c: c),
  );
}

class _TvSwitcherSheet extends StatelessWidget {
  final AtvController c;
  const _TvSwitcherSheet({required this.c});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final active = c.activeTv;
    return SafeArea(
      child: Padding(
        // Float the sheet as a card inset from the screen edges so it reads as
        // a distinct surface and doesn't visually merge with the remote behind.
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: GlassPanel(
          radius: AppTheme.rLg,
          // Opaque surface so the remote behind doesn't bleed through the sheet.
          tint: AppTheme.bg1,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: AppTheme.glassStroke,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 8),
                child: Text(s.switchTv,
                    style: const TextStyle(
                        color: AppTheme.textHi,
                        fontSize: 17,
                        fontWeight: FontWeight.w700)),
              ),
            ),
            ...c.pairedTvs.map((tv) {
              final isActive = active != null &&
                  tv.host == active.host &&
                  tv.protocol == active.protocol;
              return _TvSwitchRow(
                name: tv.name,
                subtitle: tv.protocol.label,
                active: isActive,
                onTap: () {
                  Navigator.pop(context);
                  if (!isActive) c.openSaved(tv);
                },
                onRename: () async {
                  final newName =
                      await _promptRename(context, tv.name);
                  if (newName != null) await c.rename(newName, tv);
                },
              );
            }),
            const SizedBox(height: 6),
            Pressable(
              onTap: () {
                Navigator.pop(context);
                c.backToDiscovery();
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppTheme.rMd),
                  border: Border.all(color: AppTheme.glassStroke),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.add_rounded,
                        size: 20, color: AppTheme.accent),
                    const SizedBox(width: 8),
                    Text(s.addAnotherTv,
                        style: const TextStyle(
                            color: AppTheme.accent,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
          ],
          ),
        ),
      ),
    );
  }
}

class _TvSwitchRow extends StatelessWidget {
  final String name;
  final String subtitle;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onRename;
  const _TvSwitchRow({
    required this.name,
    required this.subtitle,
    required this.active,
    required this.onTap,
    required this.onRename,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Pressable(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTheme.rMd),
            color: active
                ? AppTheme.accent.withValues(alpha: 0.14)
                : AppTheme.surface,
            border: Border.all(
              color: active ? AppTheme.accent : AppTheme.glassStroke,
              width: active ? 1.4 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(active ? Icons.tv_rounded : Icons.tv_outlined,
                  color: active ? AppTheme.accent : AppTheme.textMid),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: AppTheme.textHi,
                            fontSize: 15,
                            fontWeight: FontWeight.w600)),
                    Text(subtitle,
                        style: const TextStyle(
                            color: AppTheme.textMid, fontSize: 12)),
                  ],
                ),
              ),
              if (active)
                const Padding(
                  padding: EdgeInsets.only(right: 4),
                  child: Icon(Icons.check_circle_rounded,
                      size: 18, color: AppTheme.accent),
                ),
              IconButton(
                icon: const Icon(Icons.edit_outlined,
                    size: 18, color: AppTheme.textMid),
                onPressed: onRename,
                tooltip: S.of(context).rename,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Prompts for a new TV name; returns the trimmed value or null if cancelled.
Future<String?> _promptRename(BuildContext context, String current) {
  final s = S.of(context);
  final controller = TextEditingController(text: current);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.rMd),
      ),
      title: Text(s.rename, style: const TextStyle(color: AppTheme.textHi)),
      content: TextField(
        controller: controller,
        autofocus: true,
        style: const TextStyle(color: AppTheme.textHi),
        maxLength: 40,
        decoration: InputDecoration(
          hintText: s.tvNameHint,
          hintStyle: const TextStyle(color: AppTheme.textLo),
          counterText: '',
        ),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          style: TextButton.styleFrom(foregroundColor: AppTheme.textMid),
          child: Text(s.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, controller.text),
          style: TextButton.styleFrom(foregroundColor: AppTheme.accent),
          child: Text(s.save),
        ),
      ],
    ),
    // Release the field controller once the dialog is gone.
  ).whenComplete(controller.dispose);
}

class _PulsingDot extends StatefulWidget {
  final Color color;
  const _PulsingDot({required this.color});

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: widget.color,
            boxShadow: [
              BoxShadow(
                color: widget.color.withValues(alpha: 0.3 + _c.value * 0.5),
                blurRadius: 8,
                spreadRadius: _c.value * 2,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AuthRejectedBanner extends StatelessWidget {
  final AtvController c;
  const _AuthRejectedBanner({required this.c});

  @override
  Widget build(BuildContext context) {
    final rejected =
        context.select<AtvController, bool>((x) => x.authRejected);
    if (!rejected) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: GlassPanel(
        radius: AppTheme.rMd,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        tint: AppTheme.warning.withValues(alpha: 0.14),
        border: Border.all(color: AppTheme.warning.withValues(alpha: 0.45)),
        child: Row(
          children: [
            const Icon(Icons.key_off_rounded,
                color: AppTheme.warning, size: 20),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'TV rejected saved pairing. Re-pair to reconnect.',
                style: TextStyle(color: AppTheme.textHi, fontSize: 13),
              ),
            ),
            TextButton(
              onPressed: () {
                Haptics.confirm();
                c.repairActiveTv();
              },
              child: const Text(
                'Re-pair',
                style: TextStyle(
                  color: AppTheme.accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ====================== Unified Text Input sheet ======================

class _TextInputSheet extends StatefulWidget {
  final AtvController c;
  const _TextInputSheet({required this.c});

  @override
  State<_TextInputSheet> createState() => _TextInputSheetState();
}

class _TextInputSheetState extends State<_TextInputSheet> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    final initial = widget.c.textInputValue.isNotEmpty
        ? widget.c.textInputValue
        : (widget.c.imeStatus?.value ?? '');
    if (initial.isNotEmpty && widget.c.textInputValue.isEmpty) {
      widget.c.textInputValue = initial;
    }
    _controller = TextEditingController(text: initial);
    _controller.selection = TextSelection.collapsed(offset: initial.length);
    widget.c.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.c.removeListener(_onControllerChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final authText = widget.c.textInputValue;
    if (authText != _controller.text) {
      _controller.value = TextEditingValue(
        text: authText,
        selection: TextSelection.collapsed(offset: authText.length),
      );
      setState(() {});
    }
  }

  void _onChanged(String value) {
    widget.c.updateTextInput(value);
    setState(() {});
  }

  void _backspaceAtCursor() {
    Haptics.tap();
    final cur = _controller.text;
    if (cur.isEmpty) {
      widget.c.backspace();
      return;
    }
    final sel = _controller.selection;
    int start = sel.isValid ? sel.start : cur.length;
    int end = sel.isValid ? sel.end : cur.length;
    if (start == end) {
      if (start == 0) {
        widget.c.backspace();
        return;
      }
      // Step back safely by UTF-16 code unit / surrogate pair.
      final before = cur.substring(0, start).characters.skipLast(1).toString();
      final next = '$before${cur.substring(end)}';
      _controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: before.length),
      );
      _onChanged(next);
    } else {
      final s = start < end ? start : end;
      final e = start < end ? end : start;
      final next = cur.replaceRange(s, e, '');
      _controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: s),
      );
      _onChanged(next);
    }
  }

  Future<void> _toggleSheetDictation() async {
    Haptics.confirm();
    if (widget.c.voiceMode == VoiceMode.phoneDictation) {
      await widget.c.finishPhoneDictation();
      return;
    }
    final ok = await widget.c.startPhoneDictation();
    if (!mounted) return;
    if (!ok && widget.c.lastError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(widget.c.lastError!),
          backgroundColor: AppTheme.danger.withValues(alpha: 0.92),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final ime = context
        .select<AtvController, RemoteTextFieldStatus?>((c) => c.imeStatus);
    final connected = context.select<AtvController, bool>((c) => c.isConnected);
    final voiceMode =
        context.select<AtvController, VoiceMode>((c) => c.voiceMode);
    final partial =
        context.select<AtvController, String>((c) => c.dictationPartial);
    final replaceMode =
        context.select<AtvController, bool>((c) => c.dictationReplaceMode);
    final dictating = voiceMode == VoiceMode.phoneDictation;

    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: GlassPanel(
        radius: AppTheme.rLg,
        tint: AppTheme.bg1,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: AppTheme.glassStroke,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      ime != null && ime.label.isNotEmpty
                          ? ime.label
                          : S.of(context).typeOnTv,
                      style: const TextStyle(
                        color: AppTheme.textHi,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: (!connected
                              ? AppTheme.danger
                              : (ime != null
                                  ? AppTheme.success
                                  : AppTheme.accent2))
                          .withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      !connected
                          ? 'Disconnected'
                          : (ime != null ? 'TV IME synced' : 'Direct key input'),
                      style: TextStyle(
                        color: !connected
                            ? AppTheme.danger
                            : (ime != null
                                ? AppTheme.success
                                : AppTheme.textMid),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _controller,
                autofocus: true,
                keyboardType: TextInputType.text,
                style: const TextStyle(color: AppTheme.textHi),
                onChanged: _onChanged,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) async {
                  Haptics.confirm();
                  await widget.c.submitTextInput();
                  if (context.mounted) Navigator.pop(context);
                },
                decoration: InputDecoration(
                  hintText: S.of(context).searchOrType,
                  hintStyle: const TextStyle(color: AppTheme.textLo),
                  filled: true,
                  fillColor: Colors.black.withValues(alpha: 0.25),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_controller.text.isNotEmpty)
                        IconButton(
                          icon: const Icon(Icons.close_rounded,
                              color: AppTheme.textMid, size: 18),
                          tooltip: 'Clear',
                          onPressed: () {
                            Haptics.tap();
                            _controller.clear();
                            widget.c.clearTextInput();
                            setState(() {});
                          },
                        ),
                      IconButton(
                        icon: const Icon(Icons.backspace_outlined,
                            color: AppTheme.textMid),
                        tooltip: 'Backspace',
                        onPressed: _backspaceAtCursor,
                      ),
                    ],
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTheme.rSm),
                    borderSide: const BorderSide(color: AppTheme.glassStroke),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTheme.rSm),
                    borderSide:
                        const BorderSide(color: AppTheme.accent, width: 1.5),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: connected ? _toggleSheetDictation : null,
                    style: OutlinedButton.styleFrom(
                      foregroundColor:
                          dictating ? AppTheme.accent : AppTheme.textHi,
                      side: BorderSide(
                        color: dictating ? AppTheme.accent : AppTheme.glassStroke,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTheme.rSm),
                      ),
                    ),
                    icon: Icon(
                      dictating ? Icons.stop_rounded : Icons.mic_none_rounded,
                      size: 18,
                    ),
                    label: Text(dictating ? 'Finish Dictation' : 'Dictate Text'),
                  ),
                  const SizedBox(width: 8),
                  if (_controller.text.isNotEmpty)
                    ChoiceChip(
                      label: Text(replaceMode ? 'Replace' : 'Append'),
                      selected: replaceMode,
                      onSelected: (v) {
                        Haptics.select();
                        widget.c.setDictationReplaceMode(v);
                      },
                    ),
                ],
              ),
              if (dictating && partial.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'Hearing: "$partial"',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppTheme.accent, fontSize: 12),
                ),
              ],
              const SizedBox(height: 12),
              GradientButton(
                label: S.of(context).done,
                icon: Icons.check_rounded,
                onTap: () async {
                  await widget.c.submitTextInput();
                  if (context.mounted) Navigator.pop(context);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dual-mode microphone button:
/// - Tap: Mode A (Native Android TV voice assistant streaming). Tap again to stop.
/// - Press & hold: Mode B (Phone on-device speech dictation into focused TV field).
class _MicButton extends StatefulWidget {
  final AtvController c;
  final double size;
  final VoidCallback? onTextInputFallback;
  const _MicButton({
    required this.c,
    required this.size,
    this.onTextInputFallback,
  });

  @override
  State<_MicButton> createState() => _MicButtonState();
}

class _MicButtonState extends State<_MicButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  Timer? _holdTimer;
  bool _pointerActive = false;
  bool _holdTriggered = false;

  @override
  void dispose() {
    _holdTimer?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  void _syncPulse(VoiceMode mode) {
    final active = mode != VoiceMode.idle;
    if (active && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!active && _pulse.isAnimating) {
      _pulse
        ..stop()
        ..reset();
    }
  }

  Future<void> _onTap() async {
    final wasActive = widget.c.voiceMode == VoiceMode.nativeTv ||
        widget.c.voiceMode == VoiceMode.passiveTv;
    final ok = await widget.c.toggleNativeVoice();
    if (!mounted) return;
    if (!wasActive && !ok && widget.c.lastError != null) {
      _showVoiceError(widget.c.lastError!, showTextFallback: true);
    }
  }

  Future<void> _startHold() async {
    final ok = await widget.c.startHoldVoice();
    if (!mounted) return;
    if (!ok && widget.c.lastError != null) {
      _showVoiceError(widget.c.lastError!, showTextFallback: true);
    }
  }

  void _handlePointerDown(PointerDownEvent _) {
    _holdTimer?.cancel();
    _pointerActive = true;
    _holdTriggered = false;
    Haptics.confirm();
    _holdTimer = Timer(const Duration(milliseconds: 180), () {
      if (!_pointerActive) return;
      _holdTriggered = true;
      _startHold();
    });
  }

  Future<void> _handlePointerUp(PointerUpEvent _) async {
    if (!_pointerActive) return;
    _pointerActive = false;
    _holdTimer?.cancel();
    _holdTimer = null;
    if (_holdTriggered) {
      _holdTriggered = false;
      await widget.c.endHoldVoice();
    } else {
      await _onTap();
    }
  }

  Future<void> _handlePointerCancel(PointerCancelEvent _) async {
    if (!_pointerActive) return;
    _pointerActive = false;
    _holdTimer?.cancel();
    _holdTimer = null;
    if (_holdTriggered) {
      _holdTriggered = false;
      await widget.c.cancelHoldVoice();
    }
  }

  void _showVoiceError(String message, {required bool showTextFallback}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppTheme.danger.withValues(alpha: 0.92),
        behavior: SnackBarBehavior.floating,
        action: showTextFallback && widget.onTextInputFallback != null
            ? SnackBarAction(
                label: S.of(context).textInput,
                textColor: Colors.white,
                onPressed: widget.onTextInputFallback!,
              )
            : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.rSm),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final mode = context.select<AtvController, VoiceMode>((c) => c.voiceMode);
    _syncPulse(mode);
    final active = mode != VoiceMode.idle;
    final isHold = mode == VoiceMode.activeHold;
    final isPassive = mode == VoiceMode.passiveTv;
    return Semantics(
      button: true,
      label: S.of(context).mic,
      hint: active
          ? (isHold
              ? 'Streaming voice to TV — release to send'
              : 'Tap to stop TV voice search')
          : 'Hold to speak to TV, or tap to start TV voice search',
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _handlePointerDown,
        onPointerUp: _handlePointerUp,
        onPointerCancel: _handlePointerCancel,
        child: AnimatedBuilder(
          animation: _pulse,
          builder: (context, _) {
            final glow = !active
                ? AppTheme.accent2
                : (isHold || isPassive ? AppTheme.accent : AppTheme.danger);
            final pulse = active ? (0.45 + _pulse.value * 0.5) : 0.35;
            return Container(
              width: s,
              height: s,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: !active
                    ? const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0x1AFFFFFF), Color(0x0DFFFFFF)],
                      )
                    : LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: isHold
                            ? const [Color(0xFF5B8CFF), Color(0xFF3DD68C)]
                            : const [Color(0xFFFF5C73), Color(0xFFFF8A5C)],
                      ),
                border: Border.all(color: AppTheme.glassStroke, width: 1),
                boxShadow: [
                  BoxShadow(
                    color: glow.withValues(alpha: pulse),
                    blurRadius: active ? 24 : 16,
                    spreadRadius: active ? _pulse.value * 3 : -2,
                  ),
                ],
              ),
              child: Icon(
                active ? Icons.mic_rounded : Icons.mic_none_rounded,
                size: s * 0.45,
                color: active ? Colors.white : AppTheme.textHi,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Bottom overlay shown while passive TV voice, active hold-to-speak, tap TV
/// voice, or phone dictation is active.
class _ListeningOverlay extends StatelessWidget {
  const _ListeningOverlay();

  @override
  Widget build(BuildContext context) {
    final mode = context.select<AtvController, VoiceMode>((c) => c.voiceMode);
    final status =
        context.select<AtvController, String>((c) => c.voiceStatusLabel);
    final partial =
        context.select<AtvController, String>((c) => c.dictationPartial);
    final c = context.read<AtvController>();

    final active = mode != VoiceMode.idle;
    final isHold = mode == VoiceMode.activeHold;
    final isPassive = mode == VoiceMode.passiveTv;
    final isDictation = mode == VoiceMode.phoneDictation;
    final tint = isDictation
        ? AppTheme.accent2.withValues(alpha: 0.2)
        : (isHold || isPassive
            ? AppTheme.accent.withValues(alpha: 0.2)
            : AppTheme.danger.withValues(alpha: 0.16));

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: !active
          ? const SizedBox.shrink()
          : Align(
              key: ValueKey(mode),
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                child: GlassPanel(
                  radius: AppTheme.rXl,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  tint: tint,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const _Waveform(),
                      const SizedBox(width: 14),
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              status.isNotEmpty
                                  ? status
                                  : (isDictation
                                      ? 'Dictating (on-device)…'
                                      : S.of(context).listening),
                              style: const TextStyle(
                                color: AppTheme.textHi,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              isDictation
                                  ? (partial.isNotEmpty
                                      ? '"$partial"'
                                      : 'Speak to insert into text box')
                                  : (isHold
                                      ? 'Streaming audio — release mic when done'
                                      : 'Streaming audio to TV — tap Stop to end'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.textMid,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!isHold) ...[
                        const SizedBox(width: 12),
                        TextButton(
                          onPressed: () {
                            Haptics.tap();
                            c.stopVoice();
                          },
                          child: const Text(
                            'Stop',
                            style: TextStyle(
                              color: AppTheme.textHi,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _Waveform extends StatefulWidget {
  const _Waveform();

  @override
  State<_Waveform> createState() => _WaveformState();
}

class _WaveformState extends State<_Waveform>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 34,
      height: 24,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List.generate(5, (i) {
              final phase = (_c.value + i / 5) % 1.0;
              final h = 6 + (18 * (0.5 + 0.5 * _sin(phase)));
              return Container(
                width: 4,
                height: h,
                decoration: BoxDecoration(
                  color: AppTheme.danger,
                  borderRadius: BorderRadius.circular(2),
                ),
              );
            }),
          );
        },
      ),
    );
  }

  double _sin(double t) {
    // cheap sine approximation via the standard lib
    return math.sin(t * 2 * math.pi);
  }
}

void _dispatchKey(AtvController c, int keyCode) {
  CommandLatencyTracker.instance.markUiPress(keyCode);
  c.sendKey(keyCode);
}

/// Classic TV-remote layout:
/// - top utility row (power / guide / input / home — 3D button removed)
/// - large circular D-pad with OK center and arrows, plus corner keys
///   (info / back / tv settings — sliders icon removed)
/// - vertical Volume and Channel rocker columns on the left/right, with
///   mute / unified Text Input / mic stacked in the middle.
class _ClassicLayout extends StatelessWidget {
  final AtvController c;
  final VoidCallback onTextInput;
  const _ClassicLayout({
    required this.c,
    required this.onTextInput,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Column(
      children: [
        // --- Top utility row: Power · Guide · Input · Home ---
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            GlassIconButton(
              icon: Icons.power_settings_new_rounded,
              size: 52,
              glowColor: AppTheme.danger,
              iconColor: AppTheme.danger,
              haptic: HapticStyle.power,
              onTap: () => _dispatchKey(c, KeyCode.power),
              tooltip: s.power,
            ),
            GlassIconButton(
              icon: Icons.menu_book_rounded,
              size: 52,
              triggerOnDown: true,
              onTap: () => _dispatchKey(c, KeyCode.guide),
              tooltip: s.guide,
            ),
            GlassIconButton(
              icon: Icons.input_rounded,
              size: 52,
              triggerOnDown: true,
              onTap: () => _dispatchKey(c, KeyCode.input),
              tooltip: s.input,
            ),
            GlassIconButton(
              icon: Icons.home_rounded,
              size: 52,
              glowColor: AppTheme.accent,
              haptic: HapticStyle.confirm,
              triggerOnDown: true,
              onTap: () => _dispatchKey(c, KeyCode.home),
              tooltip: s.home,
            ),
          ],
        ),
        const SizedBox(height: 18),
        // --- Circular D-pad with corner keys ---
        Expanded(
          child: Center(
            child: _ClassicDpad(c: c),
          ),
        ),
        const SizedBox(height: 14),
        // --- Narrow side VOL / CH columns; center Mute · Text Input · Mic ---
        SizedBox(
          height: 184,
          child: Row(
            children: [
              // Left VOL column — narrow vertical pill.
              SizedBox(
                width: 62,
                child: _VRocker(
                  icon: Icons.volume_up_rounded,
                  label: s.volShort,
                  onUp: () => _dispatchKey(c, KeyCode.volumeUp),
                  onDown: () => _dispatchKey(c, KeyCode.volumeDown),
                ),
              ),
              // Center column: Mute · Text Input · Mic.
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    GlassIconButton(
                      icon: Icons.volume_off_rounded,
                      size: 52,
                      triggerOnDown: true,
                      onTap: () => _dispatchKey(c, KeyCode.volumeMute),
                      tooltip: s.mute,
                    ),
                    GlassIconButton(
                      icon: Icons.keyboard_rounded,
                      size: 52,
                      onTap: onTextInput,
                      tooltip: s.textInput,
                    ),
                    _MicButton(
                      c: c,
                      size: 52,
                      onTextInputFallback: onTextInput,
                    ),
                  ],
                ),
              ),
              // Right CH column.
              SizedBox(
                width: 62,
                child: _VRocker(
                  icon: Icons.live_tv_rounded,
                  label: s.chShort,
                  onUp: () => _dispatchKey(c, KeyCode.channelUp),
                  onDown: () => _dispatchKey(c, KeyCode.channelDown),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Right-handed ergonomic Custom preset based on Classic:
/// - top utility row (power / guide / input)
/// - preserved circular D-pad with OK center and working corner keys
/// - lower left: Home + TV Apps Quick Access (thumb reachable)
/// - lower center: Mute · unified Text Input · Mic
/// - lower right: vertical VOL pill rocker (primary right-thumb volume)
class _CustomLayout extends StatelessWidget {
  final AtvController c;
  final VoidCallback onTextInput;
  final VoidCallback onQuickAccess;
  const _CustomLayout({
    required this.c,
    required this.onTextInput,
    required this.onQuickAccess,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Column(
      children: [
        // --- Top utility row: Power · Guide · Input ---
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            GlassIconButton(
              icon: Icons.power_settings_new_rounded,
              size: 52,
              glowColor: AppTheme.danger,
              iconColor: AppTheme.danger,
              haptic: HapticStyle.power,
              onTap: () => _dispatchKey(c, KeyCode.power),
              tooltip: s.power,
            ),
            GlassIconButton(
              icon: Icons.menu_book_rounded,
              size: 52,
              triggerOnDown: true,
              onTap: () => _dispatchKey(c, KeyCode.guide),
              tooltip: s.guide,
            ),
            GlassIconButton(
              icon: Icons.input_rounded,
              size: 52,
              triggerOnDown: true,
              onTap: () => _dispatchKey(c, KeyCode.input),
              tooltip: s.input,
            ),
          ],
        ),
        const SizedBox(height: 18),
        // --- Circular D-pad (preserved without redesign) ---
        Expanded(
          child: Center(
            child: _ClassicDpad(c: c),
          ),
        ),
        const SizedBox(height: 14),
        // --- Left: Home & Quick Access; Center: Mute / Text Input / Mic; Right: VOL ---
        SizedBox(
          height: 184,
          child: Row(
            children: [
              SizedBox(
                width: 62,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    GlassIconButton(
                      icon: Icons.home_rounded,
                      size: 58,
                      glowColor: AppTheme.accent,
                      haptic: HapticStyle.confirm,
                      triggerOnDown: true,
                      onTap: () => _dispatchKey(c, KeyCode.home),
                      tooltip: s.home,
                    ),
                    GlassIconButton(
                      icon: Icons.apps_rounded,
                      size: 58,
                      glowColor: AppTheme.accent2,
                      onTap: onQuickAccess,
                      tooltip: s.quickAccess,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    GlassIconButton(
                      icon: Icons.volume_off_rounded,
                      size: 52,
                      triggerOnDown: true,
                      onTap: () => _dispatchKey(c, KeyCode.volumeMute),
                      tooltip: s.mute,
                    ),
                    GlassIconButton(
                      icon: Icons.keyboard_rounded,
                      size: 52,
                      onTap: onTextInput,
                      tooltip: s.textInput,
                    ),
                    _MicButton(
                      c: c,
                      size: 52,
                      onTextInputFallback: onTextInput,
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 62,
                child: _VRocker(
                  icon: Icons.volume_up_rounded,
                  label: s.volShort,
                  onUp: () => _dispatchKey(c, KeyCode.volumeUp),
                  onDown: () => _dispatchKey(c, KeyCode.volumeDown),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Circular D-pad: outer glass ring, arrows at N/E/S/W, OK in the center, and
/// working corner keys (info / back / tv settings — dead sliders removed).
class _ClassicDpad extends StatelessWidget {
  final AtvController c;
  const _ClassicDpad({required this.c});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320, maxHeight: 320),
      child: AspectRatio(
        aspectRatio: 1,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Working corner keys: top-right = Info, bot-left = Back, bot-right = TV Settings.
            Align(
              alignment: const Alignment(0.95, -0.95),
              child: _corner(Icons.info_outline_rounded, s.info,
                  () => _dispatchKey(c, KeyCode.info)),
            ),
            Align(
              alignment: const Alignment(-0.95, 0.95),
              child: _corner(
                DirIcons.back(context),
                s.back,
                () => _dispatchKey(c, KeyCode.back),
                haptic: HapticStyle.confirm,
              ),
            ),
            Align(
              alignment: const Alignment(0.95, 0.95),
              child: _corner(Icons.settings_rounded, s.settings,
                  () => _dispatchKey(c, KeyCode.settings)),
            ),
            // Outer ring (slightly inset so corner keys sit at the edges)
            Padding(
              padding: const EdgeInsets.all(34),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  GlassPanel(
                    radius: 999,
                    padding: EdgeInsets.zero,
                    child: const SizedBox.expand(),
                  ),
                  Align(
                    alignment: Alignment.topCenter,
                    child: _arrow(context, Icons.keyboard_arrow_up_rounded,
                        s.up, () => _dispatchKey(c, KeyCode.dpadUp)),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: _arrow(context, Icons.keyboard_arrow_down_rounded,
                        s.down, () => _dispatchKey(c, KeyCode.dpadDown)),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _arrow(context, Icons.keyboard_arrow_left_rounded,
                        s.left, () => _dispatchKey(c, KeyCode.dpadLeft)),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: _arrow(context, Icons.keyboard_arrow_right_rounded,
                        s.right, () => _dispatchKey(c, KeyCode.dpadRight)),
                  ),
                  Semantics(
                    button: true,
                    label: s.ok,
                    onTap: () => _dispatchKey(c, KeyCode.dpadCenter),
                    excludeSemantics: true,
                    child: Pressable(
                      scale: 0.88,
                      haptic: HapticStyle.confirm,
                      triggerOnDown: true,
                      glow: AppTheme.accent,
                      onTap: () => _dispatchKey(c, KeyCode.dpadCenter),
                      child: Container(
                        width: 80,
                        height: 80,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: AppTheme.accentGradient,
                          boxShadow:
                              AppTheme.glow(AppTheme.accent, strength: 0.5),
                        ),
                        alignment: Alignment.center,
                        child: const Text('OK',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 18,
                              letterSpacing: 1,
                            )),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _corner(
    IconData icon,
    String label,
    VoidCallback onTap, {
    HapticStyle haptic = HapticStyle.tap,
  }) {
    return GlassIconButton(
      icon: icon,
      size: 48,
      iconSize: 22,
      haptic: haptic,
      triggerOnDown: true,
      onTap: onTap,
      tooltip: label,
    );
  }

  Widget _arrow(BuildContext context, IconData icon, String label,
      VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: SizedBox(
        width: 64,
        height: 64,
        child: HoldRepeat(
          onTrigger: onTap,
          initialDelay: const Duration(milliseconds: 500),
          interval: const Duration(milliseconds: 180),
          child: Center(child: Icon(icon, size: 34, color: AppTheme.textHi)),
        ),
      ),
    );
  }
}

/// Vertical rocker: + on top, label in the middle, − on the bottom. Both ends
/// repeat on long-press. Used for the Volume and Channel side columns.
class _VRocker extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onUp;
  final VoidCallback onDown;
  const _VRocker({
    required this.icon,
    required this.label,
    required this.onUp,
    required this.onDown,
  });

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      radius: AppTheme.rXl,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          Expanded(
            child: HoldRepeat(
              onTrigger: onUp,
              child: const Center(
                child: Icon(Icons.add_rounded,
                    color: AppTheme.textHi, size: 28),
              ),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: AppTheme.textMid),
              Text(label,
                  style: const TextStyle(
                      color: AppTheme.textMid,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1)),
            ],
          ),
          Expanded(
            child: HoldRepeat(
              onTrigger: onDown,
              child: const Center(
                child: Icon(Icons.remove_rounded,
                    color: AppTheme.textHi, size: 28),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
