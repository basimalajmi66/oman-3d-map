/// UATA Lite: one screen — start the strip over Pocket Option, the active strategy, add a strategy (video / picture /
/// text), analyse a chart picture, and a small settings sheet.
library;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/engine_api.dart';
import '../state/app_state.dart';
import '../ui/screens/crop_screen.dart';
import '../ui/screens/signal_details.dart' show readCard;
import '../ui/theme.dart';
import 'active_strategy.dart';
import 'chart_clean.dart';
import 'lite_library.dart';
import 'lite_controller.dart';

typedef LitePick = Future<UploadFile?> Function(FileType type);

Future<UploadFile?> litePickFile(FileType type) async {
  final f = await FilePicker.pickFile(type: type);
  if (f == null) return null;
  return UploadFile(name: f.name, length: await f.length() ?? 0, openRead: f.readAsByteStream);
}

class LiteApp extends StatelessWidget {
  const LiteApp({super.key, required this.state, required this.lite, this.pick = litePickFile, this.navigatorKey});
  final AppState state;
  final LiteController lite;
  final LitePick pick;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  Widget build(BuildContext context) => AppScope(
        state: state,
        child: Builder(builder: (context) {
          final app = AppScope.of(context);
          return MaterialApp(
            title: 'UATA Lite',
            debugShowCheckedModeBanner: false,
            navigatorKey: navigatorKey,
            theme: buildTheme(Brightness.light),
            darkTheme: buildTheme(Brightness.dark),
            themeMode: app.themeMode,
            builder: (context, child) =>
                Directionality(textDirection: app.isRtl ? TextDirection.rtl : TextDirection.ltr, child: child!),
            home: LiteHome(lite: lite, pick: pick),
          );
        }),
      );
}

class LiteHome extends StatefulWidget {
  const LiteHome({super.key, required this.lite, required this.pick});
  final LiteController lite;
  final LitePick pick;
  @override
  State<LiteHome> createState() => _LiteHomeState();
}

class _LiteHomeState extends State<LiteHome> {
  LiteController get lite => widget.lite;
  AppState get app => AppScope.read(context);
  bool _working = false;

  @override
  void initState() {
    super.initState();
    lite.addListener(_changed);
  }

  @override
  void dispose() {
    lite.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _say(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _start() async {
    final live = app.live;
    if (live == null) return;
    if (app.liveActive) {
      await live.stop();
      setState(() {});
      return;
    }
    final err = await live.start();
    if (!mounted) return;
    if (err != null) {
      _say(app.t(err));
      return;
    }
    if (!await lite.openTradingApp() && mounted) _say(app.t('lite_no_trading_app'));
    if (mounted) setState(() {});
  }

  /// Reads a strategy (video speech / picture text / written text) and opens the review page.
  Future<void> _addStrategy(String source) async {
    String? text;
    String name = '';
    if (source == 'text') {
      text = await _writeText();
      name = app.t('lite_from_text');
    } else {
      final f = await widget.pick(source == 'video' ? FileType.video : FileType.image);
      if (f == null || !mounted) return;
      name = f.name;
      setState(() => _working = true);
      _say(app.t(source == 'video' ? 'lite_reading_video' : 'lite_reading_image'));
      try {
        text = source == 'video' ? await lite.videoText(f) : await lite.imageText(f);
      } on EngineException catch (e) {
        if (mounted) _say(e.message);
      } finally {
        if (mounted) setState(() => _working = false);
      }
    }
    if (text == null || text.trim().isEmpty || !mounted) return;
    final s = ActiveStrategy.fromText(text, name: name, source: source);
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AppScope(state: app, child: StrategyReview(lite: lite, strategy: s)),
    ));
  }

