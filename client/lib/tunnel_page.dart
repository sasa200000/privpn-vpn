import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'app_tunnel.dart';
import 'pages.dart' show snack;
import 'store.dart';
import 'vpn_service.dart';

const Color _kBlue = Color(0xFF3D7BFF);
const Color _kWarn = Color(0xFFFF6B6B);

/// «تونل‌سازی جداگانه» — انتخاب اینکه کدام برنامه‌ها از VPN رد شوند.
/// اندروید: واقعی (VpnService)؛ دسکتاپ: اجرای برنامه با پروکسی تونل؛ [simOs]: حالت شبیه‌ساز (چیزی ذخیره/اجرا نمی‌شود).
class TunnelPage extends StatefulWidget {
  const TunnelPage({super.key, this.simOs});

  /// 'windows' | 'mac' | 'linux' | 'android' — فقط برای شبیه‌ساز
  final String? simOs;

  @override
  State<TunnelPage> createState() => _TunnelPageState();
}

class _TunnelPageState extends State<TunnelPage> {
  List<TunApp>? _apps;
  String _q = '';
  String _err = '';
  late TunnelMode _mode;
  late Set<String> _sel;

  bool get _sim => widget.simOs != null;
  bool get _android => _sim ? widget.simOs == 'android' : Platform.isAndroid;
  String get _os => widget.simOs ?? (Platform.isAndroid ? 'android' : (Platform.isWindows ? 'windows' : (Platform.isMacOS ? 'mac' : 'linux')));

  @override
  void initState() {
    super.initState();
    _mode = _sim ? TunnelMode.only : AppTunnel.mode;
    _sel = _sim ? <String>{} : AppTunnel.selected;
    _load();
  }

