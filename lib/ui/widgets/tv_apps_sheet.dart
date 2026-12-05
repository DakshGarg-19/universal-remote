import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../atv/atv_controller.dart';
import '../../i18n/strings.dart';
import '../layout_models.dart';
import '../theme.dart';
import 'glass.dart';

/// Compact bottom sheet for launching streaming applications on the connected
/// TV via Android TV Remote v2 `RemoteAppLinkLaunchRequest`. Never opens apps
/// on the phone.
class TvAppsQuickAccessSheet extends StatefulWidget {
  final AtvController c;
  const TvAppsQuickAccessSheet({super.key, required this.c});

  @override
  State<TvAppsQuickAccessSheet> createState() => _TvAppsQuickAccessSheetState();
}

class _TvAppsQuickAccessSheetState extends State<TvAppsQuickAccessSheet> {
  String? _launchingId;
  bool _editing = false;

  Future<void> _launch(TvAppShortcut app) async {
    if (_launchingId != null) return;
    setState(() => _launchingId = app.id);
    final ok = await widget.c.launchTvApp(app);
    if (!mounted) return;
    setState(() => _launchingId = null);

    final messenger = ScaffoldMessenger.of(context);
    if (ok) {
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Opening ${app.name} on ${widget.c.tvName}…'),
          backgroundColor: AppTheme.surface,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.rSm),
          ),
        ),
      );
    } else {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            widget.c.lastError ?? 'Could not launch ${app.name} on TV.',
          ),
          backgroundColor: AppTheme.danger.withValues(alpha: 0.92),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.rSm),
          ),
        ),
      );
    }
  }

  Future<void> _editShortcut(TvAppShortcut app) async {
    final uriCtrl = TextEditingController(text: app.uri);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.rMd),
        ),
        title: Text(
          'Edit ${app.name} Link',
          style: const TextStyle(color: AppTheme.textHi, fontSize: 17),
        ),
        content: TextField(
          controller: uriCtrl,
          autofocus: true,
          style: const TextStyle(color: AppTheme.textHi, fontSize: 14),
          decoration: InputDecoration(
            hintText: 'https://...',
            hintStyle: const TextStyle(color: AppTheme.textLo),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppTheme.rSm),
              borderSide: const BorderSide(color: AppTheme.glassStroke),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppTheme.rSm),
              borderSide: const BorderSide(color: AppTheme.accent),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(S.of(context).cancel,
                style: const TextStyle(color: AppTheme.textMid)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, uriCtrl.text.trim()),
            child: Text(S.of(context).save,
                style: const TextStyle(
                    color: AppTheme.accent, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    uriCtrl.dispose();
    if (updated == null || updated.isEmpty) return;
    if (!RemoteCommandAction.hasSafeAppScheme(updated)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
              'Link must use https://, http://, vnd.youtube://, or netflix://'),
          backgroundColor: AppTheme.danger.withValues(alpha: 0.92),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final next = widget.c.appShortcuts
        .map((s) => s.id == app.id ? s.copyWith(uri: updated) : s)
        .toList();
    await widget.c.saveAppShortcuts(next);
  }

  @override
  Widget build(BuildContext context) {
    final shortcuts =
        context.select<AtvController, List<TvAppShortcut>>((c) => c.appShortcuts);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: GlassPanel(
          radius: AppTheme.rLg,
          tint: AppTheme.bg1,
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: AppTheme.glassStroke,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          S.of(context).tvApps,
                          style: const TextStyle(
                            color: AppTheme.textHi,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'Launches on ${widget.c.tvName}',
                          style: const TextStyle(
                              color: AppTheme.textMid, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  if (_editing)
                    TextButton(
                      onPressed: () =>
                          widget.c.saveAppShortcuts(TvAppShortcut.defaults),
                      child: const Text(
                        'Reset',
                        style: TextStyle(color: AppTheme.textMid, fontSize: 12),
                      ),
                    ),
                  IconButton(
                    icon: Icon(
                      _editing ? Icons.check_rounded : Icons.edit_outlined,
                      size: 20,
                      color: _editing ? AppTheme.accent : AppTheme.textMid,
                    ),
                    tooltip: _editing ? S.of(context).done : 'Edit links',
                    onPressed: () {
                      Haptics.select();
                      setState(() => _editing = !_editing);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 2.25,
                ),
                itemCount: shortcuts.length,
                itemBuilder: (context, i) {
                  final app = shortcuts[i];
                  final color = Color(app.accentColorValue);
                  final busy = _launchingId == app.id;
                  return Pressable(
                    onTap: () => _editing ? _editShortcut(app) : _launch(app),
                    scale: 0.95,
                    haptic: HapticStyle.confirm,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(AppTheme.rMd),
                        border:
                            Border.all(color: color.withValues(alpha: 0.45)),
                      ),
                      child: Row(
                        children: [
                          if (busy)
                            SizedBox(
                              width: 28,
                              height: 28,
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  valueColor: AlwaysStoppedAnimation(color),
                                ),
                              ),
                            )
                          else
                            _TvAppBadge(app: app),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  app.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppTheme.textHi,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                if (_editing)
                                  Text(
                                    app.uri,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppTheme.textLo,
                                      fontSize: 10,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (_editing)
                            const Icon(Icons.edit_rounded,
                                size: 14, color: AppTheme.textMid),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TvAppBadge extends StatelessWidget {
  final TvAppShortcut app;
  const _TvAppBadge({required this.app});

  @override
  Widget build(BuildContext context) {
    final color = Color(app.accentColorValue);
    switch (app.iconKey) {
      case 'youtube':
        return Container(
          width: 30,
          height: 24,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(6),
          ),
          alignment: Alignment.center,
          child: const Icon(Icons.play_arrow_rounded,
              color: Colors.white, size: 18),
        );
      case 'netflix':
        return Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: color.withValues(alpha: 0.7)),
          ),
          alignment: Alignment.center,
          child: Text(
            'N',
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w900,
              fontSize: 17,
            ),
          ),
        );
      case 'jiohotstar':
        return Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [color, const Color(0xFF0A3D8F)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: const Icon(Icons.star_rounded, color: Colors.white, size: 18),
        );
      case 'prime_video':
        return Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: const Color(0xFF0F1E2E),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: color.withValues(alpha: 0.8)),
          ),
          alignment: Alignment.center,
          child: Text(
            'P',
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w800,
              fontSize: 16,
            ),
          ),
        );
      default:
        return Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.25),
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: Icon(Icons.tv_rounded, color: color, size: 17),
        );
    }
  }
}