  Future<String?> _writeText() {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(app.t('lite_from_text')),
        content: SizedBox(
          width: 480,
          child: TextField(
            key: const Key('lite_text'),
            controller: c,
            minLines: 4,
            maxLines: 10,
            decoration: InputDecoration(border: const OutlineInputBorder(), hintText: app.t('lite_text_hint')),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(app.t('cancel'))),
          FilledButton(key: const Key('lite_text_ok'), onPressed: () => Navigator.pop(ctx, c.text), child: Text(app.t('lite_read'))),
        ],
      ),
    );
  }

  /// A chart picture: crop, read, and the active strategy's answer with the chart reading.
  Future<void> _chartImage() async {
    final f = await widget.pick(FileType.image);
    if (f == null || !mounted) return;
    final d = await askChartCrop(context, app, f);
    if (d == null || !mounted) return;
    Json r;
    setState(() => _working = true);
    try {
      // buttons in candle colours (e.g. the green deposit button) are painted out first: they hide the newest candles
      r = await app.analyzeChart(await cleanChartUpload(d.image), inputMode: 'upload', crop: d.crop);
    } on EngineException catch (e) {
      if (mounted) _say(e.message);
      return;
    } finally {
      if (mounted) setState(() => _working = false);
    }
    if (!mounted) return;
    final a = (r['analysis'] as Map?)?.cast<String, dynamic>() ?? const {};
    final ans = lite.decide(a);
    final sig = ans['signal'] as String;
    final color = switch (sig) { 'BUY' => SignalColors.buy, 'SELL' => SignalColors.sell, _ => SignalColors.wait };
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(app.t('chart_result')),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                key: const Key('lite_result_signal'),
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)),
                child: Text(sideLabel(app.lang, sig), textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 20)),
              ),
              const SizedBox(height: 6),
              Text('${ans['reason']}', key: const Key('lite_result_reason')),
              const SizedBox(height: 10),
              if (a['read'] is Map) readCard(app, a['read'] as Map, details: false),
              const SizedBox(height: 8),
              Text(app.t('manual_only'), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(app.t('close')))],
      ),
    );
  }

  Future<void> _settings() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.language),
            title: Text(app.t('lite_language')),
            trailing: SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'ar', label: Text('العربية')), ButtonSegment(value: 'en', label: Text('English'))],
              selected: {app.lang},
              onSelectionChanged: (v) async {
                await app.updateSettings({'language': v.first});
                if (ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ),
          StatefulBuilder(
            builder: (c, set) => Column(mainAxisSize: MainAxisSize.min, children: [
              SwitchListTile(
                key: const Key('lite_paper_switch'),
                secondary: const Icon(Icons.science_outlined),
                title: Text(app.t('lite_paper_setting')),
                value: lite.paper.on,
                onChanged: (v) async {
                  await lite.paper.setOn(v);
                  set(() {});
                },
              ),
              SwitchListTile(
                key: const Key('lite_early'),
                secondary: const Icon(Icons.timer_outlined),
                title: Text(app.t('lite_early_setting')),
                subtitle: Text(app.t('lite_early_hint')),
                value: lite.early.on,
                onChanged: (v) async {
                  await lite.early.set(v);
                  set(() {});
                },
              ),
              SwitchListTile(
                key: const Key('lite_alert_vibrate'),
                secondary: const Icon(Icons.vibration),
                title: Text(app.t('lite_alert_vibrate')),
                value: lite.alert.vibrate,
                onChanged: (v) async {
                  await lite.alert.setVibrate(v);
                  set(() {});
                },
              ),
              SwitchListTile(
                key: const Key('lite_alert_sound'),
                secondary: const Icon(Icons.volume_up_outlined),
                title: Text(app.t('lite_alert_sound')),
                value: lite.alert.sound,
                onChanged: (v) async {
                  await lite.alert.setSound(v);
                  set(() {});
                },
              ),
            ]),
          ),
          ListTile(
            key: const Key('lite_emergency'),
            leading: const Icon(Icons.power_settings_new, color: SignalColors.sell),
            title: Text(app.t('emergency_stop')),
            onTap: () async {
              await app.live?.stop();
              await app.emergencyStop();
              if (ctx.mounted) Navigator.pop(ctx);
            },
          ),
          ListTile(
            key: const Key('lite_wipe'),
            leading: const Icon(Icons.delete_forever_outlined),
            title: Text(app.t('lite_wipe')),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: ctx,
                builder: (c) => AlertDialog(
                  content: Text(app.t('lite_wipe_confirm')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: Text(app.t('cancel'))),
                    FilledButton(key: const Key('lite_wipe_ok'), onPressed: () => Navigator.pop(c, true), child: Text(app.t('lite_wipe'))),
                  ],
                ),
              );
              if (ok != true) return;
              await app.live?.stop();
              await app.engine.wipe();
              await lite.clear();
              if (ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _rename(AppState app, SavedStrategy e) async {
    final c = TextEditingController(text: e.strategy.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(app.t('lite_rename')),
        content: TextField(key: const Key('lite_rename_field'), controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(app.t('cancel'))),
          FilledButton(key: const Key('lite_rename_ok'), onPressed: () => Navigator.pop(ctx, c.text), child: Text(app.t('save'))),
        ],
      ),
    );
    if (name != null) await lite.rename(e.id, name);
  }

  /// The virtual trades: the tally, the history and a reset.
  Widget _paperCard(AppState app) {
    final p = lite.paper;
    final sid = lite.activeId;
    final st = p.stats(sid: sid);
    final decided = st.wins + st.losses;
    return Card(
      key: const Key('lite_paper_card'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${app.t('lite_paper_title')} — ${lite.active?.name ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 4),
          Text(
            '${app.t('lite_paper_win')}: ${st.wins}   ${app.t('lite_paper_loss')}: ${st.losses}   '
            '${app.t('lite_paper_draw')}: ${st.draws}   ${app.t('lite_paper_open')}: ${st.open}',
            key: const Key('lite_paper_counts'),
          ),
          if (st.winRate != null)
            Text('${app.t('lite_paper_rate')}: ${st.winRate!.toStringAsFixed(0)}% (${app.t('lite_paper_of')} $decided)',
                key: const Key('lite_paper_rate'), style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(app.t(decided < 30 ? 'lite_paper_few' : 'lite_paper_hint'), style: const TextStyle(fontSize: 12, color: Colors.grey)),
          Row(children: [
            TextButton(key: const Key('lite_paper_history'), onPressed: p.of(sid).isEmpty ? null : () => _paperHistory(app), child: Text(app.t('lite_paper_history'))),
            TextButton(
              key: const Key('lite_paper_reset'),
              onPressed: p.of(sid).isEmpty
                  ? null
                  : () async {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (c) => AlertDialog(
                          content: Text(app.t('lite_paper_reset_confirm')),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(app.t('cancel'))),
                            FilledButton(key: const Key('lite_paper_reset_ok'), onPressed: () => Navigator.pop(c, true), child: Text(app.t('lite_paper_reset'))),
                          ],
                        ),
                      );
                      if (ok != true) return;
                      await p.clear(sid: sid);
                      if (mounted) setState(() {});
                    },
              child: Text(app.t('lite_paper_reset')),
            ),
          ]),
        ]),
      ),
    );
  }

  Future<void> _paperHistory(AppState app) async {
    String two(int v) => v.toString().padLeft(2, '0');
    final list = lite.paper.of(lite.activeId).reversed.take(50).toList();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(app.t('lite_paper_history')),
        content: SizedBox(
          width: 420,
          child: ListView(shrinkWrap: true, children: [
            for (final t in list)
              Builder(builder: (_) {
                final at = DateTime.fromMillisecondsSinceEpoch(t.entryAt * 1000);
                final color = switch (t.result) { 'win' => SignalColors.buy, 'loss' => SignalColors.sell, _ => SignalColors.wait };
                return ListTile(
                  dense: true,
                  leading: Icon(t.side == 'BUY' ? Icons.arrow_upward : Icons.arrow_downward,
                      color: t.side == 'BUY' ? SignalColors.buy : SignalColors.sell),
                  title: Text('${two(at.hour)}:${two(at.minute)}:${two(at.second)} · ${sideLabel(app.lang, t.side)} · '
                      '${t.duration}${app.t('seconds')}${t.early ? ' · ${app.t('lite_early')}' : ''}'),
                  subtitle: t.strategy == null ? null : Text(t.strategy!, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Text(app.t('lite_paper_${t.result}'), style: TextStyle(color: color, fontWeight: FontWeight.bold)),
                );
              }),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(app.t('close')))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = lite.active;
    final live = app.liveActive;
    Widget big(String key, IconData icon, String label, VoidCallback? onTap) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: OutlinedButton.icon(
            key: Key(key),
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
            onPressed: _working ? null : onTap,
            icon: Icon(icon),
            label: Text(label, style: const TextStyle(fontSize: 16)),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: Text(app.t('lite_title')), actions: [
        IconButton(key: const Key('lite_settings'), tooltip: app.t('lite_settings'), icon: const Icon(Icons.settings_outlined), onPressed: _settings),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        FilledButton.icon(
          key: const Key('lite_start'),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 20),
            backgroundColor: live ? SignalColors.sell : null,
          ),
          onPressed: _working ? null : _start,
          icon: Icon(live ? Icons.stop_circle_outlined : Icons.play_circle_outline, size: 28),
          label: Text(app.t(live ? 'lite_stop' : 'lite_start'), style: const TextStyle(fontSize: 18)),
        ),
        const SizedBox(height: 16),
        Card(
          key: const Key('lite_active_card'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${app.t('lite_my_strategies')} (${lite.library.items.length} ${app.t('lite_paper_of')} ${LiteLibrary.max})',
                  key: const Key('lite_library_count'), style: const TextStyle(fontSize: 12)),
              if (lite.library.items.isEmpty)
                Text(app.t('lite_none'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              for (final e in lite.library.items)
                ListTile(
                  key: Key('lite_saved_${e.id}'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(e.id == lite.activeId ? Icons.check_circle : Icons.radio_button_unchecked,
                      color: e.id == lite.activeId ? SignalColors.buy : null),
                  title: Text(e.strategy.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: e.id == lite.activeId ? FontWeight.bold : FontWeight.normal)),
                  onTap: e.id == lite.activeId ? null : () => lite.select(e.id),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      key: Key('lite_rename_${e.id}'),
                      tooltip: app.t('lite_rename'),
                      icon: const Icon(Icons.edit_outlined, size: 20),
                      onPressed: () => _rename(app, e),
                    ),
                    IconButton(
                      key: Key('lite_delete_${e.id}'),
                      tooltip: app.t('delete'),
                      icon: const Icon(Icons.delete_outline, size: 20),
                      onPressed: () async {
                        if (await confirmDeleteStrategy(context, app, e.strategy.name)) await lite.remove(e.id);
                      },
                    ),
                  ]),
                ),
              if (s != null) ...[
                const Divider(),
                for (final r in s.rules)
                  for (final line in r.describe(app.lang)) Text('• $line', style: const TextStyle(fontSize: 13)),
              ],
            ]),
          ),
        ),
        if (lite.paper.on) _paperCard(app),
        big('lite_add_video', Icons.movie_outlined, app.t('lite_from_video'), () => _addStrategy('video')),
        big('lite_add_image', Icons.image_outlined, app.t('lite_from_image'), () => _addStrategy('image')),
        big('lite_add_text', Icons.edit_note, app.t('lite_from_text'), () => _addStrategy('text')),
        const Divider(height: 32),
        big('lite_chart', Icons.candlestick_chart_outlined, app.t('lite_chart_image'), _chartImage),
        if (_working) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        const SizedBox(height: 16),
        Text(app.t('manual_only'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
      ]),
    );
  }
}