  Future<void> _load() async {
    try {
      List<TunApp> l;
      if (_sim) {
        l = _android ? _simAndroid() : AppTunnel.simCatalog(_os);
      } else {
        l = await AppTunnel.installed();
      }
      if (!mounted) return;
      setState(() => _apps = l);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _apps = const [];
        _err = 'خواندن لیست برنامه‌ها ممکن نشد: $e';
      });
    }
  }

  List<TunApp> _simAndroid() {
    const l = [
      ['ADM', 'com.dv.adm'],
      ['APKPure', 'com.apkpure.aegon'],
      ['App & System Update', 'com.artemitsoftapp.appupdate'],
      ['ArgoVPN', 'com.filtershekanha.argovpn'],
      ['Chrome', 'com.android.chrome'],
      ['Telegram', 'org.telegram.messenger'],
      ['Instagram', 'com.instagram.android'],
      ['WhatsApp', 'com.whatsapp'],
    ];
    return [for (final e in l) TunApp(id: e[1], name: e[0])];
  }

  void _afterChange() {
    if (_sim) return;
    if (VpnService.I.status.value.phase == Phase.on) snack(context, 'تغییر از اتصال بعدی اعمال می‌شود');
  }

  Future<void> _setMode(TunnelMode m) async {
    setState(() => _mode = m);
    if (!_sim) await AppTunnel.setMode(m);
    _afterChange();
  }

  Future<void> _toggle(TunApp a) async {
    setState(() {
      if (!_sel.add(a.id)) _sel.remove(a.id);
    });
    if (!_sim) await AppTunnel.setSelected(_sel);
    _afterChange();
  }

  Future<void> _addCustom() async {
    try {
      final r = await FilePicker.platform.pickFiles(dialogTitle: 'برنامه‌ی مورد نظر را انتخاب کن');
      final path = r?.files.single.path;
      if (path == null || path.isEmpty) return;
      final name = path.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'\.(exe|app|bin|sh|AppImage)$', caseSensitive: false), '');
      final list = List<TunApp>.from(AppTunnel.customApps);
      if (!list.any((e) => e.id == path)) {
        list.add(TunApp(id: path, name: name, path: path, kind: AppTunnel.kindOfPath(path), custom: true));
        await AppTunnel.setCustomApps(list);
      }
      await _load();
    } catch (e) {
      if (mounted) snack(context, 'افزودن برنامه ممکن نشد: $e');
    }
  }

  Future<void> _removeCustom(TunApp a) async {
    final list = AppTunnel.customApps.where((e) => e.id != a.id).toList();
    await AppTunnel.setCustomApps(list);
    _sel.remove(a.id);
    await AppTunnel.setSelected(_sel);
    await _load();
  }

  Future<void> _launch(TunApp a) async {
    final viaTunnel = _mode == TunnelMode.only;
    if (_sim) {
      snack(context, '(شبیه‌سازی) ${a.name} ${viaTunnel ? 'از طریق تونل' : 'مستقیم (بدون تونل)'} اجرا می‌شد');
      return;
    }
    if (viaTunnel && VpnService.I.status.value.phase != Phase.on) {
      snack(context, 'اول به VPN وصل شو، بعد برنامه را با تونل اجرا کن');
      return;
    }
    final e = await AppTunnel.launch(a, viaTunnel: viaTunnel);
    if (!mounted) return;
    snack(context, e ?? '${a.name} ${viaTunnel ? 'با تونل' : 'بدون تونل'} اجرا شد');
  }

  // ---------------------------------------------------------------- UI
  Widget _modeRow(P p, String title, String? sub, TunnelMode m, {required bool last}) {
    final on = _mode == m;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      InkWell(
        onTap: () => _setMode(m),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, style: TextStyle(color: p.text, fontSize: 19, fontWeight: FontWeight.w500)),
                if (sub != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(sub, style: TextStyle(color: p.sub, fontSize: 14.5))),
              ]),
            ),
            SizedBox(width: 30, child: on ? const Icon(Icons.check_rounded, color: _kBlue, size: 30) : null),
          ]),
        ),
      ),
      if (!last) Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 22), color: p.border.withOpacity(0.28)),
    ]);
  }

  Widget _avatar(P p, TunApp a) {
    if (a.icon != null) {
      return ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.memory(a.icon!, width: 48, height: 48, fit: BoxFit.cover, gaplessPlayback: true));
    }
    final c = Colors.primaries[a.name.hashCode.abs() % Colors.primaries.length];
    return Container(
      width: 48,
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.withOpacity(0.85), borderRadius: BorderRadius.circular(12)),
      child: Text(a.name.isEmpty ? '?' : a.name.characters.first.toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
    );
  }

  Widget _appRow(P p, TunApp a, {required bool first, required bool last}) {
    final on = _sel.contains(a.id);
    final desk = !_android;
    return Container(
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.vertical(top: Radius.circular(first ? 24 : 0), bottom: Radius.circular(last ? 24 : 0)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        InkWell(
          onTap: () => _toggle(a),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
            child: Row(children: [
              _avatar(p, a),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontSize: 18, fontWeight: FontWeight.w500)),
                  const SizedBox(height: 2),
                  Text(desk ? (a.path ?? a.id) : a.id,
                      maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: TextStyle(color: p.sub, fontSize: 14)),
                ]),
              ),
              if (desk && on && _mode != TunnelMode.all)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: TextButton(
                    onPressed: () => _launch(a),
                    child: Text(_mode == TunnelMode.only ? 'اجرا با تونل' : 'اجرا بدون تونل', style: const TextStyle(fontSize: 13)),
                  ),
                ),
              if (desk && a.custom)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _removeCustom(a),
                  icon: Icon(Icons.close_rounded, color: p.sub, size: 20),
                ),
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: on ? _kBlue : Colors.transparent,
                  border: Border.all(color: on ? _kBlue : p.sub.withOpacity(0.8), width: 2),
                ),
                child: on ? const Icon(Icons.check_rounded, color: Colors.white, size: 18) : null,
              ),
            ]),
          ),
        ),
        if (!last) Container(height: 1, margin: const EdgeInsetsDirectional.only(start: 80, end: 0), color: p.border.withOpacity(0.25)),
      ]),
    );
  }

  Widget _desktopNote(P p) {
    String t;
    switch (_mode) {
      case TunnelMode.all:
        t = 'پروکسی سیستم روشن می‌شود و همه‌ی برنامه‌هایی که پروکسی سیستم را رعایت می‌کنند از VPN رد می‌شوند.';
        break;
      case TunnelMode.except:
        t = 'پروکسی سیستم روشن می‌ماند. برنامه‌های انتخاب‌شده را با دکمه‌ی «اجرا بدون تونل» اجرا کن تا مستقیم وصل شوند.';
        break;
      case TunnelMode.only:
        t = 'پروکسی سیستم روشن نمی‌شود. فقط برنامه‌های انتخاب‌شده، وقتی با دکمه‌ی «اجرا با تونل» اجرا شوند (پروکسی ${AppTunnel.socksProxy.replaceFirst('socks5://', '')})، از VPN رد می‌شوند.';
        break;
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: p.accent.withOpacity(0.10), borderRadius: BorderRadius.circular(18), border: Border.all(color: p.accent.withOpacity(0.35))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.info_outline_rounded, color: p.accent2, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(t, style: TextStyle(color: p.text, fontSize: 13.5, height: 1.7))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final apps = _apps;
    final q = _q.trim().toLowerCase();
    final list = apps == null ? <TunApp>[] : apps.where((a) => q.isEmpty || a.name.toLowerCase().contains(q) || a.id.toLowerCase().contains(q)).toList();
    final showList = _mode != TunnelMode.all;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: p.bg,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: CustomScrollView(slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => Navigator.maybePop(context),
                        child: Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(color: p.card, shape: BoxShape.circle),
                          child: Icon(Icons.chevron_right_rounded, color: p.text, size: 30),
                        ),
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(26, 18, 26, 18),
                    child: Text('تونل‌سازی جداگانه', style: TextStyle(color: p.text, fontSize: 31, fontWeight: FontWeight.w800)),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(26)),
                    child: Column(children: [
                      _modeRow(p, 'همهٔ برنامه‌ها', null, TunnelMode.all, last: false),
                      _modeRow(p, 'همه به‌جز برنامه‌های انتخاب‌شده', 'برنامه‌های انتخاب‌شده مستقیم وصل می‌شوند.', TunnelMode.except, last: false),
                      _modeRow(p, 'فقط برنامه‌های انتخاب‌شده', null, TunnelMode.only, last: true),
                    ]),
                  ),
                ),
                if (!_android) SliverToBoxAdapter(child: _desktopNote(p)),
                if (_mode == TunnelMode.only && _sel.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
                      child: Text('تا برنامه‌ای انتخاب نکنی، همهٔ برنامه‌ها از تونل رد می‌شوند.', style: const TextStyle(color: _kWarn, fontSize: 15)),
                    ),
                  ),
                if (showList) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 22, 16, 14),
                      child: Row(children: [
                        Expanded(
                          child: Container(
                            height: 56,
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(22)),
                            child: Row(children: [
                              Icon(Icons.search_rounded, color: p.sub, size: 26),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextField(
                                  onChanged: (v) => setState(() => _q = v),
                                  style: TextStyle(color: p.text, fontSize: 17),
                                  decoration: InputDecoration(border: InputBorder.none, hintText: 'جستجوی برنامه', hintStyle: TextStyle(color: p.sub, fontSize: 18)),
                                ),
                              ),
                            ]),
                          ),
                        ),
                        if (!_android && !_sim) ...[
                          const SizedBox(width: 10),
                          IconButton.filled(
                            style: IconButton.styleFrom(backgroundColor: p.accent, fixedSize: const Size(56, 56)),
                            tooltip: 'افزودن برنامه',
                            onPressed: _addCustom,
                            icon: const Icon(Icons.add_rounded, color: Colors.white),
                          ),
                        ],
                      ]),
                    ),
                  ),
                  if (apps == null)
                    const SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())))
                  else if (list.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(30),
                        child: Text(
                          _err.isNotEmpty ? _err : (_android ? 'برنامه‌ای پیدا نشد.' : 'برنامه‌ی آشنایی روی این سیستم پیدا نشد؛ با دکمه‌ی + برنامه‌ات را اضافه کن.'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: p.sub, fontSize: 14.5, height: 1.7),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      sliver: SliverList.builder(
                        itemCount: list.length,
                        itemBuilder: (_, i) => _appRow(p, list[i], first: i == 0, last: i == list.length - 1),
                      ),
                    ),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