/// What was read from a video / picture / text: the rules that can be applied, what cannot, the full text (copy),
/// and "Activate".
class StrategyReview extends StatelessWidget {
  const StrategyReview({super.key, required this.lite, required this.strategy});
  final LiteController lite;
  final ActiveStrategy strategy;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = strategy;
    return Scaffold(
      appBar: AppBar(title: Text(s.name, overflow: TextOverflow.ellipsis)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(app.t('lite_rules'), style: const TextStyle(fontWeight: FontWeight.bold)),
        if (s.rules.isEmpty) Text(app.t('lite_no_rules'), key: const Key('lite_no_rules'), style: const TextStyle(color: SignalColors.wait)),
        for (final r in s.rules)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.text, style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 4),
                for (final line in r.describe(app.lang)) Text('→ $line', style: const TextStyle(fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        if (s.notes.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(app.t('lite_settings_read'), style: const TextStyle(fontWeight: FontWeight.bold)),
          for (final n in s.notes) Text('• ${ActiveStrategy.describeNote(n, app.lang)}', style: const TextStyle(fontSize: 12)),
        ],
        if (s.untestable.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(app.t('lite_untestable'), style: const TextStyle(fontWeight: FontWeight.bold)),
          for (final u in s.untestable) Text('• $u', style: const TextStyle(fontSize: 12, color: Colors.grey)),
        ],
        const SizedBox(height: 10),
        ExpansionTile(
          key: const Key('lite_full_text'),
          title: Text(app.t('lite_full_text')),
          children: [
            SelectableText(s.text),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton.icon(
                key: const Key('lite_copy'),
                icon: const Icon(Icons.copy),
                label: Text(app.t('copy_all')),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: s.text));
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(app.t('copied'))));
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const Key('lite_activate'),
          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
          onPressed: s.usable
              ? () async {
                  while (lite.library.full) {
                    // the 5 places are taken: the user deletes one first (nothing is deleted automatically)
                    final gone = await pickStrategyToDelete(context, app, lite);
                    if (gone == null || !context.mounted) return;
                    await lite.remove(gone);
                    if (!context.mounted) return;
                  }
                  await lite.activate(s);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(app.t('lite_activated'))));
                  Navigator.pop(context);
                }
              : null,
          icon: const Icon(Icons.check_circle_outline),
          label: Text(app.t('lite_save_activate'), style: const TextStyle(fontSize: 16)),
        ),
      ]),
    );
  }
}

Future<bool> confirmDeleteStrategy(BuildContext context, AppState app, String name) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text('${app.t('lite_delete_confirm')}\n«$name»'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(app.t('cancel'))),
          FilledButton(key: const Key('lite_delete_ok'), onPressed: () => Navigator.pop(c, true), child: Text(app.t('delete'))),
        ],
      ),
    ) ==
    true;

/// The 5 places are taken: which saved strategy to delete (null: cancelled).
Future<String?> pickStrategyToDelete(BuildContext context, AppState app, LiteController lite) => showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('lite_library_full'),
        title: Text(app.t('lite_library_full')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final e in lite.library.items)
            ListTile(
              key: Key('lite_full_delete_${e.id}'),
              title: Text(e.strategy.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.delete_outline),
              onTap: () async {
                final ok = await confirmDeleteStrategy(c, app, e.strategy.name);
                if (!ok || !c.mounted) return;
                Navigator.pop(c, e.id);
              },
            ),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(app.t('cancel')))],
      ),
    );
