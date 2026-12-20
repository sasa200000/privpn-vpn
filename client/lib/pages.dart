import 'intro_page.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'api.dart';
import 'app_tunnel.dart';
import 'cores.dart';
import 'tunnel_page.dart';
import 'cloud_backup.dart';
import 'config_import.dart';
import 'cf_config.dart';
import 'connect_fx.dart';
import 'connect_glass.dart';
import 'sim_env.dart';
import 'connect_globe.dart';
import 'dot_map.dart';
import 'proton/proton_api.dart';
import 'proton/proton_login_page.dart';
import 'windscribe/windscribe_api.dart';
import 'windscribe/windscribe_login_page.dart';
import 'geo_atlas.dart';
import 'fx_backdrop.dart';
import 'light_dance.dart';
import 'privpn_logo.dart';
import 'sfx.dart';
import 'store.dart';
import 'tor_bridges.dart';
import 'tor_engine.dart';
import 'traffic_card.dart';
import 'update_page.dart';
import 'vpn_service.dart';
import 'xray_config.dart';
import 'firefox/firefox_page.dart';
import 'firefox/firefox_service.dart';
import 'widgets.dart';

part 'desktop_ui.dart';

const String telegramUrl = 'https://t.me/mohmdnini';

void snack(BuildContext c, String m) {
  ScaffoldMessenger.of(c).hideCurrentSnackBar();
  ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m), behavior: SnackBarBehavior.floating));
}

Route<T> adaptiveRoute<T>(WidgetBuilder b) =>
    Platform.isMacOS ? CupertinoPageRoute<T>(builder: b) : MaterialPageRoute<T>(builder: b);

bool _popupOpen = false;

Future<void> showConnPopup(BuildContext context) async {
  return;
  if (_popupOpen || !context.mounted) return;
  _popupOpen = true;
  try {
    await showDialog<void>(context: context, builder: (_) => const ConnPopup());
  } finally {
    _popupOpen = false;
  }
}

void showIpQualitySheet(BuildContext context) {
  final p = P.of(context);
  final isDesktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  final on = VpnService.I.status.value.phase == Phase.on;
  final proxy = (isDesktop && on) ? '127.0.0.1:10809' : null;

  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: p.border.withOpacity(0.3)),
      ),
      child: FutureBuilder<IpQualityReport?>(
        future: Api.inspectIpQuality(proxy: proxy),
        builder: (ctx, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 20),
                CircularProgressIndicator(color: p.accent),
                const SizedBox(height: 18),
                Text('در حال تحلیل اصالت آی‌پی، ASN و نمره ریسک...', style: TextStyle(color: p.text, fontSize: 14)),
                const SizedBox(height: 20),
              ],
            );
          }
          final r = snap.data;
          if (r == null) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline_rounded, color: Colors.orangeAccent, size: 48),
                const SizedBox(height: 12),
                Text('دریافت اطلاعات با خطا مواجه شد', style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text('از فعال بودن فیلترشکن و ارتباط اینترنت اطمینان حاصل کنید.', style: TextStyle(color: p.sub, fontSize: 13)),
                const SizedBox(height: 16),
                ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن')),
              ],
            );
          }

          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(color: p.sub.withOpacity(0.3), borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('کیفیت و اصالت آی‌پی', style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.bold)),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: r.riskColor.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: r.riskColor),
                      ),
                      child: Text(
                        r.isResidential ? '🛡️ آی‌پی خانگی (Residential)' : '🏢 دیتاسنتر / هاستینگ',
                        style: TextStyle(color: r.riskColor, fontSize: 11.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: p.bg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.border.withOpacity(0.4)),
                  ),
                  child: Column(
                    children: [
                      _rowQuality('آدرس آی‌پی خروجی', r.ip, p),
                      const Divider(height: 14),
                      _rowQuality('موقعیت سرور', '${r.flag} ${r.country} (${r.city})', p),
                      const Divider(height: 14),
                      _rowQuality('اپراتور / ASN', '${r.isp} (${r.asName})', p),
                      const Divider(height: 14),
                      _rowQuality('نمره ریسک تقلب', '${r.fraudScore} از ۱۰۰ (${r.riskLabel})', p, valColor: r.riskColor),
                      const Divider(height: 14),
                      _rowQuality('امنیت DNS', 'رمزنگاری DoH (بدون نشت)', p, valColor: const Color(0xFF29E07F)),
                      const Divider(height: 14),
                      _rowQuality('منطقه زمانی سرور', r.timezone.isEmpty ? 'نامشخص' : r.timezone, p),
                      const Divider(height: 14),
                      _rowQuality('ساعت سیستم شما', r.clientTimezone, p),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: r.timezoneMatch ? Colors.green.withOpacity(0.08) : Colors.amber.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: r.timezoneMatch ? Colors.green.withOpacity(0.3) : Colors.amber.withOpacity(0.5)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(r.timezoneMatch ? Icons.check_circle_outline_rounded : Icons.warning_amber_rounded,
                          color: r.timezoneMatch ? Colors.green : Colors.amber, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          r.note,
                          style: TextStyle(color: p.text, fontSize: 12.5, height: 1.45),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!r.timezoneMatch && Platform.isWindows) ...[
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF29E07F),
                      foregroundColor: const Color(0xFF040A1C),
                      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      elevation: 0,
                    ),
                    icon: const Icon(Icons.auto_fix_high_rounded, size: 20),
                    label: const Text('تنظیم خودکار ساعت ویندوز روی موقعیت سرور',
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                    onPressed: () async {
                      final ok = await Api.syncWindowsTimezone(r.code, timezone: r.timezone);
                      if (ctx.mounted) {
                        Navigator.pop(ctx);
                        snack(context, ok
                            ? 'ساعت ویندوز روی منطقه زمانی سرور (${r.country}) تنظیم شد!'
                            : 'تنظیم ساعت ویندوز با خطا مواجه شد. در صورت امکان برنامه را به صورت Run as administrator اجرا کنید');
                        showIpQualitySheet(context);
                      }
                    },
                  ),
                ] else if (Api.isTimezoneOverridden && Platform.isWindows) ...[
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton.icon(
                      icon: const Icon(Icons.restore_rounded, size: 16),
                      label: const Text('بازگردانی ساعت ویندوز به زمان اصلی ایران (Tehran)',
                          style: TextStyle(fontSize: 12, color: Colors.white70)),
                      onPressed: () async {
                        await Api.restoreWindowsTimezone();
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                          snack(context, 'ساعت سیستم به حالت اولیه ایران بازگردانده شد.');
                          showIpQualitySheet(context);
                        }
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('متوجه شدم'),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

Widget _rowQuality(String label, String value, P p, {Color? valColor}) => Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(color: p.sub, fontSize: 12.5)),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.left,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: valColor ?? p.text, fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );

final ValueNotifier<int> homeConnectRequest = ValueNotifier<int>(0);

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _i = 0;
  final Set<int> _seen = {0};

  void _go(int v) {
    if (v == 1) {
      Navigator.push(context, adaptiveRoute((_) => const SettingsPage()));
      return;
    }
    if (v == _i) return;
    setState(() {
      _i = v;
      _seen.add(v);
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    homeConnectRequest.addListener(_onHomeConnectReq);
    Tour.launch = (anim, buddy) async {
      if (!mounted) return;
      _go(0);
      await showPrivpnIntro(context, goTab: _go, anim: anim, buddy: buddy);
    };
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (Store.firstRun && !Store.introSeen) {
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (!mounted) return;
        final c = await showIntroPicker(context, first: true);
        if (!mounted) return;
        if (c == null) {
          await Store.setIntroSeen();
        } else {
          await showPrivpnIntro(context, goTab: _go, anim: c.anim, buddy: c.buddy);
        }
        if (!mounted) return;
      }
      await promptFinishedUpdate(context);
      await Future<void>.delayed(const Duration(seconds: 4));
      if (mounted) unawaited(promptNewVersion(context));
    });
    _boot();
  }

  void _onHomeConnectReq() => _go(0);

  @override
  void dispose() {
    homeConnectRequest.removeListener(_onHomeConnectReq);
    Tour.launch = null;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) promptFinishedUpdate(context);
  }

  Future<void> _boot() async {
    await VpnService.I.init();
    unawaited(GeoAtlas.preload());
    // ورود خودکار به Proton (اگر بعد از ثبت‌نام ذخیره شده باشد) — بی‌صدا
    unawaited(_protonAutoLogin());
    if (Store.getBool('autoConnect', false)) {
      try {
        await Api.sync().timeout(const Duration(seconds: 8));
      } catch (_) {}
    } else {
      unawaited(Api.sync());
    }
    if (Store.getBool('autoConnect', false) && Store.configs.value.isNotEmpty && mounted) {
      final r = await ConnectGlobe.run(context, () => VpnService.I.connect(allServers: true), _errText);
      if (!mounted) return;
      if (r != null) {
        _logConnFail('خانه / اتصال خودکار هنگام باز شدن برنامه', r);
        snack(context, _errText(r));
      } else {
        _logConnOk('خانه / اتصال خودکار هنگام باز شدن برنامه');
        if (Store.getBool('notif', true)) showConnPopup(context);
      }
    }
  }

  /// ورود بی‌صدا به Proton و Windscribe هنگام باز شدن برنامه (اگر کاربر
  /// «ورود خودکار» را روشن کرده باشد). اگر مسدود بودن مسیر جلویش را بگیرد
  /// بی‌صدا نادیده گرفته می‌شود و ورود دستی از صفحهٔ موتورها انجام می‌شود.
  Future<void> _protonAutoLogin() async {
    try {
      final n = await ProtonApi.autoLogin();
      if (n != null && mounted) {
        snack(context, 'ورود خودکار به Proton — $n کانفیگ اضافه شد');
      }
    } catch (_) {
      // بی‌صدا رد می‌شود؛ خطای ورود دستی در صفحهٔ خودش نمایش داده می‌شود
    }
    try {
      final n = await WindscribeApi.autoLogin();
      if (n != null && mounted) {
        snack(context, 'ورود خودکار به Windscribe — $n کانفیگ اضافه شد');
      }
    } catch (_) {
      // بی‌صدا رد می‌شود
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 800;
    final desk = wide && _isDesktopOS;
    return ValueListenableBuilder<HomeTheme>(
      valueListenable: Store.homeTheme,
      builder: (context, ht, _) {
        final hp = homeThemeP(ht, p);
        final themed = ht.id != 'blue';
        final pages = IndexedStack(index: _i, children: [
          TickerMode(
              enabled: _i == 0,
              child: desk
                  ? DesktopHome(openSettings: () => Navigator.push(context, adaptiveRoute((_) => const SettingsPage())))
                  : HomeScope(
                      p: hp,
                      theme: ht,
                      child: HomePage(openSettings: () => Navigator.push(context, adaptiveRoute((_) => const SettingsPage()))))),
          const SizedBox.shrink(),
          _seen.contains(2) ? TickerMode(enabled: _i == 2, child: const InfoPage()) : const SizedBox.shrink(),
          _seen.contains(3) ? TickerMode(enabled: _i == 3, child: const FirefoxPage()) : const SizedBox.shrink(),
        ]);
        return Scaffold(
          backgroundColor: p.bg,
          extendBody: false,
          body: AppBg(
            child: Stack(children: [
              // زمینهٔ تم‌دار فقط زیرصفحهٔ خانه؛ حالت پیش‌فرض «آبی» دست‌نخورده می‌ماند
              if (_i == 0 && !desk && themed)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color.lerp(ht.bg, Colors.white, 0.05)!,
                          ht.bg,
                          Color.lerp(ht.bg, Colors.black, 0.30)!,
                        ],
                      ),
                    ),
                  ),
                ),
              if (_i == 0 && !desk) Positioned.fill(child: PrivpnFxBackdrop(style: FxStyle.home, accent: hp.accent, accent2: hp.accent2)),
              if (_i == 0 && !desk)
                Positioned.fill(
                  child: IgnorePointer(
                    child: ValueListenableBuilder<VpnStatus>(
                      valueListenable: VpnService.I.status,
                      builder: (_, st, __) => DotMapHero(
                        on: st.phase == Phase.on,
                        busy: st.phase == Phase.connecting,
                        land: themed ? Color.lerp(const Color(0xFF8FA3C4), ht.accent2, 0.45) : null,
                        accentColor: themed ? ht.accent : null,
                      ),
                    ),
                  ),
                ),
              Positioned.fill(child: wide
                ? Row(children: [
                    DesktopSidebar(index: _i, onTap: _go),
                    Expanded(
                      child: desk
                          ? SafeArea(child: pages)
                          : Center(
                              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 980), child: SafeArea(child: pages)),
                            ),
                    ),
                  ])
                : SafeArea(bottom: false, child: pages)),
            ]),
          ),
          bottomNavigationBar: wide ? null : Container(color: p.bg, child: NavBar(index: _i, onTap: _go)),
        );
      },
    );
  }
}

String _coreLog() {
  final e = VpnService.I.lastError.trim();
  if (e.isEmpty) return '';
  final lines = e.split('\n').where((x) => x.trim().isNotEmpty).toList();
  final t = lines.sublist(lines.length > 2 ? lines.length - 2 : 0).join('\n');
  return '\n' + (t.length > 160 ? t.substring(t.length - 160) : t);
}

String _errText(String r) {
  switch (r) {
    case 'busy':
      return 'در حال اتصال...';
    case 'cancelled':
      return 'اتصال لغو شد';
    case 'permission':
      return 'دسترسی VPN داده نشد';
    case 'no_config':
    case 'no_valid_ping':
    case 'server_dns':
      return 'سرور در دسترس نیست؛ کمی بعد دوباره تلاش کن';
    default:
      return 'اتصال برقرار نشد؛ دوباره تلاش کن';
  }
}

void _logConnOk(String area) {
  if (SimEnv.active) return;
  final v = VpnService.I;
  var target = v.lastTarget;
  if (target.isEmpty) {
    try {
      final c = Store.config.value;
      if (c != null) target = v.targetLabel(c);
    } catch (_) {}
  }
  unawaited(Api.logError(area, 'ok', detail: v.attemptLog.join('\n'), config: target, reason: 'اتصال با موفقیت برقرار شد'));
}

void _logConnFail(String area, String r) {
  if (SimEnv.active) return;
  if (r == 'cancelled' || r == 'busy') return;
  final v = VpnService.I;
  var target = v.lastTarget;
  if (target.isEmpty) {
    try {
      final c = Store.config.value;
      if (c != null) target = v.targetLabel(c);
    } catch (_) {}
  }
  final buf = StringBuffer();
  if (v.attemptLog.isNotEmpty) buf.writeln(v.attemptLog.join('\n'));
  final le = v.lastError.trim();
  if (le.isNotEmpty) {
    final lines = le.split('\n').where((e) => e.trim().isNotEmpty).toList();
    buf.writeln('خروجی هسته:');
    buf.writeln(lines.sublist(lines.length > 6 ? lines.length - 6 : 0).join('\n'));
  }
  unawaited(Api.logError(area, r, detail: buf.toString(), config: target, reason: connReasonFa(r)));
}

class HomePage extends StatefulWidget {
  final VoidCallback openSettings;
  const HomePage({super.key, required this.openSettings});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _loading = false;

  int _rf = 0;

  Future<void> _refetch() async {
    final my = ++_rf;
    setState(() => _loading = true);
    final ok = await Api.sync();
    if (!ok && mounted && my == _rf) snack(context, 'دریافت از سرور ناموفق بود؛ کانفیگ‌های ذخیره‌شده استفاده می‌شوند');
    if (mounted && my == _rf) setState(() => _loading = false);
  }

  void _openLocations(int tab) {
    showLocationsSheet(context, tab);
  }

  Future<void> _toggle(bool on) async {
    final v = VpnService.I;
    if (on) {
      try {
        await FirefoxService.I.refresh();
        if (FirefoxService.I.isOn) await FirefoxService.I.disconnect();
      } catch (_) {
        if (FirefoxService.I.isOn) await FirefoxService.I.disconnect();
      }
      if (!mounted) return;
      final r = await ConnectGlobe.run(context, v.connect, _errText);
      if (!mounted) return;
      if (r != null) {
        _logConnFail('خانه / دکمه‌ی اتصال', r);
        snack(context, _errText(r));
      } else {
        _logConnOk('خانه / دکمه‌ی اتصال');
        if (Store.getBool('notif', true)) showConnPopup(context);
      }
    } else {
      if (Store.confirmDisconnect) {
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) {
            final p = P.of(ctx);
            return Directionality(
              textDirection: TextDirection.rtl,
              child: AlertDialog(
                backgroundColor: p.card,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
                title: Text('قطع اتصال؟', style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w800)),
                content: Text('اتصال VPN قطع می‌شود.', style: TextStyle(color: p.sub, fontSize: 14)),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('ادامه‌ی اتصال', style: TextStyle(color: p.sub))),
                  FilledButton(style: FilledButton.styleFrom(backgroundColor: Colors.redAccent), onPressed: () => Navigator.pop(ctx, true), child: const Text('قطع کن')),
                ],
              ),
            );
          },
        );
        if (ok != true) return;
      }
      await v.disconnect();
    }
  }

  late final ValueNotifier<Phase> _phase = ValueNotifier(VpnService.I.status.value.phase);

  @override
  void initState() {
    super.initState();
    VpnService.I.status.addListener(_onStatus);
    homeConnectRequest.addListener(_onConnectReq);
  }

  Future<void> _onConnectReq() async {
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted) return;
    final v = VpnService.I;
    if (v.status.value.phase == Phase.connecting) return;
    if (v.status.value.phase == Phase.on) await v.disconnect();
    if (!mounted) return;
    await _toggle(true);
  }

  @override
  void dispose() {
    homeConnectRequest.removeListener(_onConnectReq);
    VpnService.I.status.removeListener(_onStatus);
    _phase.dispose();
    super.dispose();
  }

  void _onStatus() {
    final ph = VpnService.I.status.value.phase;
    if (_phase.value != ph) _phase.value = ph;
  }

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 800;
    return ValueListenableBuilder<Phase>(
      valueListenable: _phase,
      builder: (context, ph, _) {
        final on = ph == Phase.on;
        final busy = ph == Phase.connecting;

        final top = SizedBox(
          height: 92,
          child: Stack(children: [
            const Positioned.fill(child: IgnorePointer(child: HeaderWave())),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Padding(
                padding: const EdgeInsets.only(top: 6, left: 6, right: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TourTarget('home.menu', ProfileButton(onTap: widget.openSettings)),
                  TourTarget('home.premium', IconButton(
                    onPressed: () => snack(context, 'نسخه پریمیوم به‌زودی'),
                    icon: const Icon(Icons.workspace_premium_rounded, color: Color(0xFFFFC53D), size: 26),
                  )),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text('Privpn', style: TextStyle(color: p.text, fontSize: 25, fontWeight: FontWeight.w800, letterSpacing: 0.4)),
                      const SizedBox(width: 10),
                      const PrivpnMark(size: 46),
                    ]),
                  ),
                ]),
              ),
            ),
          ]),
        );

        final statusChip = Directionality(
          textDirection: TextDirection.rtl,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOutCubic,
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(30),
                color: (on ? const Color(0xFF29E07F) : busy ? const Color(0xFFFFC53D) : p.accent2).withOpacity(0.12),
                border: Border.all(color: (on ? const Color(0xFF29E07F) : busy ? const Color(0xFFFFC53D) : p.accent2).withOpacity(0.45)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: on ? const Color(0xFF29E07F) : busy ? const Color(0xFFFFC53D) : p.accent2,
                    boxShadow: [BoxShadow(color: (on ? const Color(0xFF29E07F) : busy ? const Color(0xFFFFC53D) : p.accent2).withOpacity(0.7), blurRadius: 8)],
                  ),
                ),
                const SizedBox(width: 8),
                Text(on && VpnService.I.health.value == 2 ? 'اتصال ناپایدار است' : on ? 'اتصال امن برقرار است' : busy ? 'در حال اتصال…' : 'آماده‌ی اتصال امن',
                    style: TextStyle(color: p.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        );

        Widget featChip(IconData ic, String t) => Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: p.accent2.withOpacity(0.08),
                  border: Border.all(color: p.accent2.withOpacity(0.25)),
                ),
                child: Column(children: [
                  Icon(ic, color: p.accent2, size: 21),
                  const SizedBox(height: 4),
                  Text(t, textAlign: TextAlign.center, style: TextStyle(color: p.text.withOpacity(0.85), fontSize: 11, fontWeight: FontWeight.w600)),
                ]),
              ),
            );
        final features = Directionality(
          textDirection: TextDirection.rtl,
          child: Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Row(children: [
              featChip(Icons.lock_rounded, 'رمزنگاری امن'),
              const SizedBox(width: 8),
              featChip(Icons.bolt_rounded, 'سرعت بالا'),
              const SizedBox(width: 8),
              featChip(Icons.all_inclusive_rounded, 'بدون محدودیت'),
            ]),
          ),
        );

        final brandBlock = Column(children: [TourTarget('home.status', statusChip), TourTarget('home.features', features)]);

        final server = ValueListenableBuilder<Map<String, dynamic>?>(
          valueListenable: Store.config,
          builder: (context, cfg, _) {
            final has = cfg != null;
            final name = has ? cfgTitle(cfg) : 'کانفیگ';
            final exp = has && '${cfg['expires']}'.isNotEmpty ? 'Valid Until: ${cfg['expires']}' : 'Valid Until: —';
            return Column(children: [
              DancingBorderBox(
                enabled: lightDanceEnabled(),
                radius: 20,
                width: 2.2,
                child: Panel(
                  onTap: () => _openLocations(1),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Row(children: [
                      Icon(Icons.storage_rounded, color: p.accent2, size: 42),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                            Flexible(child: Text(name, textDirection: TextDirection.rtl, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w700))),
                            const SizedBox(width: 8),
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: has ? const Color(0xFF29E07F) : Colors.grey,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ]),
                          const SizedBox(height: 5),
                          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                            Text(exp, style: TextStyle(color: p.sub, fontSize: 13)),
                            const SizedBox(width: 8),
                            Container(width: 10, height: 10, decoration: BoxDecoration(color: p.sub.withOpacity(0.6), shape: BoxShape.circle)),
                          ]),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
              if (!has && _loading) const Padding(padding: EdgeInsets.all(10), child: CircularProgressIndicator()),
            ]);
          },
        );

        final connect = SizedBox(
          height: wide ? 330 : 250,
          child: Stack(alignment: Alignment.center, children: [
            Positioned.fill(child: IgnorePointer(child: _Halo(color: on ? const Color(0xFF29E07F) : busy ? const Color(0xFFFFC53D) : p.accent2, strong: on || busy))),
            Positioned.fill(
              child: RepaintBoundary(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: ValueListenableBuilder<bool>(
                    valueListenable: Store.lite,
                    builder: (context, lite, _) => CustomPaint(isComplex: true, willChange: false, painter: GlobePainter(p.accent2, on, lite)),
                  ),
                ),
              ),
            ),
            if (on && kFancy)
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: ValueListenableBuilder<bool>(
                    valueListenable: Store.lite,
                    builder: (_, lite, __) => lite ? const SizedBox.shrink() : const PulseRings(color: Color(0xFF29E07F)),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: SlideSwitch(on: on, busy: busy, onChanged: _toggle),
            ),
          ]),
        );

        final state = Panel(
          margin: const EdgeInsets.only(bottom: 4, top: 0),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Row(children: [
              Container(
                width: 46,
                height: 40,
                decoration: BoxDecoration(
                  color: Color.lerp(p.bg, Colors.black, 0.35),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.accent.withOpacity(0.25)),
                ),
                child: Icon(on ? Icons.check_rounded : Icons.keyboard_double_arrow_right_rounded,
                    color: on ? const Color(0xFF29E07F) : p.accent, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(on ? 'متصل هستید' : 'برای اتصال، سوئیچ را به راست بکشید',
                    textAlign: TextAlign.right,
                    style: TextStyle(color: on ? const Color(0xFF29E07F) : p.text, fontSize: 15)),
              ),
            ]),
          ),
        );

        final qualityButton = Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 4),
          child: Panel(
            onTap: () => showIpQualitySheet(context),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: p.accent.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(Icons.verified_user_rounded, color: p.accent, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('بررسی اصالت و سلامت آی‌پی', style: TextStyle(color: p.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(on ? 'تست نمره تقلب، نوع مسکونی و نشت ویژه آمازون و جمینای' : 'تست نمره سلامت و مشخصات آی‌پی اینترنت فعلی', style: TextStyle(color: p.sub, fontSize: 11)),
                      ],
                    ),
                  ),
                  Icon(Icons.arrow_forward_ios_rounded, color: p.sub.withOpacity(0.6), size: 13),
                ],
              ),
            ),
          ),
        );


        if (!wide) {
          const green = Color(0xFF29E07F);
          final heroColor = on && VpnService.I.health.value == 2 ? const Color(0xFFFF5A5F) : on ? green : busy ? const Color(0xFFFFC53D) : p.accent2;
          final hero = SizedBox(
            height: 230,
            child: Stack(alignment: Alignment.center, children: [
              Positioned.fill(child: IgnorePointer(child: _Halo(color: heroColor, strong: on || busy))),
            ]),
          );

          String hms(int t) => '${(t ~/ 3600).toString().padLeft(2, '0')}:${((t % 3600) ~/ 60).toString().padLeft(2, '0')}:${(t % 60).toString().padLeft(2, '0')}';
          final statusTitle = ValueListenableBuilder<int>(
            valueListenable: VpnService.I.health,
            builder: (_, hl, __) {
              final bad = on && hl == 2;
              final chk = on && hl == 0;
              const red = Color(0xFFFF5A5F);
              return Directionality(
                textDirection: TextDirection.rtl,
                child: Column(children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    child: Text(
                      bad ? 'اتصال ناپایدار' : chk ? 'در حال بررسی اتصال…' : on ? 'متصل شدی' : busy ? 'در حال اتصال…' : 'متصل نیستی',
                      key: ValueKey('$ph$hl'),
                      style: TextStyle(color: bad ? red : on ? green : p.text, fontSize: 30, fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(height: 6),
                  ValueListenableBuilder<VpnStatus>(
                    valueListenable: VpnService.I.status,
                    builder: (_, st, __) => Text(
                      bad ? 'اینترنت از تونل عبور نمی‌کند · دوباره وصل شو' : on ? 'اتصال امن · ${hms(st.seconds)}' : busy ? '' : 'یک لمس تا اینترنت آزاد',
                      style: TextStyle(color: bad ? red : p.sub, fontSize: 15),
                    ),
                  ),
                ]),
              );
            },
          );

          Widget cardIcon(Widget child, {Color? bg}) => Container(
                width: 54,
                height: 54,
                alignment: Alignment.center,
                decoration: BoxDecoration(shape: BoxShape.circle, color: bg ?? p.accent),
                child: child,
              );

          final serverRow = TourTarget(
            'home.server',
            ValueListenableBuilder<Map<String, dynamic>?>(
              valueListenable: Store.config,
              builder: (context, cfg, _) {
                final sid = Store.serverId;
                final auto = cfg == null || sid.isEmpty || sid.startsWith('loc:');
                final code = cfg == null ? '' : '${cfg['code'] ?? ''}';
                final title = auto ? 'خودکار' : cfgTitle(cfg);
                final sub = auto ? 'بهترین سرور را خودمان انتخاب می‌کنیم' : 'سرور انتخاب‌شده';
                return InkWell(
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                  onTap: () => _openLocations(1),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                    child: Directionality(
                      textDirection: TextDirection.rtl,
                      child: Row(children: [
                        auto || code.length != 2
                            ? cardIcon(const Icon(Icons.bolt_rounded, color: Colors.white, size: 28))
                            : cardIcon(Text(flagOf(code), style: const TextStyle(fontSize: 28)), bg: p.bg),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontSize: 19, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 3),
                            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.sub, fontSize: 13.5)),
                          ]),
                        ),
                        Icon(Icons.chevron_left_rounded, color: p.sub, size: 26),
                      ]),
                    ),
                  ),
                );
              },
            ),
          );

          final usageRow = TourTarget(
            'home.features',
            ValueListenableBuilder<Map<String, dynamic>?>(
              valueListenable: Store.config,
              builder: (context, cfg, _) {
                final q = cfg == null ? 0 : (num.tryParse('${cfg['quotaGb']}') ?? 0);
                final exp = cfg == null ? '' : '${cfg['expires'] ?? ''}';
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: Row(children: [
                      SizedBox(
                        width: 54,
                        height: 54,
                        child: Stack(alignment: Alignment.center, children: [
                          CircularProgressIndicator(value: 1, strokeWidth: 5, color: p.accent, backgroundColor: p.border.withOpacity(0.3)),
                          Icon(q > 0 ? Icons.data_usage_rounded : Icons.all_inclusive_rounded, color: p.accent, size: 22),
                        ]),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(q > 0 ? '$q گیگابایت حجم' : 'حجم نامحدود', style: TextStyle(color: p.text, fontSize: 19, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 3),
                          Text(exp.isNotEmpty ? 'اعتبار تا $exp' : 'بدون تاریخ انقضا', style: TextStyle(color: p.sub, fontSize: 13.5)),
                        ]),
                      ),
                    ]),
                  ),
                );
              },
            ),
          );

          final infoCard = Container(
            margin: const EdgeInsets.only(top: 24, bottom: 14),
            decoration: BoxDecoration(
              color: p.card.withOpacity(0.92),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: p.border.withOpacity(0.35)),
            ),
            child: Column(children: [
              serverRow,
              Divider(height: 1, thickness: 1, indent: 16, endIndent: 16, color: p.border.withOpacity(0.25)),
              usageRow,
            ]),
          );

          return Stack(children: [
            Positioned.fill(child: RefreshIndicator(
            onRefresh: _refetch,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
              cacheExtent: 2400,
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
              children: [
                top,
                _Reveal(0, hero),
                _Reveal(1, TourTarget('home.status', statusTitle)),
                const SizedBox(height: 26),
                _Reveal(2, TourTarget('home.connect', Center(child: SlideSwitch(on: on, busy: busy, onChanged: _toggle)))),
                const SizedBox(height: 6),
                _Reveal(3, infoCard),
                _Reveal(4, TourTarget('home.quality', qualityButton)),
              ],
            ),
          )),
            const Positioned.fill(child: ConnectGlassOverlay()),
          ]);
        }
        return Stack(children: [
        Positioned.fill(child: ListView(
          padding: const EdgeInsets.fromLTRB(28, 22, 28, 24),
          children: [
            _Reveal(0, brandBlock),
            const SizedBox(height: 26),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 5, child: Column(children: [_Reveal(2, TourTarget('home.connect', connect)), TourTarget('home.state', state)])),
              const SizedBox(width: 24),
              Expanded(flex: 4, child: Column(children: [_Reveal(1, TourTarget('home.server', server)), const SizedBox(height: 14), _Reveal(4, TourTarget('home.quality', qualityButton))])),
            ]),
          ],
        )),
        const Positioned.fill(child: ConnectGlassOverlay()),
        ]);
      },
    );
  }

  Widget _speed(P p, IconData ic, String v, String l) => Column(mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(ic, color: p.accent2, size: 24),
          const SizedBox(width: 6),
          Text(v, style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 4),
        Text(l, style: TextStyle(color: p.sub, fontSize: 13)),
      ]);
}

class _Halo extends StatefulWidget {
  final Color color;
  final bool strong;
  const _Halo({required this.color, required this.strong});

  @override
  State<_Halo> createState() => _HaloState();
}

class _HaloState extends State<_Halo> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!Store.firstRun || MediaQuery.of(context).disableAnimations) return const SizedBox.shrink();
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = Curves.easeInOut.transform(_c.value);
          final a = (widget.strong ? 0.30 : 0.16) + 0.10 * t;
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                radius: 0.55 + 0.08 * t,
                colors: [widget.color.withOpacity(a), widget.color.withOpacity(0)],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Reveal extends StatelessWidget {
  final int index;
  final Widget child;
  const _Reveal(this.index, this.child);

  @override
  Widget build(BuildContext context) {
    if (!Store.firstRun || MediaQuery.of(context).disableAnimations) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 420 + index * 90),
      curve: Curves.easeOutCubic,
      builder: (context, v, c) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, (1 - v) * 18), child: c),
      ),
      child: child,
    );
  }
}

Future<void> showLocationsSheet(BuildContext context, int tab) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        child: SizedBox(height: MediaQuery.sizeOf(context).height * 0.9, child: LocationsPage(initialTab: tab, sheet: true)),
      ),
    );

class LocationsPage extends StatefulWidget {
  final int initialTab;
  final bool sheet;
  const LocationsPage({super.key, this.initialTab = 1, this.sheet = false});

  @override
  State<LocationsPage> createState() => _LocationsPageState();
}

class _LocationsPageState extends State<LocationsPage> {
  final Map<String, int> _ms = {};
  final Set<String> _rowPinging = {};
  bool _pinging = false;
  bool _busy = false;

  String _tab = 'all';
  bool _searching = false;
  String _query = '';
  final TextEditingController _searchCtl = TextEditingController();
  Set<String> _favs = {};

  @override
  void initState() {
    super.initState();
    try {
      final raw = Store.getStr('favServers');
      if (raw.isNotEmpty) _favs = (jsonDecode(raw) as List).map((e) => '$e').toSet();
    } catch (_) {}
    // پینگ‌های گرفته‌شده در پس‌زمینه (کش) همان اول پر می‌شوند تا همه‌ی کانفیگ‌ها
    // عدد پینگ داشته باشند، نه فقط بعد از زدن دکمه‌ی «تست پینگ».
    for (final e in VpnService.I.pingCache.entries) {
      _ms[e.key] = e.value;
    }
    VpnService.I.pingCacheRev.addListener(_onPingCache);
    unawaited(VpnService.I.startBackgroundPing());
    // پلهای Tor موقع باز شدن بهروز میشوند؛ اگر منبع در دسترس نباشد همان کش/فایل داخلی میماند.
    unawaited(TorBridges.load().then((_) {
      if (mounted && VpnService.I.pingCache.isEmpty) setState(() {});
    }));
  }

  /// تست پینگ پس‌زمینه (یا تست دستیِ صفحه‌های دیگر) که تمام شد، عدد تازه نمایش داده شود.
  void _onPingCache() {
    if (!mounted || _pinging || _rowPinging.isNotEmpty) return;
    final cache = VpnService.I.pingCache;
    var changed = false;
    for (final e in cache.entries) {
      if (_ms[e.key] != e.value) {
        _ms[e.key] = e.value;
        changed = true;
      }
    }
    if (changed) setState(() {});
  }

  @override
  void dispose() {
    VpnService.I.pingCacheRev.removeListener(_onPingCache);
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _toggleFav(String id) async {
    setState(() {
      if (!_favs.add(id)) _favs.remove(id);
    });
    await Store.setStr('favServers', jsonEncode(_favs.toList()));
  }

  Future<void> _pingOne(Map<String, dynamic> c) async {
    final id = '${c['id']}';
    if (_pinging || _rowPinging.contains(id)) return;
    setState(() {
      _rowPinging.add(id);
      _ms.remove(id);
    });
    var ms = -1;
    try {
      ms = await VpnService.I.relayPing('${c['link']}', id: id);
    } catch (_) {
      ms = -1;
    }
    if (!mounted) return;
    setState(() {
      _rowPinging.remove(id);
      _ms[id] = ms;
    });
  }

  Future<void> _pingAll({bool onlySelected = false}) async {
    if (_pinging) return;
    final list = List<Map<String, dynamic>>.from(onlySelected ? Store.candidates() : Store.configs.value);
    if (list.isEmpty) return;
    if (list.length == 1) {
      await _pingOne(list.first);
      return;
    }
    VpnService.I.cancelPings();
    setState(() {
      _pinging = true;
      for (final c in list) {
        _ms.remove('${c['id']}');
      }
    });
    final r = await _runPingTest(context, (ctl) async {
      ctl.total.value = list.length;
      Map<String, dynamic>? best;
      var bestMs = 1 << 30;

      void record(Map<String, dynamic> c, int ms) {
        if (ctl.cancelRequested) return;
        if (Api.validPing(ms) && ms < bestMs) {
          bestMs = ms;
          best = c;
        }
        if (mounted) setState(() => _ms['${c['id']}'] = ms);
      }

      Future<void> runPass(List<Map<String, dynamic>> items, int workers, bool report) async {
        var next = 0;
        Future<void> worker() async {
          while (mounted && !ctl.cancelRequested) {
            final i = next++;
            if (i >= items.length) return;
            final c = items[i];
            var ms = -1;
            try {
              ms = await VpnService.I.relayPing('${c['link']}', id: '${c['id']}');
            } catch (_) {
              ms = -1;
            }
            if (ctl.cancelRequested) return;
            if (report) {
              var nm = cfgTitle(c);
              if (nm.length > 16) nm = nm.substring(0, 16);
              ctl.addPing(PingRes(nm, ms));
            }
            if (ctl.cancelRequested) return;
            record(c, ms);
          }
        }

        await Future.wait([for (var k = 0; k < workers; k++) worker()]);
      }

      final firstBudget = Duration(seconds: list.length * 16 + 30);
      final alive = List<Map<String, dynamic>>.from(list);
      alive.sort((a, b) => list.indexOf(a).compareTo(list.indexOf(b)));
      await runPass(alive, 1, true).timeout(firstBudget, onTimeout: () {});
      if (!ctl.cancelRequested && best == null) {
        final failed = [for (final c in list) if (!Api.validPing(_ms['${c['id']}'] ?? -1)) c];
        if (failed.isNotEmpty) {
          await runPass(failed.take(4).toList(), 1, false).timeout(const Duration(seconds: 40), onTimeout: () {});
        }
      }
      if (ctl.cancelRequested) return 'cancelled';
      final b = best;
      if (b == null) return 'no_valid_ping';
      var code = '${b['code'] ?? ''}';
      var name = '${b['country'] ?? ''}';
      if (code.length != 2) {
        final gc = Store.geoCache[Api.hostOf('${b['link'] ?? ''}')];
        if (gc is List && gc.length == 2) {
          if (name.isEmpty) name = '${gc[0]}';
          code = '${gc[1]}';
        }
      }
      ctl.code = code;
      ctl.name = name;
      ctl.sub = '$bestMs ms';
      return null;
    }, _errText);
    VpnService.I.pingCacheAt = DateTime.now();
    VpnService.I.pingCacheRev.value++;
    if (mounted) {
      setState(() => _pinging = false);
      if (r != null && r != 'cancelled' && r != 'no_valid_ping') {
        _logConnFail('لیست سرورها / تست پینگ و اتصال', r);
        snack(context, _errText(r));
      }
    }
  }

  Future<void> _refresh() async {
    setState(() => _busy = true);
    final ok = await Api.sync();
    if (mounted) {
      setState(() => _busy = false);
      if (!ok) unawaited(Api.logError('لیست سرورها / به‌روزرسانی', 'sync_failed', detail: Api.lastSyncError));
      snack(context, ok ? 'لیست به‌روز شد (${Store.configs.value.length} کانفیگ)' : 'سرور در دسترس نیست؛ کمی بعد دوباره تلاش کن');
    }
  }

  Future<void> _choose(String id, String label, {bool connect = false}) async {
    await Store.setServerId(id);
    Store.applySelection();
    if (!mounted) return;
    if (connect) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      homeConnectRequest.value++;
      return;
    }
    snack(context, 'انتخاب شد: $label');
    Navigator.pop(context);
  }

  void _addCustomConfig(BuildContext context, {Map<String, dynamic>? edit}) {
    final ctl = TextEditingController(text: edit == null ? '' : '${edit['link']}');
    final nameCtl = TextEditingController(text: edit == null ? '' : '${edit['name'] ?? ''}');
    final p = P.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(edit == null ? 'افزودن سرور شخصی' : 'ویرایش سرور شخصی', style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.bold)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('نام (اختیاری):', style: TextStyle(color: p.sub, fontSize: 12)),
              const SizedBox(height: 6),
              TextField(
                controller: nameCtl,
                style: TextStyle(color: p.text, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'سرور من',
                  hintStyle: TextStyle(color: p.sub.withOpacity(0.5)),
                  filled: true,
                  fillColor: p.bg,
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                ),
              ),
              const SizedBox(height: 12),
              Text('لینک یا لینک‌های کانفیگ (vless, vmess, trojan, ss, hy2, tuic, wireguard, proton) یا آدرس اشتراک را پیست کنید:', style: TextStyle(color: p.sub, fontSize: 12)),
              const SizedBox(height: 6),
              TextField(
                controller: ctl,
                maxLines: edit == null ? 5 : 3,
                style: TextStyle(color: p.text, fontSize: 12),
                decoration: InputDecoration(
                  hintText: 'vless://... hy2://... wireguard://... proton://...',
                  hintStyle: TextStyle(color: p.sub.withOpacity(0.5)),
                  filled: true,
                  fillColor: p.bg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 4,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.content_paste_rounded, size: 16),
                    label: const Text('جای‌گذاری'),
                    onPressed: () async {
                      final d = await Clipboard.getData('text/plain');
                      if (d?.text != null) ctl.text = d!.text!.trim();
                    },
                  ),
                  if (edit == null)
                    TextButton.icon(
                      icon: const Icon(Icons.upload_file_rounded, size: 16),
                      label: const Text('انتخاب فایل'),
                      onPressed: () async {
                        Navigator.pop(ctx);
                        await importFromFileFlow(context, onDone: () {
                          if (mounted) setState(() {});
                        });
                      },
                    ),
                  if (edit == null)
                    TextButton.icon(
                      icon: const Icon(Icons.edit_note_rounded, size: 16),
                      label: const Text('ورود دستی'),
                      onPressed: () async {
                        Navigator.pop(ctx);
                        await importManualFlow(context, onDone: () {
                          if (mounted) setState(() {});
                        });
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
          ElevatedButton(
            onPressed: () async {
              var text = ctl.text.trim();
              if (text.isEmpty) return;
              if (edit == null) {
                var found = <String>[];
                if (RegExp(r'^https?://', caseSensitive: false).hasMatch(text) && !text.contains(RegExp(r'\s'))) {
                  found = await linksFromUrl(text);
                } else {
                  found = linksFromContent(text);
                }
                if (found.isEmpty) {
                  snack(context, 'لینک کانفیگ نامعتبر است');
                  return;
                }
                if (found.length > 1 || found.first != text) {
                  final n = await addLinks(found);
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) setState(() {});
                  snack(context, n > 0 ? '$n کانفیگ اضافه شد' : 'این کانفیگ‌ها قبلا اضافه شده‌اند');
                  return;
                }
                text = found.first;
              }
              final info = parseLink(text);
              if (info.outbound == null) {
                snack(context, 'لینک کانفیگ نامعتبر است');
                return;
              }
              final typed = nameCtl.text.trim();
              final name = typed.isNotEmpty ? typed : (info.name.isNotEmpty ? info.name : 'سرور شخصی');
              if (edit == null) {
                final newCfg = {
                  'id': 'custom-${DateTime.now().millisecondsSinceEpoch}',
                  'name': name,
                  'quotaGb': 0,
                  'expires': '',
                  'link': text,
                  'protocol': info.protocol,
                  'transport': info.transport,
                  'country': '',
                  'code': '',
                };
                await Store.addCustom(newCfg);
                await Store.setServerId('${newCfg['id']}');
                Store.applySelection();
                unawaited(Api.fillGeo());
                unawaited(Api.refreshConfigs());
              } else {
                final changedLink = '${edit['link']}' != text;
                final upd = Map<String, dynamic>.from(edit);
                upd['name'] = name;
                upd['link'] = text;
                upd['protocol'] = info.protocol;
                upd['transport'] = info.transport;
                if (changedLink) {
                  upd['country'] = '';
                  upd['code'] = '';
                  VpnService.I.pingCache.remove('${edit['id']}');
                }
                await Store.updateCustom('${edit['id']}', upd);
                if (changedLink) unawaited(Api.fillGeo());
              }
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) setState(() {});
              snack(context, edit == null ? 'کانفیگ اضافه و انتخاب شد' : 'کانفیگ ویرایش شد');
              if (edit != null) _ms.remove('${edit['id']}');
            },
            child: Text(edit == null ? 'افزودن و انتخاب' : 'ذخیره'),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteCustom(Map<String, dynamic> c) async {
    final p = P.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('حذف سرور شخصی', style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.bold)),
        content: Text('«${cfgTitle(c)}» حذف شود؟', style: TextStyle(color: p.sub, fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final id = '${c['id']}';
    if (VpnService.I.status.value.phase == Phase.on && Store.config.value != null && '${Store.config.value!['id']}' == id) {
      await VpnService.I.disconnect();
    }
    await Store.removeCustom(id);
    VpnService.I.pingCache.remove(id);
    _ms.remove(id);
    unawaited(Api.refreshConfigs());
    if (mounted) {
      setState(() {});
      snack(context, 'کانفیگ حذف شد');
    }
  }

  static const Color _kPurple = Color(0xFFB45CFF);
  static const Color _kGreenMs = Color(0xFF29E07F);

  Widget _roundBtn(P p, IconData icon, VoidCallback onTap, {String? tip}) => Tooltip(
        message: tip ?? '',
        child: InkResponse(
          onTap: onTap,
          radius: 24,
          child: Padding(padding: const EdgeInsets.all(6), child: Icon(icon, color: p.accent2, size: 27)),
        ),
      );

  Widget _header(P p) => Padding(
        padding: EdgeInsets.fromLTRB(18, widget.sheet ? 10 : 14, 18, 8),
        child: Column(children: [
          if (widget.sheet)
            Container(width: 46, height: 5, margin: const EdgeInsets.only(bottom: 14), decoration: BoxDecoration(color: p.sub.withOpacity(0.35), borderRadius: BorderRadius.circular(3))),
          Directionality(
            textDirection: TextDirection.rtl,
            child: Row(children: [
              Expanded(child: Text('لوکیشن‌ها', style: TextStyle(color: p.text, fontSize: 24, fontWeight: FontWeight.w800))),
              GestureDetector(
                onTap: () => setState(() => _tab = _tab == 'fav' ? 'all' : 'fav'),
                child: Container(
                  width: 42,
                  height: 42,
                  margin: const EdgeInsets.only(left: 8),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: _tab == 'fav' ? Colors.amber.withOpacity(0.18) : p.card),
                  child: Icon(_tab == 'fav' ? Icons.star_rounded : Icons.star_border_rounded, color: _tab == 'fav' ? Colors.amber : p.sub, size: 22),
                ),
              ),
              GestureDetector(
                onTap: _pinging
                    ? () {
                        _activePing?.cancel();
                        VpnService.I.cancelPings();
                      }
                    : () => _pingAll(),
                child: Container(
                  height: 42,
                  margin: const EdgeInsets.only(left: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(21), color: p.accent.withOpacity(0.16)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(_pinging ? Icons.close_rounded : Icons.speed_rounded, color: p.accent2, size: 18),
                    const SizedBox(width: 6),
                    Text(_pinging ? 'لغو' : 'تست پینگ', style: TextStyle(color: p.accent2, fontWeight: FontWeight.w800, fontSize: 13.5)),
                  ]),
                ),
              ),
              GestureDetector(
                onTap: () => Navigator.maybePop(context),
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: p.card),
                  child: Icon(Icons.close_rounded, color: p.sub, size: 22),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 14),
          Directionality(
            textDirection: TextDirection.rtl,
            child: TextField(
              controller: _searchCtl,
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
              style: TextStyle(color: p.text, fontSize: 15),
              decoration: InputDecoration(
                hintText: 'جست‌وجوی کشور',
                hintStyle: TextStyle(color: p.sub),
                prefixIcon: Icon(Icons.search_rounded, color: p.sub),
                isDense: true,
                filled: true,
                fillColor: p.card,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
              ),
            ),
          ),
        ]),
      );

  Widget _label(P p) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 6),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Row(children: [
            Text('همه‌ی لوکیشن‌ها', style: TextStyle(color: p.sub, fontSize: 13.5, fontWeight: FontWeight.w700)),
            const Spacer(),
            Text('پینگ', style: TextStyle(color: p.sub, fontSize: 13.5, fontWeight: FontWeight.w700)),
          ]),
        ),
      );

  Widget _pingText(P p, String id) {
    final v = _ms[id];
    final Widget w;
    if (_rowPinging.contains(id) || (v == null && _pinging)) {
      w = const PingSpinner(key: ValueKey('spin'));
    } else if (v == null) {
      w = Text('—', key: const ValueKey('none'), style: TextStyle(color: p.sub, fontSize: 15));
    } else if (!Api.validPing(v)) {
      w = const Text('Timeout', key: ValueKey('to'), style: TextStyle(color: _kPurple, fontSize: 16, fontWeight: FontWeight.w800));
    } else {
      w = Text('$v ms', key: ValueKey('ms$v'), style: const TextStyle(color: _kGreenMs, fontSize: 17, fontWeight: FontWeight.w800));
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      transitionBuilder: (c, a) => FadeTransition(opacity: a, child: ScaleTransition(scale: Tween<double>(begin: 0.7, end: 1).animate(a), child: c)),
      child: w,
    );
  }

  Widget _leadIcon(P p, String code, bool timedOut) {
    final hasFlag = code.length == 2 && !timedOut;
    return Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: hasFlag ? p.card : const Color(0xFF2A1F5E),
        border: Border.all(color: p.border.withOpacity(0.6)),
      ),
      child: hasFlag
          ? Text(flagOf(code), style: const TextStyle(fontSize: 26))
          : Icon(timedOut ? Icons.access_time_rounded : Icons.public_rounded, color: const Color(0xFFC9B8FF), size: 25),
    );
  }

  Widget _rowShell(P p, {required bool selected, required Widget child, VoidCallback? onTap, VoidCallback? onLong}) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 2),
        child: Material(
          color: selected ? p.accent.withOpacity(0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            onLongPress: onLong,
            child: Padding(padding: const EdgeInsets.fromLTRB(10, 9, 10, 9), child: child),
          ),
        ),
      );

  Widget _goBtn(P p, VoidCallback onTap) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 38,
          height: 38,
          margin: const EdgeInsets.only(right: 4),
          decoration: BoxDecoration(shape: BoxShape.circle, color: p.accent.withOpacity(0.16)),
          child: Icon(Icons.bolt_rounded, color: p.accent2, size: 21),
        ),
      );

  Widget _autoRow(P p, String sid) {
    final sel = sid.isEmpty || sid.startsWith('loc:');
    return _rowShell(
      p,
      selected: sel,
      onTap: () => _choose('', 'خودکار'),
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Row(children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(shape: BoxShape.circle, color: p.accent),
            child: const Icon(Icons.bolt_rounded, color: Colors.white, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('خودکار', style: TextStyle(color: p.text, fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text('بهترین سرور را خودمان انتخاب می‌کنیم', style: TextStyle(color: p.sub, fontSize: 13)),
            ]),
          ),
          if (sel) Icon(Icons.check_rounded, color: p.accent2, size: 26),
          _goBtn(p, () => _choose('', 'خودکار', connect: true)),
        ]),
      ),
    );
  }

  Widget _cfgRow(P p, Map<String, dynamic> c, String sid) {
    final id = '${c['id']}';
    final code = '${c['code'] ?? ''}';
    final v = _ms[id];
    final timedOut = v != null && !Api.validPing(v);
    final fav = _favs.contains(id);
    final sel = sid == id;
    return _rowShell(
      p,
      selected: sel,
      onTap: () => _choose(id, cfgTitle(c)),
      onLong: () {
        _toggleFav(id);
        snack(context, fav ? 'از علاقه‌مندی‌ها حذف شد' : 'به علاقه‌مندی‌ها اضافه شد');
      },
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Row(children: [
          _leadIcon(p, code, timedOut),
          const SizedBox(width: 14),
          Expanded(
            child: Row(children: [
              Flexible(child: Text(cfgTitle(c), overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w700))),
              if (fav) const Padding(padding: EdgeInsets.only(right: 6), child: Icon(Icons.star_rounded, color: Colors.amber, size: 16)),
            ]),
          ),
          if (Store.isCustom(c))
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => _addCustomConfig(context, edit: c),
              child: Padding(padding: const EdgeInsets.all(5), child: Icon(Icons.edit_rounded, size: 18, color: p.accent2)),
            ),
          // حذف برای همهٔ کانفیگ‌های قابل حذف، نه فقط دستی‌ها —
          // کانفیگ‌های ساخته‌شدهٔ Proton/Windscribe هم باید پاک شوند.
          if (Store.isRemovable(c))
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => _deleteCustom(c),
              child: const Padding(padding: EdgeInsets.all(5), child: Icon(Icons.delete_outline_rounded, size: 19, color: Colors.redAccent)),
            ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _pingOne(c),
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8), child: _pingText(p, id)),
          ),
          if (sel) Icon(Icons.check_rounded, color: p.accent2, size: 24),
          _goBtn(p, () => _choose(id, cfgTitle(c), connect: true)),
        ]),
      ),
    );
  }

  Widget _premiumSoon(P p) => Container(
        margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          gradient: LinearGradient(colors: [p.card.withOpacity(0.95), p.bg.withOpacity(0.9)]),
          border: Border.all(color: p.border.withOpacity(0.7)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 74,
            height: 74,
            decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFF2A1F5E), border: Border.all(color: _kPurple.withOpacity(0.7))),
            child: const Icon(Icons.lock_rounded, color: Color(0xFFC9B8FF), size: 38),
          ),
          const SizedBox(height: 16),
          Text('Premium', style: TextStyle(color: p.text, fontSize: 21, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text('به زودی می‌آید', style: TextStyle(color: p.sub, fontSize: 15, fontWeight: FontWeight.w600)),
        ]),
      );

  Widget _empty(P p, String text) => Padding(
        padding: const EdgeInsets.all(30),
        child: Center(child: Text(text, textAlign: TextAlign.center, style: TextStyle(color: p.sub))),
      );

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return Scaffold(
      backgroundColor: p.bg,
      body: AppBg(
        child: SafeArea(
          top: !widget.sheet,
          child: Column(children: [
            _header(p),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _refresh,
                child: ValueListenableBuilder<List<Map<String, dynamic>>>(
                  valueListenable: Store.configs,
                  builder: (context, list, _) {
                    final sid = Store.serverId;
                    final children = <Widget>[];
                    if (_tab == 'premium') {
                      children.add(_premiumSoon(p));
                    } else if (list.isEmpty) {
                      children.add(_empty(p, 'کانفیگی وجود ندارد؛ بکش پایین تا به‌روز شود'));
                    } else {
                      var shown = List<Map<String, dynamic>>.from(list);
                      if (_tab == 'fav') shown = [for (final c in shown) if (_favs.contains('${c['id']}')) c];
                      if (_query.isNotEmpty) {
                        shown = [
                          for (final c in shown)
                            if (cfgTitle(c).toLowerCase().contains(_query) || '${c['country'] ?? ''}'.toLowerCase().contains(_query)) c
                        ];
                      }
                      int rank(Map<String, dynamic> c) {
                        final v = _ms['${c['id']}'];
                        if (v == null) return 1 << 29;
                        if (!Api.validPing(v)) return 1 << 30;
                        return v;
                      }
                      final idx = {for (var i = 0; i < shown.length; i++) '${shown[i]['id']}': i};
                      shown.sort((a, b) {
                        final r = rank(a).compareTo(rank(b));
                        return r != 0 ? r : idx['${a['id']}']!.compareTo(idx['${b['id']}']!);
                      });
                      if (_tab != 'fav' && _query.isEmpty) children.add(_autoRow(p, sid));
                      children.add(_label(p));
                      if (shown.isEmpty) {
                        children.add(_empty(p, _tab == 'fav' ? 'هنوز علاقه‌مندی‌ای نداری؛ روی یک لوکیشن نگه دار' : 'موردی پیدا نشد'));
                      } else {
                        for (final c in shown) {
                          children.add(_cfgRow(p, c, sid));
                        }
                      }
                    }
                    if (_tab != 'premium') {
                      children.add(_rowShell(
                        p,
                        selected: false,
                        onTap: () => _addCustomConfig(context),
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Row(children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(shape: BoxShape.circle, color: p.card, border: Border.all(color: p.border.withOpacity(0.6))),
                              child: Icon(Icons.add_link_rounded, color: p.accent2, size: 24),
                            ),
                            const SizedBox(width: 12),
                            Expanded(child: Text('افزودن سرور شخصی', style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w700))),
                          ]),
                        ),
                      ));
                    }
                    if (_busy) children.add(const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())));
                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.only(bottom: 24),
                      children: children,
                    );
                  },
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class PinIcon extends StatefulWidget {
  final double size;
  final Color color;
  final bool animate;
  const PinIcon({super.key, this.size = 48, required this.color, this.animate = true});

  @override
  State<PinIcon> createState() => _PinIconState();
}

class _PinIconState extends State<PinIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));

  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: widget.size,
        height: widget.size,
        child: Stack(children: [
          if (widget.animate)
            Positioned.fill(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _c,
                  builder: (_, __) => CustomPaint(painter: _RingPainter(_c.value, widget.color)),
                ),
              ),
            )
          else
            Positioned.fill(child: CustomPaint(painter: _RingPainter(-1, widget.color))),
          Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _PinBodyPainter(widget.color)))),
        ]),
      );
}

class _RingPainter extends CustomPainter {
  final double t;
  final Color color;
  _RingPainter(this.t, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final base = Offset(s / 2, s * 0.88);
    if (t >= 0) {
      for (var i = 0; i < 2; i++) {
        final k = (t + i * 0.5) % 1.0;
        canvas.drawOval(
          Rect.fromCenter(center: base, width: s * (0.2 + 0.7 * k), height: s * (0.08 + 0.2 * k)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = color.withOpacity((1 - k) * 0.8),
        );
      }
    } else {
      canvas.drawOval(
        Rect.fromCenter(center: base, width: s * 0.34, height: s * 0.1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = color.withOpacity(0.5),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.t != t || old.color != color;
}

class _PinBodyPainter extends CustomPainter {
  final Color color;
  _PinBodyPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final cx = s / 2;
    final c = Offset(cx, s * 0.38);
    final r = s * 0.27;
    final body = Path.combine(
      PathOperation.union,
      Path()..addOval(Rect.fromCircle(center: c, radius: r)),
      Path()
        ..moveTo(c.dx - r * 0.88, c.dy + r * 0.45)
        ..lineTo(cx, s * 0.86)
        ..lineTo(c.dx + r * 0.88, c.dy + r * 0.45)
        ..close(),
    );
    canvas.drawPath(
      body,
      Paint()
        ..color = color.withOpacity(0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = s * 0.07,
    );
    canvas.drawPath(
      body,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Colors.white, color, const Color(0xFF1F6FE0)],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(Rect.fromLTWH(0, 0, s, s)),
    );
    canvas.drawCircle(c, r * 0.42, Paint()..color = const Color(0xFF040A1C));
    canvas.drawCircle(c, r * 0.2, Paint()..color = Colors.white.withOpacity(0.9));
  }

  @override
  bool shouldRepaint(covariant _PinBodyPainter old) => old.color != color;
}

const int _kSpark = 40;

List<String> _spd(num b) {
  if (b < 1024) return [b.toInt().toString(), 'B/s'];
  if (b < 1048576) return [(b / 1024).toStringAsFixed(1), 'KB/s'];
  if (b < 1073741824) return [(b / 1048576).toStringAsFixed(2), 'MB/s'];
  return [(b / 1073741824).toStringAsFixed(2), 'GB/s'];
}

class _SparkPainter extends CustomPainter {
  final List<double> dl, ul;
  _SparkPainter(this.dl, this.ul, Listenable repaint) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    var peak = 1.0;
    for (final v in dl) {
      if (v > peak) peak = v;
    }
    for (final v in ul) {
      if (v > peak) peak = v;
    }
    final grid = Paint()
      ..color = Colors.white.withOpacity(0.06)
      ..strokeWidth = 1;
    for (var i = 1; i < 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    void line(List<double> v, Color c) {
      if (v.length < 2) return;
      final path = Path();
      final fill = Path();
      double firstX = 0, lastX = 0;
      for (var i = 0; i < v.length; i++) {
        final x = size.width * (i + (_kSpark - v.length)) / (_kSpark - 1);
        final y = size.height - 4 - (v[i] / peak) * (size.height - 10);
        if (i == 0) {
          firstX = x;
          path.moveTo(x, y);
          fill.moveTo(x, size.height);
          fill.lineTo(x, y);
        } else {
          path.lineTo(x, y);
          fill.lineTo(x, y);
        }
        lastX = x;
      }
      fill.lineTo(lastX, size.height);
      fill.lineTo(firstX, size.height);
      fill.close();
      canvas.drawPath(fill, Paint()..color = c.withOpacity(0.16));
      canvas.drawPath(
        path,
        Paint()
          ..color = c
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }

    line(dl, const Color(0xFF3FA9FF));
    line(ul, const Color(0xFF29E07F));
  }

  @override
  bool shouldRepaint(covariant _SparkPainter old) => true;
}

class ConnPopup extends StatefulWidget {
  const ConnPopup({super.key});

  @override
  State<ConnPopup> createState() => _ConnPopupState();
}

class _ConnPopupState extends State<ConnPopup> {
  bool _closing = false;
  final List<double> _dl = [];
  final List<double> _ul = [];
  final ValueNotifier<int> _rev = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    _push(VpnService.I.status.value);
    VpnService.I.status.addListener(_watch);
  }

  @override
  void dispose() {
    VpnService.I.status.removeListener(_watch);
    _rev.dispose();
    super.dispose();
  }

  void _push(VpnStatus s) {
    _dl.add(s.downSpeed.toDouble());
    _ul.add(s.upSpeed.toDouble());
    if (_dl.length > _kSpark) _dl.removeAt(0);
    if (_ul.length > _kSpark) _ul.removeAt(0);
  }

  void _watch() {
    final s = VpnService.I.status.value;
    if (s.phase == Phase.on) {
      _push(s);
      _rev.value++;
    }
    if (s.phase != Phase.off || _closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final r = ModalRoute.of(context);
      if (r != null && r.isCurrent) Navigator.of(context).pop();
    });
  }

  Widget _tile(P p, IconData ic, Color a, Color b, String label, num speed) {
    final v = _spd(speed);
    return Expanded(
      child: DancingBorderBox(
        enabled: lightDanceEnabled(),
        radius: 20,
        width: 2.2,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [a.withOpacity(0.30), b.withOpacity(0.08)]),
            border: Border.all(color: a.withOpacity(0.45)),
          ),
          child: Column(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(shape: BoxShape.circle, color: a.withOpacity(0.25)),
            child: Icon(ic, color: a, size: 22),
          ),
          const SizedBox(height: 8),
          FittedBox(
            child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              Text(v[0], style: TextStyle(color: p.text, fontSize: 30, fontWeight: FontWeight.w900)),
              const SizedBox(width: 4),
              Text(v[1], style: TextStyle(color: a, fontSize: 13, fontWeight: FontWeight.w700)),
            ]),
          ),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: p.sub, fontSize: 12)),
        ]),
        ),
      ),
    );
  }

  Widget _chip(P p, IconData ic, Color col, String v, String l) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: col.withOpacity(0.09),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: col.withOpacity(0.40)),
          ),
          child: Column(children: [
            Icon(ic, color: col, size: 20),
            const SizedBox(height: 4),
            FittedBox(child: Text(v, textDirection: TextDirection.ltr, style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w800))),
            const SizedBox(height: 1),
            Text(l, style: TextStyle(color: p.sub, fontSize: 11)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    const green = Color(0xFF29E07F);
    const blue = Color(0xFF3FA9FF);
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF0E2350), Color(0xFF071230)]),
            border: Border.all(color: green.withOpacity(0.55), width: 1.3),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 14),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(shape: BoxShape.circle, color: green.withOpacity(0.10), border: Border.all(color: green.withOpacity(0.35))),
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF3DF08E), Color(0xFF0FA862)]),
                  ),
                  child: const Icon(Icons.check_rounded, color: Colors.white, size: 38),
                ),
              ),
              const SizedBox(height: 10),
              const Text('شما متصل شدید', style: TextStyle(color: green, fontSize: 22, fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              ValueListenableBuilder<Geo?>(
                valueListenable: VpnService.I.geo,
                builder: (context, g, _) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.07),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(color: p.border.withOpacity(0.6)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(g == null ? '🌐' : g.flag, style: const TextStyle(fontSize: 22)),
                    const SizedBox(width: 8),
                    Text(g == null ? 'در حال تشخیص لوکیشن...' : g.country, style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
              const SizedBox(height: 14),
              ValueListenableBuilder<VpnStatus>(
                valueListenable: VpnService.I.status,
                builder: (context, s, _) => Directionality(
                  textDirection: TextDirection.ltr,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Row(children: [
                      _tile(p, Icons.arrow_downward_rounded, blue, const Color(0xFF1F6FE0), 'دانلود', s.downSpeed),
                      const SizedBox(width: 10),
                      _tile(p, Icons.arrow_upward_rounded, green, const Color(0xFF0B8F52), 'آپلود', s.upSpeed),
                    ]),
                    const SizedBox(height: 10),
                    Container(
                      height: 88,
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.22),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: p.border.withOpacity(0.45)),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: RepaintBoundary(child: CustomPaint(painter: _SparkPainter(_dl, _ul, _rev))),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(children: [
                      _chip(p, Icons.download_done_rounded, blue, fmtBytes(s.down), 'مجموع دانلود'),
                      const SizedBox(width: 8),
                      _chip(p, Icons.upload_rounded, green, fmtBytes(s.up), 'مجموع آپلود'),
                      const SizedBox(width: 8),
                      _chip(p, Icons.timer_rounded, Colors.amber, fmtDuration(s.seconds), 'زمان'),
                    ]),
                  ]),
                ),
              ),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.redAccent,
                      side: const BorderSide(color: Colors.redAccent),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                    ),
                    onPressed: () => VpnService.I.disconnect(),
                    child: const Text('قطع اتصال', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: p.accent,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                    ),
                    onPressed: () => Navigator.pop(context),
                    child: const Text('بستن', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------//
//  صفحهٔ «موتورهای اتصال»: هسته‌ها/پروتکل‌هایی که اپ با آن‌ها کانفیگ را وصل می‌کند
// ---------------------------------------------------------------------------
class EnginesPage extends StatefulWidget {
  const EnginesPage({super.key});

  @override
  State<EnginesPage> createState() => _EnginesPageState();
}

class _EnginesPageState extends State<EnginesPage> with WidgetsBindingObserver {
  /// بعد از باز شدن صفحهٔ ثبت‌نام Proton در مرورگر، با برگشتن به اپ
  /// صفحهٔ ورود خودکار باز شود (ثبت‌نام کردی ← ورود بدون قدم دستی).
  bool _afterSignup = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _afterSignup && mounted) {
      _afterSignup = false;
      _goProtonLogin();
    }
  }

  /// چند کانفیگ Tor: هر گروه پل‌های جداگانه ای می‌زند.
  /// فهرست گروه‌ها و تعداد در `TorBridges.groups` / `TorBridges.groupCount()` است
  /// (پیشفرض ۶ گروه؛ ساخت خودکار هم بعد از نصب/به‌روزرسانی انجام می‌شود).
  Future<void> _addTor({bool refresh = false}) async {
    await TorBridges.load(force: refresh);
    final count = TorBridges.groupCount().clamp(1, TorBridges.groups.length);
    final added = <String>[];
    for (final g in TorBridges.groups.take(count)) {
      final link = 'tor://${g.key}#${g.name}';
      if (Store.customConfigs.any((e) => '${e['link']}' == link)) continue;
      await Store.addCustom(<String, dynamic>{
        'id': 'custom-tor-${g.key}',
        'name': g.name,
        'quotaGb': 0,
        'expires': '',
        'link': link,
        'protocol': 'tor',
        'transport': 'tcp',
        'country': 'Tor Network',
        'code': '',
      });
      added.add(g.name);
    }
    if (mounted) {
      snack(context, refresh
          ? 'پلها تازه شدند (${TorBridges.lastCount} پل) • ${added.isEmpty ? 'همه گروهها از قبل بودند' : '${added.length} گروه اضافه شد'}'
          : added.isEmpty ? 'کانفیگهای Tor از قبل اضافه شدهاند' : '${added.length} کانفیگ Tor اضافه شد');
    }
  }

  // ------------------------------------------------ Proton VPN (اکانت + کانفیگ)
  bool _busyProton = false;

  Future<void> _goProtonLogin() async {
    final n = await Navigator.push<dynamic>(
      context,
      MaterialPageRoute(
        builder: (_) => ProtonLoginPage(
          // دکمهٔ «پروکسی» داخل صفحهٔ ورود، مستقیم صفحهٔ پروکسی را باز می‌کند
          onOpenProxy: () async {
            await Navigator.push<void>(context,
                MaterialPageRoute(builder: (_) => const AdvancedPage()));
          },
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (n is int) snack(context, '$n کانفیگ Proton اضافه شد');
  }

  Future<void> _fetchProton() async {
    setState(() => _busyProton = true);
    try {
      final n = await ProtonApi.fetchConfigs();
      if (mounted) snack(context, '$n کانفیگ Proton دریافت شد');
    } catch (e) {
      if (mounted) snack(context, '$e');
    } finally {
      if (mounted) setState(() => _busyProton = false);
    }
  }

  Future<void> _protonLogout() async {
    await ProtonApi.logout();
    if (mounted) setState(() {});
  }

  /// حذف همهٔ کانفیگ‌های ساخته‌شدهٔ یک موتور (`proton-` / `windscribe-`).
  Future<void> _purgeProvider(String prefix, String label) async {
    final p = P.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('حذف کانفیگ‌های $label',
            style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.bold)),
        content: Text(
            'همهٔ کانفیگ‌های ساخته‌شدهٔ $label حذف شوند؟ بعداً با «دریافت کانفیگ‌ها» دوباره ساخته می‌شوند.',
            style: TextStyle(color: p.sub, fontSize: 13, height: 1.6)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('انصراف')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final n = await Store.removeByPrefix(prefix);
    if (!mounted) return;
    setState(() {});
    snack(context, n == 0 ? 'کانفیگی برای حذف نبود' : '$n کانفیگ $label حذف شد');
  }

  // ------------------------------------------------- Windscribe (اکانت)
  bool _busyWs = false;

  Future<void> _goWsLogin() async {
    final n = await Navigator.push<dynamic>(
      context,
      MaterialPageRoute(
        builder: (_) => WindscribeLoginPage(
          onOpenProxy: () async {
            await Navigator.push<void>(context,
                MaterialPageRoute(builder: (_) => const AdvancedPage()));
          },
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    if (n is int) snack(context, '$n کانفیگ Windscribe اضافه شد');
  }

  Future<void> _fetchWs() async {
    setState(() => _busyWs = true);
    try {
      final n = await WindscribeApi.fetchConfigs();
      if (mounted) snack(context, '$n کانفیگ Windscribe دریافت شد');
    } catch (e) {
      if (mounted) snack(context, '$e');
    } finally {
      if (mounted) setState(() => _busyWs = false);
    }
  }

  Future<void> _wsLogout() async {
    await WindscribeApi.logout();
    if (mounted) setState(() {});
  }

  Future<void> _askTorCount() async {
    final p = P.of(context);
    const opts = [6, 10, 15, 20];
    final current = TorBridges.groupCount();
    var pick = opts.contains(current) ? current : 6;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.card,
        title: Text('تعداد کانفیگ Tor', style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w800)),
        content: StatefulBuilder(builder: (ctx, setState) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('هر کانفیگ از گروه پل متفاوتی استفاده میکند؛ هرچه بیشتر، مسیرهای متنوع‌تر. پیشنهاد: ۶ کانفیگ.', style: TextStyle(color: p.sub, fontSize: 12.5, height: 1.6)),
            const SizedBox(height: 14),
            for (final n in opts)
              RadioListTile<int>(
                value: n, groupValue: pick, activeColor: p.accent,
                onChanged: (v) => setState(() => pick = v ?? pick),
                title: Text('$n کانفیگ', style: TextStyle(color: p.text, fontSize: 14)),
              ),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('لغو')),
          FilledButton(onPressed: () async {
            await TorBridges.setGroupCount(pick);
            Navigator.pop(ctx);
            await _addTor(refresh: true);
          }, child: const Text('ذخیره و اضافه کردن')),
        ],
      ),
    );
  }

  Widget _chip(P p, String s) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: p.bg,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: p.border),
        ),
        child: Text('$s://', textDirection: TextDirection.ltr, style: TextStyle(color: p.accent2, fontSize: 11.5, fontWeight: FontWeight.w700)),
      );

  Widget _card(P p, CoreDef c) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: p.card,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: p.border.withOpacity(0.5)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(shape: BoxShape.circle, color: p.accent.withOpacity(0.14)),
              child: Icon(Icons.memory_rounded, color: c.enabled ? p.accent2 : p.sub, size: 21),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.name, style: TextStyle(color: p.text, fontSize: 15.5, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(c.note.isEmpty ? 'موتور اتصال' : c.note, style: TextStyle(color: p.sub, fontSize: 11.5, height: 1.5)),
              ]),
            ),
            Icon(c.enabled ? Icons.check_circle_rounded : Icons.cancel_rounded, color: c.enabled ? const Color(0xFF29E07F) : p.sub, size: 20),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [for (final s in c.schemes) _chip(p, s)]),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final list = Cores.all;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: p.bg,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          iconTheme: IconThemeData(color: p.text),
          title: Text('موتورهای اتصال', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 18)),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
          children: [
            // ---------- موتور Tor + WebTunnel ----------
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.card,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFF3D7BFF).withOpacity(0.45)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF3D7BFF)),
                    child: const Icon(Icons.public, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Tor + WebTunnel (ضد فیلتر)', style: TextStyle(color: p.text, fontSize: 15.5, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text('با پل‌های WebTunnel از فیلترینگ عبور می‌کند؛ بدون تنظیم، رایگان و بدون حساب.',
                          style: TextStyle(color: p.sub, fontSize: 11.5, height: 1.5)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: SizedBox(height: 46, child: FilledButton(
                    onPressed: _addTor,
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF3D7BFF), foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                    child: const Text('افزودن کانفیگها', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                  ))),
                  const SizedBox(width: 8),
                  Expanded(child: SizedBox(height: 46, child: OutlinedButton(
                    onPressed: _askTorCount,
                    style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF7FB2FF), side: const BorderSide(color: Color(0xFF3D7BFF)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                    child: const Text('تعداد / تازه کردن پلها', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                  ))),
                ]),
              ]),
            ),
            // ---------- Proton VPN (اکانت + کانفیگ WireGuard) ----------
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.card,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFF8B5CF6).withOpacity(0.45)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF8B5CF6)),
                    child: const Icon(Icons.verified_user, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Proton VPN (با اکانت خودت)', style: TextStyle(color: p.text, fontSize: 15.5, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text('ثبت‌نام رایگان، وارد شو؛ کانفیگ‌های WireGuardِ بهترین سرورها خودکار ساخته و اضافه می‌شوند.',
                          style: TextStyle(color: p.sub, fontSize: 11.5, height: 1.5)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 12),
                // تعداد کانفیگ: ۶ / ۱۰ / ۱۵ / ۲۰ (ذخیره میشود و بعد از ورود اعمال میشود)
                Wrap(
                  spacing: 6,
                  children: [
                    const Text('تعداد کانفیگ:',
                        style: TextStyle(color: Color(0xFFC4B5FD), fontSize: 12, fontWeight: FontWeight.w700)),
                    for (final n in ProtonApi.configCounts)
                      ChoiceChip(
                        label: Text('$n', style: const TextStyle(fontSize: 12)),
                        selected: ProtonApi.configCount == n,
                        onSelected: (_) async {
                          await ProtonApi.setConfigCount(n);
                          if (mounted) setState(() {});
                          if (!mounted) return;
                          // انتخاب بلافاصله اعمال شود: اگر ورود شده باشد همین
                          // حالا کانفیگ‌ها با همین تعداد ساخته می‌شوند.
                          if (ProtonApi.session == null) {
                            snack(context,
                                'تعداد کانفیگ روی $n تنظیم شد — بعد از ورود اعمال می‌شود');
                          } else {
                            snack(context, 'دریافت $n کانفیگ Proton…');
                            await _fetchProton();
                          }
                        },
                        selectedColor: const Color(0xFF8B5CF6),
                        backgroundColor: const Color(0xFF141A28),
                        labelStyle: const TextStyle(color: Colors.white),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                if (ProtonApi.session == null)
                  Row(children: [
                    Expanded(child: SizedBox(height: 46, child: FilledButton(
                      onPressed: () async {
                        // مرورگر باز می‌شود؛ با برگشتن به اپ، صفحهٔ ورود خودکار
                        _afterSignup = true;
                        final opened = await startProtonSignUp(context);
                        if (!opened && mounted) _afterSignup = false;
                      },
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF8B5CF6), foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                      child: const Text('ثبت‌نام رایگان', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                    ))),
                    const SizedBox(width: 8),
                    Expanded(child: SizedBox(height: 46, child: OutlinedButton(
                      onPressed: _goProtonLogin,
                      style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFC4B5FD), side: const BorderSide(color: Color(0xFF8B5CF6)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                      child: const Text('ورود با اکانت', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                    ))),
                  ])
                else ...[
                  Row(children: [
                    Expanded(child: SizedBox(height: 46, child: FilledButton(
                      onPressed: _busyProton ? null : _fetchProton,
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF8B5CF6), foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                      child: _busyProton
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Text('دریافت کانفیگ‌ها', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                    ))),
                    const SizedBox(width: 8),
                    Expanded(child: SizedBox(height: 46, child: OutlinedButton(
                      onPressed: _protonLogout,
                      style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFF87171), side: const BorderSide(color: Color(0xFF7F1D1D)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                      child: const Text('خروج از حساب', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                    ))),
                  ]),
                  const SizedBox(height: 8),
                  Text('ورود شده: ${ProtonApi.username}', style: const TextStyle(color: Color(0xFFC4B5FD), fontSize: 12)),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: () => _purgeProvider('proton-', 'Proton'),
                      icon: const Icon(Icons.delete_outline_rounded, size: 16, color: Colors.redAccent),
                      label: const Text('حذف همهٔ کانفیگ‌های ساخته‌شدهٔ Proton',
                          style: TextStyle(color: Colors.redAccent, fontSize: 12.5)),
                    ),
                  ),
                ],
              ]),
            ),
            // ---------- Windscribe (اکانت + کانفیگ WireGuard) ----------
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.card,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFF22C55E).withOpacity(0.45)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF16A34A)),
                    child: const Icon(Icons.wifi_tethering, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Windscribe (با اکانت خودت)', style: TextStyle(color: p.text, fontSize: 15.5, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text('ثبت‌نام رایگان، وارد شو؛ کانفیگ‌های WireGuardِ سرورهای رایگان خودکار ساخته و اضافه می‌شوند.',
                          style: TextStyle(color: p.sub, fontSize: 11.5, height: 1.5)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  children: [
                    const Text('تعداد کانفیگ:',
                        style: TextStyle(color: Color(0xFF86EFAC), fontSize: 12, fontWeight: FontWeight.w700)),
                    for (final n in WindscribeApi.configCounts)
                      ChoiceChip(
                        label: Text('$n', style: const TextStyle(fontSize: 12)),
                        selected: WindscribeApi.configCount == n,
                        onSelected: (_) async {
                          await WindscribeApi.setConfigCount(n);
                          if (mounted) setState(() {});
                          if (!mounted) return;
                          if (!WindscribeApi.loggedIn) {
                            snack(context,
                                'تعداد کانفیگ روی $n تنظیم شد — بعد از ورود اعمال می‌شود');
                          } else {
                            snack(context, 'دریافت $n کانفیگ Windscribe…');
                            await _fetchWs();
                          }
                        },
                        selectedColor: const Color(0xFF16A34A),
                        backgroundColor: const Color(0xFF141A28),
                        labelStyle: const TextStyle(color: Colors.white),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                if (!WindscribeApi.loggedIn)
                  Row(children: [
                    Expanded(child: SizedBox(height: 46, child: FilledButton(
                      onPressed: () => startWindscribeSignUp(context),
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                      child: const Text('ثبت‌نام رایگان', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                    ))),
                    const SizedBox(width: 8),
                    Expanded(child: SizedBox(height: 46, child: OutlinedButton(
                      onPressed: _goWsLogin,
                      style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF86EFAC), side: const BorderSide(color: Color(0xFF22C55E)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                      child: const Text('ورود با اکانت', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                    ))),
                  ])
                else ...[
                  Row(children: [
                    Expanded(child: SizedBox(height: 46, child: FilledButton(
                      onPressed: _busyWs ? null : _fetchWs,
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF16A34A), foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                      child: _busyWs
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Text('دریافت کانفیگ‌ها', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                    ))),
                    const SizedBox(width: 8),
                    Expanded(child: SizedBox(height: 46, child: OutlinedButton(
                      onPressed: _wsLogout,
                      style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFF87171), side: const BorderSide(color: Color(0xFF7F1D1D)), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                      child: const Text('خروج از حساب', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                    ))),
                  ]),
                  const SizedBox(height: 8),
                  Text('ورود شده: ${WindscribeApi.session?.username ?? ''}', style: const TextStyle(color: Color(0xFF86EFAC), fontSize: 12)),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: () => _purgeProvider('windscribe-', 'Windscribe'),
                      icon: const Icon(Icons.delete_outline_rounded, size: 16, color: Colors.redAccent),
                      label: const Text('حذف همهٔ کانفیگ‌های ساخته‌شدهٔ Windscribe',
                          style: TextStyle(color: Colors.redAccent, fontSize: 12.5)),
                    ),
                  ),
                ],
              ]),
            ),
            const SizedBox(height: 16),
            Text('موتورهای در دسترس', style: TextStyle(color: p.sub, fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Text(
              'هر لینک کانفیگ با اولین موتوری که پروتکلش را بلد باشد وصل می‌شود. موتورهایی که ادمین غیرفعال کرده باشد اینجا خاکستری می‌شوند. برای استفاده، کافی است کانفیگی با پروتکل مربوطه (مثلاً hy2://) داشته باشید.',
              style: TextStyle(color: p.sub, fontSize: 12.5, height: 1.7),
            ),
            const SizedBox(height: 14),
            for (final c in list) _card(p, c),
            if (list.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 30),
                child: Text('هیچ موتوری در دسترس نیست', textAlign: TextAlign.center, style: TextStyle(color: p.sub, fontSize: 13)),
              ),
          ],
        ),
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String _serverLabel() {
    final sid = Store.serverId;
    if (sid.isEmpty) return 'بهترین سرور نزدیک شما';
    if (sid.startsWith('loc:')) {
      final l = Store.locations().where((e) => e['key'] == sid.substring(4));
      if (l.isNotEmpty) return '${flagOf('${l.first['code']}')} ${l.first['country']}';
    }
    return 'انتخاب دستی';
  }

  /// خلاصه‌ای از موتورهای فعال برای زیرعنوان تنظیمات
  String _enginesLabel() {
    final n = Cores.all;
    if (n.isEmpty) return 'هیچ موتوری فعال نیست';
    final names = [for (final c in n) c.name];
    return names.length <= 4 ? names.join('، ') : '${names.take(4).join('، ')} و ${names.length - 4} تای دیگر';
  }

  String _themeLabel() {
    switch (Store.themeMode.value) {
      case ThemeMode.light:
        return 'روشن';
      case ThemeMode.system:
        return 'هماهنگ با سیستم';
      default:
        return 'تاریک';
    }
  }

  void _pickTheme() {
    final p = P.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (ctx) {
        final mode = Store.themeMode.value;
        Widget opt(ThemeMode m, IconData ic, String t, Color col) => STile(
              icon: ic,
              iconColor: col,
              title: t,
              onTap: () async {
                await Store.setTheme(m);
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) setState(() {});
              },
              trailing: Icon(mode == m ? Icons.radio_button_checked : Icons.radio_button_off, color: mode == m ? p.accent2 : p.sub, size: 26),
            );
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 10),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('ظاهر برنامه', style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              opt(ThemeMode.dark, Icons.dark_mode_rounded, 'حالت تاریک', const Color(0xFF5B5FE6)),
              opt(ThemeMode.light, Icons.light_mode_rounded, 'حالت روشن', const Color(0xFFFFA726)),
              opt(ThemeMode.system, Icons.phone_android_rounded, 'هماهنگ با سیستم', const Color(0xFF00A3BF)),
            ]),
          ),
        );
      },
    );
  }

  void _editName() {
    final p = P.of(context);
    final ctl = TextEditingController(text: Store.userName.value);
    showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: p.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: Text('نام شما', style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w800)),
          content: TextField(
            controller: ctl,
            autofocus: true,
            maxLength: 24,
            style: TextStyle(color: p.text, fontSize: 16),
            decoration: InputDecoration(
              counterText: '',
              hintText: 'نام شما',
              hintStyle: TextStyle(color: p.sub.withOpacity(0.7)),
              filled: true,
              fillColor: p.bg,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text('انصراف', style: TextStyle(color: p.sub))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: p.accent),
              onPressed: () async {
                if (ctl.text.trim().isNotEmpty) await Store.setUserName(ctl.text);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openGuide() async {
    final a = await showIntroPicker(context);
    if (a == null || !mounted) return;
    final nav = Navigator.of(context);
    nav.pop();
    await Future<void>.delayed(const Duration(milliseconds: 450));
    await Tour.launch?.call(a.anim, a.buddy);
  }

  Widget _profile(P p) {
    return ValueListenableBuilder<String>(
      valueListenable: Store.userName,
      builder: (context, name, _) => SCard(children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () async {
              await Navigator.push(context, adaptiveRoute((_) => const ProfilePage()));
              if (mounted) setState(() {});
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: Row(children: [
                  Expanded(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(name.isEmpty ? 'کاربر PRIVPN' : name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontSize: 20, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text('پروفایل · آمار، گاوصندوق بکاپ و گزینه‌های شخصی', style: TextStyle(color: p.sub, fontSize: 13)),
                      const SizedBox(height: 2),
                      Text('Version $kAppVersion', textDirection: TextDirection.ltr, style: TextStyle(color: p.accent2, fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                  Icon(Icons.chevron_left_rounded, color: p.sub, size: 28),
                ]),
              ),
            ),
          ),
        ),
        STile(
          icon: Icons.lock_rounded,
          iconColor: const Color(0xFF14B87D),
          title: 'گاوصندوق PRIVPN',
          subtitle: 'کد بکاپ تنظیمات و پروفایل؛ با آن همه‌چیز برمی‌گردد',
          onTap: () async {
            await Navigator.push(context, adaptiveRoute((_) => const ProfilePage()));
            if (mounted) setState(() {});
          },
        ),
        STile(
          icon: Icons.pets_rounded,
          iconColor: const Color(0xFFFF4FA3),
          title: 'راهنما',
          subtitle: 'انتخاب راهنما و آموزش قدم‌به‌قدم',
          onTap: _openGuide,
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return SettingsScaffold(title: 'تنظیمات', children: [
      _profile(p),
      const SSection('کانفیگ و اتصال'),
      SCard(children: [
        ValueListenableBuilder<Map<String, dynamic>?>(
          valueListenable: Store.config,
          builder: (context, cfg, _) => STile(
            icon: Icons.storage_rounded,
            iconColor: const Color(0xFF3D7BFF),
            title: cfg == null ? 'کانفیگ' : cfgTitle(cfg),
            subtitle: cfg != null && '${cfg['expires']}'.isNotEmpty ? 'اعتبار: ${cfg['expires']}' : 'دریافت نشده',
            onTap: () => Navigator.push(context, adaptiveRoute((_) => const LocationsPage(initialTab: 1))),
          ),
        ),
        STile(
          icon: Icons.bolt_rounded,
          iconColor: const Color(0xFFFFA726),
          title: 'اتصال خودکار',
          subtitle: 'هنگام ورود: تست پینگ همه‌ی کانفیگ‌ها و اتصال به کمترین',
          trailing: SToggle(
              value: Store.getBool('autoConnect', false),
              onChanged: (v) async {
                await Store.setBool('autoConnect', v);
                setState(() {});
              }),
        ),
        STile(
          icon: Icons.call_split_rounded,
          iconColor: const Color(0xFF0891B2),
          title: 'تونل‌سازی جداگانه',
          subtitle: 'انتخاب برنامه‌هایی که از VPN رد می‌شوند',
          value: AppTunnel.modeLabel,
          onTap: () async {
            await Navigator.push(context, adaptiveRoute((_) => const TunnelPage()));
            if (mounted) setState(() {});
          },
        ),
        STile(
          icon: Icons.public_rounded,
          iconColor: const Color(0xFF00A3BF),
          title: 'انتخاب سرور دلخواه',
          subtitle: _serverLabel(),
          onTap: () async {
            await Navigator.push(context, adaptiveRoute((_) => const LocationsPage()));
            if (mounted) setState(() {});
          },
        ),
        STile(
          icon: Icons.memory_rounded,
          iconColor: const Color(0xFF00A3BF),
          title: 'موتورهای اتصال',
          subtitle: _enginesLabel(),
          onTap: () => Navigator.push(context, adaptiveRoute((_) => const EnginesPage())),
        ),
      ]),
      const SSection('عمومی'),
      SCard(children: [
        STile(
          icon: Icons.contrast_rounded,
          iconColor: const Color(0xFF00A3BF),
          title: 'ظاهر',
          value: _themeLabel(),
          onTap: _pickTheme,
        ),
        STile(
          icon: Icons.notifications_rounded,
          iconColor: const Color(0xFFFFA726),
          title: 'اعلان اتصال',
          subtitle: 'پنجره‌ی کوچک بعد از برقراری اتصال',
          trailing: SToggle(
              value: Store.getBool('notif', true),
              onChanged: (v) async {
                await Store.setBool('notif', v);
                setState(() {});
              }),
        ),
        STile(
          icon: Icons.system_update_rounded,
          iconColor: const Color(0xFF5B5FE6),
          title: 'به‌روزرسانی',
          subtitle: 'Update',
          onTap: () => Navigator.push(context, adaptiveRoute((_) => const UpdatePage())),
        ),
        STile(
          icon: Icons.tune_rounded,
          iconColor: const Color(0xFF8E8E93),
          title: 'تنظیمات پیشرفته',
          onTap: () => Navigator.push(context, adaptiveRoute((_) => const AdvancedPage())),
        ),
      ]),
    ]);
  }
}

class AdvancedPage extends StatefulWidget {
  const AdvancedPage({super.key});

  @override
  State<AdvancedPage> createState() => _AdvancedPageState();
}

class _AdvancedPageState extends State<AdvancedPage> {
  // ---------------- پشتیبان کانفیگ‌ها روی کلودفلر ----------------
  final _cfTokenCtl = TextEditingController(text: Store.cfToken);
  final _cfLinksCtl = TextEditingController();
  String _cfStep = '';
  bool _cfBusy = false;

  @override
  void dispose() {
    _cfTokenCtl.dispose();
    _cfLinksCtl.dispose();
    super.dispose();
  }

  /// توکن فعلی؛ اگر در فیلد نیست از ذخیرهٔ دستگاه خوانده می‌شود (بعد از بستن
  /// و باز کردن اپ فیلد خالی است ولی توکن ذخیره شده — قبلاً انتشار/ساخت با
  /// «اول توکن را وارد کن» رد می‌شد در حالی که توکن ذخیره بود).
  String _cfTok() {
    final t = _cfTokenCtl.text.trim();
    return t.isNotEmpty ? t : Store.cfToken;
  }

  /// موجودی واقعی KV را از خودِ ورکر می‌خواند (همان چیزی که کاربران می‌بینند)
  Future<void> _cfCheck() async {
    final url = Store.cfConfigUrl;
    if (url.isEmpty) {
      snack(context, 'اول آدرس پشتیبان را بساز یا وارد کن');
      return;
    }
    setState(() => _cfBusy = true);
    try {
      final rows = await CfConfig.fetchList(url, timeout: 12);
      final bad = rows.where((r) => '${r['link'] ?? ''}'.trim().isEmpty).length;
      if (!mounted) return;
      snack(context, rows.isEmpty
          ? 'ورکر جواب می‌دهد ولی لیست خالی است (هیچ کانفیگی منتشر نشده)'
          : '${rows.length} کانفیگ روی ورکر هست${bad > 0 ? ' • $bad مورد لینک خالی دارد' : ''} ✓');
    } catch (e) {
      if (mounted) snack(context, 'خواندن از ورکر ناموفق: $e');
    } finally {
      if (mounted) setState(() => _cfBusy = false);
    }
  }

  /// ساخت/به‌روزرسانی فضای KV + ورکر خواننده و ذخیرهٔ آدرس عمومی
  Future<void> _cfBuild() async {
    if (_cfBusy) return;
    final token = _cfTok();
    if (token.isEmpty) {
      snack(context, 'اول توکن API کلودفلر را وارد کن');
      return;
    }
    setState(() {
      _cfBusy = true;
      _cfStep = 'شروع...';
    });
    try {
      final acc = await CfConfig.accountId(token);
      if (mounted) setState(() => _cfStep = 'ساخت فضای ذخیره...');
      final ns = Store.cfNs.isNotEmpty ? Store.cfNs : await CfConfig.ensureNamespace(token, acc);
      final url = await CfConfig.deploy(token, acc, ns, onStep: (s) {
        if (mounted) setState(() => _cfStep = s);
      });
      await Store.setCfAccount(acc);
      await Store.setCfNs(ns);
      await Store.setCfConfigUrl(url);
      await Store.setCfToken(token);
      if (mounted) setState(() => _cfStep = 'ساخته شد ✓');
      if (mounted) snack(context, 'پشتیبان ساخته شد؛ آدرس ذخیره شد');
    } catch (e) {
      if (mounted) setState(() => _cfStep = 'ناموفق');
      if (mounted) snack(context, '$e');
    } finally {
      if (mounted) setState(() => _cfBusy = false);
    }
  }

  /// انتشار لیست سرورهای همین دستگاه در فضای KV
  Future<void> _cfPublish() async {
    if (_cfBusy) return;
    final token = _cfTok();
    if (token.isEmpty) {
      snack(context, 'اول توکن API کلودفلر را وارد کن');
      return;
    }
    final rows = Store.serverConfigs;
    if (rows.isEmpty) {
      snack(context, 'لیست سرور خالی است؛ اول کانفیگ اضافه کن');
      return;
    }
    setState(() => _cfBusy = true);
    try {
      final acc = await CfConfig.accountId(token);
      final ns = Store.cfNs.isNotEmpty ? Store.cfNs : await CfConfig.ensureNamespace(token, acc);
      await Store.setCfAccount(acc);
      await Store.setCfNs(ns);
      await Store.setCfToken(token);
      final out = [
        for (final c in rows)
          {
            'id': '${c['id']}',
            'name': '${c['name'] ?? ''}',
            'quota_gb': c['quotaGb'] ?? 0,
            'expires': '${c['expires'] ?? ''}',
            'link': '${c['link'] ?? ''}',
            'protocol': '${c['protocol'] ?? ''}',
            'transport': '${c['transport'] ?? ''}',
            'country': '${c['country'] ?? ''}',
            'code': '${c['code'] ?? ''}',
          },
      ];
      await CfConfig.publish(token, acc, ns, out);
      if (mounted) snack(context, '${out.length} کانفیگ منتشر شد ✓');
    } catch (e) {
      if (mounted) snack(context, '$e');
    } finally {
      if (mounted) setState(() => _cfBusy = false);
    }
  }

  /// افزودن دستی لینک‌ها به لیست سرور + انتشار خودکار
  Future<void> _cfAddAndPublish() async {
    final links = extractLinks(_cfLinksCtl.text);
    if (links.isEmpty) {
      snack(context, 'لینک معتبری پیدا نشد (vless://، hy2://، proton:// ...)');
      return;
    }
    final ts = DateTime.now().millisecondsSinceEpoch;
    final fresh = [
      for (var i = 0; i < links.length; i++)
        {
          'id': 'cf-$ts-$i',
          'name': '',
          'quotaGb': 0,
          'expires': '',
          'link': links[i],
          'protocol': '',
          'transport': '',
          'country': '',
          'code': '',
        },
    ];
    await Store.setConfigs([...Store.serverConfigs, ...fresh]);
    _cfLinksCtl.clear();
    if (mounted) setState(() {});
    if (mounted) snack(context, '${links.length} کانفیگ اضافه شد');
    // اگر آدرس/فضای ذخیره ذخیره شده باشد، بدون نیاز به توکن هم منتشر می‌شود؛
    // اگر توکن هم موجود بود همان مسیر قبلی (که NS را هم می‌سازد) می‌رود.
    if (Store.cfNs.isNotEmpty && _cfTok().isNotEmpty) {
      await _cfPublish();
    } else if (Store.cfConfigUrl.isNotEmpty && _cfTok().isEmpty) {
      snack(context, 'برای انتشار روی ورکر، توکن کلودفلر را وارد کن');
    }
  }

  /// تغییر دستی آدرس پشتیبان (برای دستگاه‌های دیگر)
  void _cfEditUrl() {
    final ctl = TextEditingController(text: Store.cfConfigUrl);
    final p = P.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: p.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: Text('آدرس پشتیبان', style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w800)),
          content: TextField(
            controller: ctl,
            autofocus: true,
            style: TextStyle(color: p.text, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'https://....workers.dev',
              hintStyle: TextStyle(color: p.sub),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text('انصراف', style: TextStyle(color: p.sub))),
            FilledButton(
              onPressed: () async {
                await Store.setCfConfigUrl(ctl.text);
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) setState(() {});
                if (mounted) snack(context, 'آدرس ذخیره شد');
              },
              child: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sw(IconData ic, Color col, String t, String sub, String key, bool def) => STile(
        icon: ic,
        iconColor: col,
        title: t,
        subtitle: sub,
        trailing: SToggle(
            value: Store.getBool(key, def),
            onChanged: (v) async {
              await Store.setBool(key, v);
              setState(() {});
            }),
      );

  void _editUpstreamProxy(BuildContext context) {
    final ctl = TextEditingController(text: Store.upstreamProxy);
    var enabled = Store.upstreamProxyEnabled;
    final p = P.of(context);
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDState) => AlertDialog(
          backgroundColor: p.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('پروکسی زنجیره‌ای مسکونی', style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'با اتصال پروکسی مسکونی (Residential SOCKS5)، ترافیک ابتدا از سرور ضد فیلتر و سپس از آی‌پی خانگی خارج می‌شود تا آمازون و پی‌پال شما را کاربر واقعی خانگی تشخیص دهند.',
                style: TextStyle(color: p.sub, fontSize: 12.5, height: 1.45),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('فعال‌سازی پروکسی بالادست', style: TextStyle(color: p.text, fontSize: 13.5)),
                  Toggle(
                    value: enabled,
                    onChanged: (v) => setDState(() => enabled = v),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctl,
                style: TextStyle(color: p.text, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'آدرس پروکسی (SOCKS5 یا HTTP)',
                  hintText: 'socks5://user:pass@host:port',
                  labelStyle: TextStyle(color: p.sub, fontSize: 12.5),
                  hintStyle: TextStyle(color: p.sub.withOpacity(0.5), fontSize: 12),
                  filled: true,
                  fillColor: p.bg,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('انصراف', style: TextStyle(color: p.sub)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: p.accent, foregroundColor: Colors.white),
              onPressed: () async {
                await Store.setUpstreamProxy(ctl.text);
                await Store.setUpstreamProxyEnabled(enabled);
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) setState(() {});
                if (context.mounted) snack(context, 'تنظیمات پروکسی زنجیره‌ای ذخیره شد');
              },
              child: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
  }

  static const List<String> _offLabels = ['خاموش', '۱ ساعت', '۲ ساعت', '۴ ساعت', '۸ ساعت', '۱۲ ساعت'];
  static const List<int> _offValues = [0, 1, 2, 4, 8, 12];
  static const List<String> _remindLabels = ['خاموش', '۱ ساعت', '۲ ساعت', '۴ ساعت', '۶ ساعت'];
  static const List<int> _remindValues = [0, 1, 2, 4, 6];
  static const List<String> _capLabels = ['خاموش', '۱ گیگابایت', '۵ گیگابایت', '۱۰ گیگابایت', '۲۰ گیگابایت', '۵۰ گیگابایت'];
  static const List<int> _capValues = [0, 1, 5, 10, 20, 50];
  static const List<String> _dnsLabels = ['پیش‌فرض', 'Cloudflare (1.1.1.1)', 'Google (8.8.8.8)', 'Quad9 (9.9.9.9)', 'AdGuard (ضد تبلیغ)'];
  static const List<int> _dnsValues = [0, 1, 2, 3, 4];
  static const List<String> _alertLabels = ['خاموش', '۵۰۰ مگابایت', '۱ گیگابایت', '۲ گیگابایت', '۵ گیگابایت', '۱۰ گیگابایت'];
  static const List<int> _alertValues = [0, 500, 1024, 2048, 5120, 10240];

  String _labelOf(List<String> labels, List<int> values, int cur) {
    final i = values.indexOf(cur);
    return i < 0 ? labels.first : labels[i];
  }

  void _pick(String title, List<String> labels, List<int> values, int current, Future<void> Function(int) onPick) {
    final p = P.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 10),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(title, style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              for (var i = 0; i < labels.length; i++)
                STile(
                  icon: values[i] == current ? Icons.check_rounded : Icons.circle_outlined,
                  iconColor: values[i] == current ? const Color(0xFF30D158) : p.sub,
                  title: labels[i],
                  onTap: () async {
                    await onPick(values[i]);
                    if (ctx.mounted) Navigator.pop(ctx);
                    if (mounted) setState(() {});
                  },
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _copyDiag() async {
    final up = Store.statUp, down = Store.statDown;
    final al = VpnService.I.attemptLog;
    final txt = [
      'PRIVPN $kAppVersion',
      'platform: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      'device: ${Store.deviceId}',
      'sessions: ${Store.statSessions}  traffic: ${fmtBytes(up + down)}',
      'autoOff: ${Store.autoOffHours}h  usageAlert: ${Store.usageAlertMb}MB  confirmDisconnect: ${Store.confirmDisconnect}',
      'upstream: ${Store.upstreamProxyEnabled}  lite: ${Store.lite.value}',
      'syncError: ${Api.lastSyncError}',
      'libsingbox: ${VpnService.I.coreDiag}',
      'android: ${VpnService.I.androidDiag}',
      // Tor: وضعیت پروسه + tail لاگ خودِ Tor تا علتِ خروج (مثلاً قفل
      // DataDirectory یا خطای Bridge) در گزارش تشخیصی دیده شود.
      'tor: running=${TorEngine.running} port=${TorEngine.socksPort} err=${TorEngine.lastError}',
      'torLog: ${(() {
        final tl = TorEngine.log;
        return (tl.length > 8 ? tl.sublist(tl.length - 8) : tl)
            .join(' | ')
            .replaceAll('\n', ' ');
      })()}',
      'connLog: ${(al.length > 10 ? al.sublist(al.length - 10) : al).join(' | ').replaceAll('\n', ' ')}',
    ].join('\n');
    await Clipboard.setData(ClipboardData(text: txt));
    if (mounted) snack(context, 'گزارش تشخیصی کپی شد');
  }

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(title: 'تنظیمات پیشرفته', children: [
      const SSection('ظاهر و رقص نور', icon: Icons.auto_awesome_rounded),
      SCard(children: [
        _sw(Icons.auto_awesome_rounded, const Color(0xFFFF3DF0), 'رقص نور رنگین‌کمانی', 'هاله‌ی متحرک دور دکمه‌ی اتصال، کارت‌های دانلود/آپلود و پروتکل — هر ثانیه رنگ عوض می‌کند', 'light_dance_on', true),
        STile(
          icon: Icons.palette_rounded,
          iconColor: const Color(0xFF9B4DFF),
          title: 'شکل رقص نور',
          subtitle: 'چند حالت متفاوت برای هاله‌ی دور دکمهٔ اتصال و کارت‌ها',
          value: _labelOf(kDanceModeLabels, kDanceModeValues, Store.getInt('light_dance_mode', 0)),
          onTap: () => _pick('شکل رقص نور', kDanceModeLabels, kDanceModeValues, Store.getInt('light_dance_mode', 0),
              (v) => Store.setInt('light_dance_mode', v)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('پیش‌زندهٔ زنده', style: TextStyle(color: P.of(context).sub, fontSize: 12, fontWeight: FontWeight.w700), textDirection: TextDirection.rtl),
            const SizedBox(height: 8),
            const Center(child: LightDancePreview()),
            const SizedBox(height: 6),
            Text('شکلی که الان انتخاب کردی همین‌جا و همین‌طور دور دکمهٔ اتصال دیده می‌شود.',
                style: TextStyle(color: P.of(context).sub, fontSize: 11.5, height: 1.6), textDirection: TextDirection.rtl),
          ]),
        ),
        STile(
          icon: Icons.format_paint_rounded,
          iconColor: const Color(0xFF33B5FF),
          title: 'تم رنگی صفحهٔ خانه',
          subtitle: 'پس‌زمینه، هاله‌ها، کارت‌ها و نقشهٔ صفحهٔ اول به رنگ انتخابی درمی‌آید',
          value: kHomeThemes[Store.homeIdx].label,
          onTap: () => _pick(
              'تم رنگی صفحهٔ خانه',
              [for (final t in kHomeThemes) t.label],
              [for (var i = 0; i < kHomeThemes.length; i++) i],
              Store.homeIdx,
              Store.setHomeTheme),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.waves_rounded, color: Color(0xFF35E8FF), size: 20),
              const SizedBox(width: 10),
              Text('نمودار زنده‌ی موج دریا', style: const TextStyle(fontWeight: FontWeight.w800, color: Colors.white), textDirection: TextDirection.rtl),
            ]),
            const SizedBox(height: 10),
            OceanWave(enabled: lightDanceEnabled(), height: 84),
            const SizedBox(height: 6),
            Text('موجی که بی‌وقفه بالا و پایین می‌رود و هر ثانیه رنگش در تمام طیف می‌چرخد.', style: TextStyle(color: Colors.white70, fontSize: 11.5), textDirection: TextDirection.rtl),
          ]),
        ),
      ]),
      const SSection('اتصال و امنیت'),
      SCard(children: [
        _sw(Icons.security_rounded, Colors.amberAccent, 'حالت ضد فیلترینگ شدید (Stealth Fragment)', 'تکه‌تکه کردن پکت‌های TLS برای عبور از سد همراه اول و ایرانسل', 'stealth_fragment', true),
        _sw(Icons.access_time_filled_rounded, const Color(0xFF29E07F), 'همگام‌سازی خودکار منطقه زمانی ویندوز (Auto-Timezone)', 'تنظیم خودکار ساعت ویندوز با لوکیشن سرور برای دور زدن فیلترهای ضد تقلب آمازون و جمینای', 'auto_timezone_sync', true),
        STile(
          icon: Icons.alt_route_rounded,
          iconColor: const Color(0xFF33B5FF),
          title: 'پروکسی زنجیره‌ای مسکونی (Residential Upstream)',
          subtitle: Store.upstreamProxyEnabled && Store.upstreamProxy.isNotEmpty
              ? 'فعال: ${Store.upstreamProxy}'
              : 'اتصال خروجی به آی‌پی خانگی/تمیز برای ثبت‌نام آمازون و پی‌پال',
          onTap: () => _editUpstreamProxy(context),
        ),
        STile(
          icon: Icons.timer_off_rounded,
          iconColor: const Color(0xFFFF6B6B),
          title: 'قطع خودکار اتصال',
          subtitle: 'بعد از این مدت، اتصال خودش قطع می‌شود',
          value: _labelOf(_offLabels, _offValues, Store.autoOffHours),
          onTap: () => _pick('قطع خودکار اتصال', _offLabels, _offValues, Store.autoOffHours, (v) => Store.setInt('auto_off_h', v)),
        ),
        _sw(Icons.front_hand_rounded, const Color(0xFFFFA726), 'تأیید قبل از قطع اتصال', 'با لمس دکمه‌ی خانه، قبل از قطع یک بار می‌پرسد (جلوگیری از قطع اتفاقی)', 'confirm_disconnect', false),
      ]),
      const SSection('شبکه و ترافیک (تخصصی)'),
      SCard(children: [
        STile(
          icon: Icons.dns_rounded,
          iconColor: const Color(0xFF33B5FF),
          title: 'سرور DNS',
          subtitle: 'DNS ترجیحی هنگام اتصال؛ AdGuard تبلیغات و ردیاب‌ها را هم می‌بندد',
          value: _labelOf(_dnsLabels, _dnsValues, Store.getInt('dns_choice', 0)),
          onTap: () => _pick('سرور DNS', _dnsLabels, _dnsValues, Store.getInt('dns_choice', 0), (v) => Store.setInt('dns_choice', v)),
        ),
        _sw(Icons.block_rounded, const Color(0xFFE5484D), 'مسدود کردن QUIC (UDP 443)', 'ترافیک QUIC بسته می‌شود تا برنامه‌ها به TCP برگردند؛ برای سرورهایی که UDP را کند یا قطع می‌کنند', 'block_quic', false),
        _sw(Icons.downloading_rounded, const Color(0xFFFFA726), 'مسدود کردن تورنت', 'ترافیک BitTorrent از مسیر VPN رد نمی‌شود', 'block_torrent', false),
        _sw(Icons.shield_rounded, const Color(0xFF14B87D), 'جلوگیری از نشت IP در WebRTC', 'بستن درگاه‌های STUN/TURN تا آی‌پی واقعی از مرورگر لو نرود', 'block_stun', true),
        _sw(Icons.merge_type_rounded, const Color(0xFF8E5BFF), 'ترکیب اتصال‌ها (Mux)', 'چند اتصال روی یک تونل؛ اتصال اولیه‌ی سایت‌ها سریع‌تر می‌شود (برای کانفیگ‌های Vision خودکار رد می‌شود)', 'mux_on', false),
      ]),
      const SSection('مصرف و هشدار'),
      SCard(children: [
        STile(
          icon: Icons.data_usage_rounded,
          iconColor: const Color(0xFFFFA726),
          title: 'هشدار مصرف هر اتصال',
          subtitle: 'وقتی مصرف همین اتصال به این حد رسید، در صفحه‌ی خانه خبر می‌دهد',
          value: _labelOf(_alertLabels, _alertValues, Store.usageAlertMb),
          onTap: () => _pick('هشدار مصرف هر اتصال', _alertLabels, _alertValues, Store.usageAlertMb, (v) => Store.setInt('usage_alert_mb', v)),
        ),
        STile(
          icon: Icons.notifications_active_rounded,
          iconColor: const Color(0xFFFFA726),
          title: 'یادآوری اتصال طولانی',
          subtitle: 'اگر مدت زیادی وصل بودی در صفحه‌ی خانه یادآوری می‌کند',
          value: _labelOf(_remindLabels, _remindValues, Store.getInt('remind_h', 0)),
          onTap: () => _pick('یادآوری اتصال طولانی', _remindLabels, _remindValues, Store.getInt('remind_h', 0), (v) => Store.setInt('remind_h', v)),
        ),
        STile(
          icon: Icons.donut_large_rounded,
          iconColor: const Color(0xFFE5484D),
          title: 'سقف مصرف کل این دستگاه',
          subtitle: 'وقتی مصرف کل (از آخرین پاک‌سازی آمار) به این حد برسد خبر می‌دهد',
          value: _labelOf(_capLabels, _capValues, Store.getInt('total_cap_gb', 0)),
          onTap: () => _pick('سقف مصرف کل', _capLabels, _capValues, Store.getInt('total_cap_gb', 0), (v) => Store.setInt('total_cap_gb', v)),
        ),
        STile(
          icon: Icons.event_repeat_rounded,
          iconColor: const Color(0xFF14B87D),
          title: 'صفر شدن ماهانه‌ی آمار',
          subtitle: 'هر ۳۰ روز آمار این دستگاه خودکار صفر می‌شود',
          trailing: SToggle(
              value: Store.getBool('monthly_reset', false),
              onChanged: (v) async {
                await Store.setBool('monthly_reset', v);
                if (v) await Store.setInt('st_reset_at', DateTime.now().millisecondsSinceEpoch);
                if (mounted) setState(() {});
              }),
        ),
        STile(
          icon: Icons.insights_rounded,
          iconColor: const Color(0xFF8E5BFF),
          title: 'آمار مصرف این دستگاه',
          subtitle: '${fmtBytes(Store.statUp + Store.statDown)} در ${Store.statSessions} اتصال',
          onTap: () async {
            await Navigator.push(context, adaptiveRoute((_) => const ProfilePage()));
            if (mounted) setState(() {});
          },
        ),
      ]),
      const SSection('ظاهر و عملکرد'),
      SCard(children: [
        _sw(Icons.vibration_rounded, const Color(0xFF8E5BFF), 'لرزش هنگام اتصال و قطع', 'با وصل یا قطع شدن VPN، دستگاه یک بار می‌لرزد (موبایل)', 'haptic', true),
        STile(
          icon: Icons.volume_up_rounded,
          iconColor: const Color(0xFF29E07F),
          title: 'صدای اتصال (روشن / خاموش)',
          subtitle: 'دکمهٔ خاموش صدا: وقتی خاموش باشد هیچ صدایی هنگام وصل شدن پخش نمی‌شود',
          trailing: SToggle(
              value: Store.getBool('sound_on', true),
              onChanged: (v) async {
                await Store.setBool('sound_on', v);
                if (v) previewConnectSound();
                if (mounted) setState(() {});
              }),
        ),
        STile(
          icon: Icons.music_note_rounded,
          iconColor: const Color(0xFF52D6FF),
          title: 'چه صدایی پخش شود',
          subtitle: 'چند صدای متفاوت برای وصل شدن VPN؛ با انتخاب، همان لحظه پیش‌نمایش پخش می‌شود',
          value: Store.getBool('sound_on', true) ? kConnectSoundLabels[soundTypeIndex()] : 'خاموش',
          onTap: () => _pick(
              'صدای اتصال',
              [...kConnectSoundLabels, 'خاموش'],
              [...List<int>.generate(kConnectSoundLabels.length, (i) => i), -1],
              Store.getBool('sound_on', true) ? soundTypeIndex() : -1,
              (v) async {
                if (v < 0) {
                  await Store.setBool('sound_on', false);
                } else {
                  await Store.setInt('sound_type', v);
                  await Store.setBool('sound_on', true);
                  resetSfx();
                  previewConnectSound();
                }
                if (mounted) setState(() {});
              }),
        ),
        STile(
          icon: Icons.palette_rounded,
          iconColor: Colors.pinkAccent,
          title: 'تم برنامه',
          subtitle: 'تغییر ظاهر برنامه',
          onTap: () {
            final m = Store.themeMode.value;
            Store.setTheme(m == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark);
          },
        ),
        STile(
          icon: Icons.speed_rounded,
          iconColor: const Color(0xFF29E07F),
          title: 'بهینه‌سازی برنامه',
          subtitle: 'کاهش افکت‌ها و پاک‌سازی حافظه برای روانی بیشتر',
          trailing: SToggle(
              value: Store.lite.value,
              onChanged: (v) async {
                await Store.setLite(v);
                PaintingBinding.instance.imageCache.clear();
                PaintingBinding.instance.imageCache.clearLiveImages();
                if (mounted) setState(() {});
              }),
        ),
        STile(
          icon: Icons.settings_rounded,
          iconColor: Colors.tealAccent,
          title: 'تنظیمات سیستم',
          subtitle: 'ظاهر برنامه (روشن/تاریک) هماهنگ با دستگاه',
          trailing: SToggle(
              value: Store.themeMode.value == ThemeMode.system,
              onChanged: (v) async {
                await Store.setTheme(v ? ThemeMode.system : ThemeMode.dark);
                if (mounted) setState(() {});
              }),
        ),
      ]),
      const SSection('اعلان‌ها'),
      SCard(children: [
        _sw(Icons.notifications_active_rounded, Colors.lightBlueAccent, 'نمایش اعلان‌های پیشرفته', 'هشدارهای مصرف، یادآوری اتصال و قطع خودکار در صفحه‌ی خانه', 'advNotif', true),
      ]),
      const SSection('بکاپ و داده‌ها'),
      SCard(children: [
        STile(
          icon: Icons.lock_rounded,
          iconColor: const Color(0xFF14B87D),
          title: 'گاوصندوق PRIVPN (بکاپ تنظیمات)',
          subtitle: 'کد بکاپ را در پروفایل ببین و کپی کن',
          onTap: () => Navigator.push(context, adaptiveRoute((_) => const ProfilePage())),
        ),
        STile(
          icon: Icons.bug_report_rounded,
          iconColor: const Color(0xFF5B5FE6),
          title: 'کپی گزارش تشخیصی',
          subtitle: 'نسخه، پلتفرم و تنظیمات برای ارسال به پشتیبانی',
          onTap: _copyDiag,
        ),
        STile(
          icon: Icons.delete_rounded,
          iconColor: Colors.redAccent,
          title: 'پاک کردن کش',
          subtitle: 'حذف فایل‌های موقت',
          onTap: () async {
            await Store.clearCache();
            if (context.mounted) snack(context, 'کش پاک شد');
          },
        ),
        STile(
          icon: Icons.refresh_rounded,
          iconColor: Colors.lightBlueAccent,
          title: 'بازنشانی تنظیمات',
          subtitle: 'بازگردانی تنظیمات پیش‌فرض (نام و آمار پروفایل پاک نمی‌شود)',
          onTap: () async {
            await Store.resetSettings();
            if (mounted) setState(() {});
            if (context.mounted) snack(context, 'تنظیمات بازنشانی شد');
          },
        ),
      ]),
      const SSection('کانفیگ‌ها از کلودفلر'),
      SCard(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
          child: Text(
            'با توکن کلادفلر خودت یک پشتیبان می‌سازیم: لیست کانفیگ‌های سرور در فضای ذخیره‌ی KV ذخیره می‌شود و یک ورکر عمومی آن را برمی‌گرداند — دریافت خودکار «خودکار» بدون Supabase کار می‌کند. توکن فقط روی همین دستگاه می‌ماند و در بکاپ ارسال نمی‌شود.',
            style: TextStyle(color: P.of(context).sub, fontSize: 12, height: 1.7),
            textDirection: TextDirection.rtl,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: TextField(
            controller: _cfTokenCtl,
            obscureText: true,
            onChanged: (v) => unawaited(Store.setCfToken(v)),
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'توکن API کلودفلر',
              hintStyle: TextStyle(color: P.of(context).sub),
              filled: true,
              fillColor: P.of(context).bg,
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: P.of(context).border)),
            ),
          ),
        ),
        STile(
          icon: Icons.vpn_key_rounded,
          iconColor: const Color(0xFFF6821F),
          title: 'ساخت توکن با دسترسی لازم',
          subtitle: 'Workers KV Storage: Edit + Workers Scripts: Edit + Account Settings: Read',
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: CfConfig.tokenPageUrl()));
            if (mounted) snack(context, 'لینک ساخت توکن کپی شد؛ در مرورگر باز کن');
          },
        ),
        STile(
          icon: Icons.cloud_upload_rounded,
          iconColor: const Color(0xFF33B5FF),
          title: _cfBusy ? 'در حال انجام...' : 'ساخت / بروزرسانی پشتیبان',
          subtitle: _cfStep.isEmpty ? 'فضای ذخیره و ورکر خواننده می‌سازد و آدرس عمومی می‌دهد' : _cfStep,
          onTap: _cfBusy ? null : _cfBuild,
        ),
        if (Store.cfConfigUrl.isNotEmpty)
          STile(
            icon: Icons.link_rounded,
            iconColor: const Color(0xFF29E07F),
            title: 'آدرس پشتیبان (کپی / تغییر)',
            subtitle: Store.cfConfigUrl,
            onTap: _cfEditUrl,
          ),
        STile(
          icon: Icons.publish_rounded,
          iconColor: const Color(0xFF8E5BFF),
          title: 'انتشار کانفیگ‌های فعلی (${Store.serverConfigs.length})',
          subtitle: 'لیست سرورهای همین دستگاه را در فضای ذخیره ذخیره می‌کند',
          onTap: _cfBusy ? null : _cfPublish,
        ),
        // بررسی موجودی واقعی: بدون این، کاربر بعد از «انتشار» فکر می‌کند کار
        // شده ولی لیست روی ورکر خالی است (یا برعکس) و چیزی معلوم نمی‌شود.
        STile(
          icon: Icons.fact_check_outlined,
          iconColor: const Color(0xFF29E07F),
          title: _cfBusy ? 'در حال بررسی...' : 'بررسی کانفیگ‌های روی ورکر',
          subtitle: 'همان چیزی که دستگاه‌های دیگر دریافت می‌کنند را می‌خواند و می‌شمارد',
          onTap: _cfBusy ? null : _cfCheck,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('افزودن کانفیگ سرور (هر لینک در خط جدا)',
                style: TextStyle(color: P.of(context).sub, fontSize: 12, fontWeight: FontWeight.w700),
                textDirection: TextDirection.rtl),
            const SizedBox(height: 8),
            TextField(
              controller: _cfLinksCtl,
              maxLines: 4,
              style: const TextStyle(color: Colors.white, fontSize: 12),
              decoration: InputDecoration(
                hintText: 'vless://...\nhy2://...\nproton://...',
                hintStyle: TextStyle(color: P.of(context).sub),
                filled: true,
                fillColor: P.of(context).bg,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: P.of(context).border)),
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF29E07F)),
                onPressed: _cfBusy ? null : _cfAddAndPublish,
                child: const Text('افزودن و انتشار', style: TextStyle(color: Colors.black)),
              ),
            ),
          ]),
        ),
      ]),
    ]);
  }
}

class InfoPage extends StatelessWidget {
  const InfoPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        const PageHeader(title: 'اطلاعات', icon: Icons.info_rounded),
        const SizedBox(height: 4),
        Center(
          child: Column(children: [
            const Brand(size: 100),
            const SizedBox(height: 10),
            Text('PRIVPN VPN', style: TextStyle(color: p.text, fontSize: 28, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text('Version 1.0.3', style: TextStyle(color: p.sub, fontSize: 13)),
          ]),
        ),
        const SizedBox(height: 18),
        Panel(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('درباره برنامه', style: TextStyle(color: p.accent2, fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            Text('PRIVPN VPN یک برنامه فیلترشکن امن و سریع است که با هدف دسترسی آزاد به اینترنت طراحی شده است.',
                style: TextStyle(color: p.text, height: 1.8, fontSize: 13)),
          ]),
        ),
        Panel(
          onTap: () => Navigator.push(context, adaptiveRoute((_) => const PrivacyPage())),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.verified_user_rounded, color: Color(0xFF3FA9FF), size: 26),
              const SizedBox(width: 10),
              Expanded(child: Text('حریم خصوصی', style: TextStyle(color: p.accent2, fontSize: 17, fontWeight: FontWeight.w800))),
              Icon(Icons.chevron_left_rounded, color: p.sub),
            ]),
            const SizedBox(height: 10),
            Text(
                'ما اطلاعات شخصی شما (مانند نام، شماره تلفن یا ایمیل) را جمع‌آوری نمی‌کنیم. نوع اتصال سعی می‌کنیم بسیار رمزنگاری شود. فقط اطلاعات فنی محدود برای پایداری و رفع خطا استفاده می‌شود.',
                style: TextStyle(color: p.text, height: 1.9, fontSize: 12.5)),
            const SizedBox(height: 10),
            Text('از آنجا که این نسخه بتا است و وبسایت رسمی نداریم، ممکن است در آینده جزئیات بیشتری ارائه شود.',
                style: TextStyle(color: p.text, height: 1.9, fontSize: 12.5)),
            const SizedBox(height: 8),
          ]),
        ),
        const SizedBox(height: 4),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.send_rounded, color: p.accent2, size: 22),
            const SizedBox(width: 10),
            Text('کانال تلگرام ما:', textDirection: TextDirection.rtl, style: TextStyle(color: p.text, fontSize: 15)),
          ]),
        ),
        const SizedBox(height: 10),
        DancingBorderBox(
          enabled: lightDanceEnabled(),
          radius: 18,
          width: 3,
          child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [p.accent, const Color(0xFF1F6FE0)]),
                borderRadius: BorderRadius.circular(18),
                boxShadow: [BoxShadow(color: p.accent.withOpacity(0.5), blurRadius: 10)],
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () async {
                  await Clipboard.setData(const ClipboardData(text: telegramUrl));
                  if (context.mounted) snack(context, 'لینک کپی شد');
                },
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Row(children: [
                      SizedBox(width: 24),
                      Expanded(
                          child: Center(
                              child: Text(telegramUrl, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 15)))),
                      Icon(Icons.copy_rounded, color: Colors.white, size: 22),
                    ]),
                  ),
                ),
              ),
            ),
        ),
        const SizedBox(height: 14),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Row(children: [
            Expanded(child: Divider(color: p.border.withOpacity(0.6), indent: 40, endIndent: 10)),
            Text('Made with ', style: TextStyle(color: p.sub, fontSize: 12)),
            const Icon(Icons.favorite, color: Colors.redAccent, size: 13),
            Text(' for freedom', style: TextStyle(color: p.sub, fontSize: 12)),
            Expanded(child: Divider(color: p.border.withOpacity(0.6), indent: 10, endIndent: 40)),
          ]),
        ),
      ],
    );
  }
}

class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    Widget item(String t) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(padding: EdgeInsets.only(top: 3), child: Icon(Icons.check_rounded, color: Color(0xFF3FA9FF), size: 20)),
            const SizedBox(width: 10),
            Expanded(child: Text(t, style: TextStyle(color: p.text, height: 1.8, fontSize: 13))),
          ]),
        );
    return SubPage(title: 'حریم خصوصی', icon: Icons.verified_user_rounded, children: [
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: p.accent2.withOpacity(0.10),
              border: Border.all(color: p.accent2.withOpacity(0.35)),
            ),
            child: Text('Version 1.0.3', style: TextStyle(color: p.accent2, fontSize: 12.5, fontWeight: FontWeight.w700)),
          ),
        ),
      ),
      Panel(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('سیاست حریم خصوصی', style: TextStyle(color: p.accent2, fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text('مقدمه', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('ما در PRIVPN VPN به حریم خصوصی شما اهمیت می‌دهیم و تلاش می‌کنیم فقط کمترین اطلاعات فنیِ لازم برای کارکرد برنامه را استفاده کنیم. این متن توضیح می‌دهد برنامه چه اطلاعاتی را به‌کار می‌برد و چه اطلاعاتی را جمع‌آوری نمی‌کند. استفاده از برنامه به معنای پذیرش این سیاست است.', style: TextStyle(color: p.text, height: 1.9, fontSize: 13)),
          const SizedBox(height: 12),
          Text('اطلاعاتی که جمع‌آوری نمی‌کنیم', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('ما نام، شماره تلفن، ایمیل، پیام‌ها، تاریخچه‌ی مرور، محتوای سایت‌هایی که باز می‌کنید و رمزهای عبور شما را نمی‌خوانیم و ذخیره نمی‌کنیم. برنامه برای ثبت‌نام به حساب کاربری شخصی نیاز ندارد و نام نمایشی که انتخاب می‌کنید فقط روی دستگاه خودتان نگهداری می‌شود.', style: TextStyle(color: p.text, height: 1.9, fontSize: 13)),
          const SizedBox(height: 12),
          Text('نوع اتصال', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('نوع اتصال سعی می‌کنیم بسیار رمزنگاری شود.', style: TextStyle(color: p.text, height: 1.9, fontSize: 13)),
          const SizedBox(height: 12),
          Text('اطلاعات فنی', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('برای اینکه سرویس پایدار بماند، ممکن است اطلاعات فنی عمومی مانند شناسه‌ی ناشناس دستگاه، نوع سیستم‌عامل، نسخه‌ی برنامه، کشور سرور انتخاب‌شده، زمان و مدت اتصال و گزارش‌های فنی خطا ثبت شود. این اطلاعات هویت شما را مشخص نمی‌کند و فقط برای پایش کیفیت سرورها، رفع اشکال و بهبود برنامه استفاده می‌شود.', style: TextStyle(color: p.text, height: 1.9, fontSize: 13)),
          const SizedBox(height: 12),
          Text('پیام‌های خطا', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('اگر اتصال برقرار نشود یا مشکلی پیش بیاید، به شما فقط یک پیام ساده نشان داده می‌شود. جزئیات فنیِ آن مشکل به‌صورت خودکار و بدون اطلاعات شخصی برای تیم فنی ارسال می‌شود تا بتوانیم آن را سریع‌تر برطرف کنیم.', style: TextStyle(color: p.text, height: 1.9, fontSize: 13)),
          const SizedBox(height: 12),
          Text('اشتراک‌گذاری با دیگران', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('ما اطلاعات شما را نمی‌فروشیم و برای تبلیغات در اختیار شخص ثالث قرار نمی‌دهیم. اطلاعات فنیِ محدود فقط در صورتِ الزام قانونی یا برای حفظ امنیت سرویس ممکن است بررسی شود.', style: TextStyle(color: p.text, height: 1.9, fontSize: 13)),
          const SizedBox(height: 12),
          Text('امنیت داده‌ها', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('تلاش می‌کنیم ارتباط برنامه با سرورها رمزنگاری‌شده باشد و دسترسی به اطلاعات فنی فقط برای مدیران سرویس باشد. با این حال هیچ سیستمی صددرصد بدون ریسک نیست و ما نمی‌توانیم امنیت مطلق را تضمین کنیم.', style: TextStyle(color: p.text, height: 1.9, fontSize: 13)),
          const SizedBox(height: 12),
          Text('مسئولیت کاربر', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('لطفاً از برنامه مطابق قوانین کشور خود و برای اهداف قانونی استفاده کنید. حفظ امنیت دستگاه و به‌روز نگه‌داشتن برنامه بر عهده‌ی شماست.', style: TextStyle(color: p.text, height: 1.9, fontSize: 13)),
          const SizedBox(height: 12),
          Text('تغییر این سیاست', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('چون این نسخه بتا است و وبسایت رسمی نداریم، ممکن است این سیاست در آینده به‌روزرسانی شود. نسخه‌ی جدید داخل همین صفحه نمایش داده می‌شود.', style: TextStyle(color: p.text, height: 1.9, fontSize: 13)),
          const SizedBox(height: 12),
        ]),
      ),
      Panel(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Privacy Policy', style: TextStyle(color: p.accent2, fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text('Introduction', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('At PRIVPN VPN we care about your privacy and try to use only the minimum technical information needed for the app to work. This page explains what the app uses and what it does not collect. By using the app you accept this policy.', style: TextStyle(color: p.text, height: 1.7, fontSize: 13)),
            const SizedBox(height: 12),
            Text('What we do not collect', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('We do not read or store your name, phone number, email, messages, browsing history, the content of the sites you open, or your passwords. The app does not require a personal account, and the display name you choose is kept only on your own device.', style: TextStyle(color: p.text, height: 1.7, fontSize: 13)),
            const SizedBox(height: 12),
            Text('Connection type', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('We try to make the connection type highly encrypted.', style: TextStyle(color: p.text, height: 1.7, fontSize: 13)),
            const SizedBox(height: 12),
            Text('Technical information', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('To keep the service stable, general technical information may be recorded, such as an anonymous device identifier, operating system type, app version, the country of the selected server, connection time and duration, and technical error reports. This information does not identify you and is used only to monitor server quality, fix problems and improve the app.', style: TextStyle(color: p.text, height: 1.7, fontSize: 13)),
            const SizedBox(height: 12),
            Text('Error messages', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('If a connection fails or something goes wrong, you only see a simple message. The technical details are sent automatically, without personal data, to our technical team so we can fix the problem faster.', style: TextStyle(color: p.text, height: 1.7, fontSize: 13)),
            const SizedBox(height: 12),
            Text('Sharing with others', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('We do not sell your information and do not share it with third parties for advertising. Limited technical data may only be reviewed when legally required or to protect the security of the service.', style: TextStyle(color: p.text, height: 1.7, fontSize: 13)),
            const SizedBox(height: 12),
            Text('Data security', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('We try to keep the communication between the app and our servers encrypted and limit access to technical data to service administrators. However, no system is completely risk-free and we cannot guarantee absolute security.', style: TextStyle(color: p.text, height: 1.7, fontSize: 13)),
            const SizedBox(height: 12),
            Text('User responsibility', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('Please use the app in accordance with the laws of your country and for lawful purposes. Keeping your device secure and the app up to date is your responsibility.', style: TextStyle(color: p.text, height: 1.7, fontSize: 13)),
            const SizedBox(height: 12),
            Text('Changes to this policy', style: TextStyle(color: p.text, fontSize: 14.5, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text('Because this is a beta version and we have no official website, this policy may be updated in the future. The latest version will be shown on this page.', style: TextStyle(color: p.text, height: 1.7, fontSize: 13)),
            const SizedBox(height: 12),
          ]),
        ),
      ),
      Panel(
        tint: const Color(0xFF1B3FA0),
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Icon(Icons.info_rounded, color: p.accent2),
          const SizedBox(width: 10),
          Expanded(
              child: Text('در صورت داشتن هرگونه سوال، می‌توانید از طریق کانال تلگرام با ما در ارتباط باشید.',
                  style: TextStyle(color: p.text, height: 1.8, fontSize: 13))),
        ]),
      ),
    ]);
  }
}

class ConnInfoPage extends StatelessWidget {
  const ConnInfoPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return ValueListenableBuilder<VpnStatus>(
      valueListenable: VpnService.I.status,
      builder: (context, s, _) {
        if (s.phase == Phase.off) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted && Navigator.canPop(context)) Navigator.pop(context);
          });
        }
        Widget stat(IconData ic, Color col, String v, String l) => Expanded(
              child: Panel(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Column(children: [
                  Icon(ic, color: col, size: 30),
                  const SizedBox(height: 6),
                  Text(v, style: TextStyle(color: p.text, fontSize: 22, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(l, style: TextStyle(color: p.sub)),
                ]),
              ),
            );
        return SubPage(title: 'اطلاعات اتصال', icon: Icons.bar_chart_rounded, children: [
          ValueListenableBuilder<Geo?>(
            valueListenable: VpnService.I.geo,
            builder: (context, g, _) => Panel(
              padding: const EdgeInsets.all(18),
              child: Column(children: [
                const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.circle, color: Color(0xFF29E07F), size: 12),
                  SizedBox(width: 8),
                  Text('متصل هستید 🎉', style: TextStyle(color: Color(0xFF29E07F), fontSize: 20, fontWeight: FontWeight.w700)),
                ]),
                const SizedBox(height: 12),
                Text('${g?.flag ?? '🌐'} ${g?.country ?? 'در حال تشخیص لوکیشن...'}', style: TextStyle(color: p.text, fontSize: 20, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Row(children: [
              stat(Icons.arrow_upward_rounded, const Color(0xFF29E07F), fmtBytes(s.up), 'آپلود'),
              const SizedBox(width: 10),
              stat(Icons.arrow_downward_rounded, const Color(0xFF3FA9FF), fmtBytes(s.down), 'دانلود'),
            ]),
          ),
          Panel(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Column(children: [
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.access_time_rounded, color: p.accent2, size: 28),
                const SizedBox(width: 10),
                Text(fmtDuration(s.seconds), style: TextStyle(color: p.text, fontSize: 24, fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 4),
              Text('زمان اتصال', style: TextStyle(color: p.sub)),
            ]),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: p.text,
              backgroundColor: const Color(0xFF0A1735).withOpacity(0.6),
              side: BorderSide(color: p.accent2.withOpacity(0.8), width: 1.5),
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
            ),
            onPressed: () => VpnService.I.disconnect(),
            child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.stop_rounded, color: Colors.redAccent, size: 26),
              SizedBox(width: 10),
              Text('قطع اتصال', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ]),
          ),
        ]);
      },
    );
  }
}

String _profWhen(int ms) {
  if (ms <= 0) return 'هرگز';
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int x) => x.toString().padLeft(2, '0');
  return '${d.year}/${two(d.month)}/${two(d.day)}  ${two(d.hour)}:${two(d.minute)}';
}

String _profDur(int s) {
  if (s < 60) return '$s ثانیه';
  if (s < 3600) return '${s ~/ 60} دقیقه';
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  return h >= 48 ? '${h ~/ 24} روز و ${h % 24} ساعت' : '$h ساعت و $m دقیقه';
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  String _code = '';
  bool _reveal = false;
  bool _busy = false;
  bool _auto = false;
  int _lastAt = 0;
  String _msg = '';
  final TextEditingController _restoreCtl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadVault();
  }

  @override
  void dispose() {
    _restoreCtl.dispose();
    super.dispose();
  }

  Future<void> _loadVault() async {
    final c = await CloudBackup.code();
    final at = await CloudBackup.lastBackupAt();
    final a = await CloudBackup.autoEnabled();
    if (!mounted) return;
    setState(() {
      _code = c;
      _lastAt = at;
      _auto = a;
    });
  }

  void _editName() {
    final p = P.of(context);
    final ctl = TextEditingController(text: Store.userName.value);
    showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: p.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: Text('نام شما', style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w800)),
          content: TextField(
            controller: ctl,
            autofocus: true,
            maxLength: 24,
            style: TextStyle(color: p.text, fontSize: 16),
            decoration: InputDecoration(
              counterText: '',
              hintText: 'نام شما',
              hintStyle: TextStyle(color: p.sub.withOpacity(0.7)),
              filled: true,
              fillColor: p.bg,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text('انصراف', style: TextStyle(color: p.sub))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: p.accent),
              onPressed: () async {
                if (ctl.text.trim().isNotEmpty) await Store.setUserName(ctl.text);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveNow() async {
    setState(() {
      _busy = true;
      _msg = 'در حال ذخیره...';
    });
    final ok = await CloudBackup.push(force: true);
    if (ok) {
      await CloudBackup.setAutoEnabled(true);
      _auto = true;
    }
    final at = await CloudBackup.lastBackupAt();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _lastAt = at;
      _msg = ok ? 'بکاپ ذخیره شد' : 'ذخیره نشد؛ اینترنت را بررسی کن';
    });
  }

  Future<void> _restore() async {
    setState(() {
      _busy = true;
      _msg = 'در حال بازیابی...';
    });
    try {
      final n = await CloudBackup.restore(_restoreCtl.text);
      await _loadVault();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _msg = n > 0 ? 'تنظیمات و $n اکانت بازیابی شد' : 'پروفایل و تنظیمات بازیابی شد';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _msg = '$e'.replaceFirst('Bad state: ', '').replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _confirmClearStats() async {
    final p = P.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: p.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          title: Text('پاک کردن آمار؟', style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w800)),
          content: Text('فقط آمار روی همین دستگاه صفر می‌شود؛ آمار ثبت‌شده در پنل ادمین تغییری نمی‌کند.', style: TextStyle(color: p.sub, fontSize: 14, height: 1.6)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('انصراف', style: TextStyle(color: p.sub))),
            FilledButton(style: FilledButton.styleFrom(backgroundColor: Colors.redAccent), onPressed: () => Navigator.pop(ctx, true), child: const Text('پاک کن')),
          ],
        ),
      ),
    );
    if (ok == true) {
      await Store.clearUsageStats();
      if (mounted) setState(() {});
    }
  }

  Widget _header(P p) => ValueListenableBuilder<String>(
        valueListenable: Store.userName,
        builder: (context, name, _) {
          return SCard(children: [
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _editName,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
                  child: Directionality(
                    textDirection: TextDirection.rtl,
                    child: Row(children: [
                      Expanded(
                        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(name.isEmpty ? 'کاربر PRIVPN' : name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontSize: 21, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 4),
                          Text('برای تغییر نام لمس کن', style: TextStyle(color: p.sub, fontSize: 13)),
                          const SizedBox(height: 3),
                          Text('ID ${Store.deviceId.substring(0, 8)}  ·  v$kAppVersion', textDirection: TextDirection.ltr, style: TextStyle(color: p.accent2, fontSize: 12.5, fontWeight: FontWeight.w700)),
                        ]),
                      ),
                      Icon(Icons.edit_rounded, color: p.sub, size: 22),
                    ]),
                  ),
                ),
              ),
            ),
          ]);
        },
      );

  Widget _vault(P p) {
    final shown = _code.isEmpty ? '...' : (_reveal ? _code : CloudBackup.maskedCode(_code));
    return SCard(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(color: const Color(0xFF14B87D), borderRadius: BorderRadius.circular(11)),
                child: const Icon(Icons.lock_rounded, color: Colors.white, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('کد گاوصندوق', style: TextStyle(color: p.text, fontSize: 16.5, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text('بکاپ رمزنگاری‌شده‌ی پروفایل و تنظیمات', style: TextStyle(color: p.sub, fontSize: 12.5)),
                ]),
              ),
            ]),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(color: p.bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border.withOpacity(0.3))),
              child: Row(children: [
                IconButton(
                  tooltip: _reveal ? 'مخفی کردن' : 'نمایش کد',
                  icon: Icon(_reveal ? Icons.visibility_off_rounded : Icons.visibility_rounded, color: p.sub),
                  onPressed: () => setState(() => _reveal = !_reveal),
                ),
                IconButton(
                  tooltip: 'کپی',
                  icon: Icon(Icons.copy_rounded, color: p.accent2),
                  onPressed: _code.isEmpty
                      ? null
                      : () {
                          Clipboard.setData(ClipboardData(text: _code));
                          snack(context, 'کد کپی شد؛ جای امن نگهش دار');
                        },
                ),
                Expanded(
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(shown, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w800, letterSpacing: 1)),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 8),
            Text('این کد کلید بکاپ توست: نام، ظاهر پروفایل، تنظیمات (عمومی و پیشرفته)، سرورهای شخصی و اکانت‌های Firefox. هر کسی کد را داشته باشد می‌تواند آن‌ها را بازیابی کند.',
                style: TextStyle(color: p.sub, fontSize: 12, height: 1.7)),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF14B87D)),
                  onPressed: _busy ? null : _saveNow,
                  icon: const Icon(Icons.cloud_upload_rounded, size: 20),
                  label: const Text('ذخیره‌ی بکاپ'),
                ),
              ),
            ]),
            const SizedBox(height: 6),
            Text('آخرین بکاپ: ${_profWhen(_lastAt)}', style: TextStyle(color: p.sub, fontSize: 12)),
          ]),
        ),
      ),
      STile(
        icon: Icons.autorenew_rounded,
        iconColor: const Color(0xFF3D7BFF),
        title: 'بکاپ خودکار',
        subtitle: 'با هر تغییر تنظیمات، بکاپ خودش به‌روز می‌شود',
        trailing: SToggle(
            value: _auto,
            onChanged: (v) async {
              await CloudBackup.setAutoEnabled(v);
              if (v) CloudBackup.schedule(force: true);
              if (mounted) setState(() => _auto = v);
            }),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('بازیابی با کد', style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            TextField(
              controller: _restoreCtl,
              textDirection: TextDirection.ltr,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              style: TextStyle(color: p.text, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'NX-XXXXX-XXXXX-XXXXX-XXXXX',
                hintStyle: TextStyle(color: p.sub.withOpacity(0.6), fontSize: 13),
                filled: true,
                fillColor: p.bg,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _restore,
              icon: const Icon(Icons.cloud_download_rounded, size: 20),
              label: const Text('بازیابی'),
            ),
            if (_msg.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_msg, textAlign: TextAlign.center, style: TextStyle(color: p.sub, fontSize: 13))),
          ]),
        ),
      ),
    ]);
  }

  Widget _stats(P p) => ValueListenableBuilder<VpnStatus>(
        valueListenable: VpnService.I.status,
        builder: (context, st, _) {
          final live = st.phase == Phase.on;
          final up = Store.statUp + (live ? st.up : 0);
          final down = Store.statDown + (live ? st.down : 0);
          final secs = Store.statSeconds + (live ? st.seconds : 0);
          final sessions = Store.statSessions + (live ? 1 : 0);
          final avg = sessions > 0 ? (up + down) ~/ sessions : 0;
          return SCard(children: [
            STile(icon: Icons.data_usage_rounded, iconColor: const Color(0xFFFFA726), title: 'مصرف کل', value: fmtBytes(up + down)),
            STile(icon: Icons.arrow_upward_rounded, iconColor: const Color(0xFF30D158), title: 'آپلود', value: fmtBytes(up)),
            STile(icon: Icons.arrow_downward_rounded, iconColor: const Color(0xFF33B5FF), title: 'دانلود', value: fmtBytes(down)),
            STile(icon: Icons.timer_rounded, iconColor: const Color(0xFF8E5BFF), title: 'مجموع زمان اتصال', value: _profDur(secs)),
            STile(icon: Icons.link_rounded, iconColor: const Color(0xFF00A3BF), title: 'تعداد اتصال', value: '$sessions'),
            STile(icon: Icons.calculate_rounded, iconColor: const Color(0xFF5B5FE6), title: 'میانگین مصرف هر اتصال', value: fmtBytes(avg)),
            STile(icon: Icons.emoji_events_rounded, iconColor: const Color(0xFFFF4FA3), title: 'بیشترین مصرف در یک اتصال', value: fmtBytes(Store.statMaxSession)),
            STile(icon: Icons.restart_alt_rounded, iconColor: Colors.redAccent, title: 'پاک کردن آمار این دستگاه', onTap: _confirmClearStats),
          ]);
        },
      );

  Widget _personal(P p) => SCard(children: [
        STile(
          icon: Icons.badge_rounded,
          iconColor: const Color(0xFF3D7BFF),
          title: 'نام نمایشی',
          value: Store.userName.value.isEmpty ? 'تنظیم نشده' : Store.userName.value,
          onTap: _editName,
        ),
        STile(
          icon: Icons.visibility_rounded,
          iconColor: const Color(0xFF00A3BF),
          title: 'نمایش نام برای ادمین',
          subtitle: 'اگر خاموش باشد، در پنل ادمین فقط شناسه‌ی دستگاه دیده می‌شود',
          trailing: SToggle(
              value: Store.shareName,
              onChanged: (v) async {
                await Store.setBool('share_name', v);
                if (mounted) setState(() {});
              }),
        ),
      ]);

  Widget _device(P p) => SCard(children: [
        STile(
          icon: Icons.fingerprint_rounded,
          iconColor: const Color(0xFF8E5BFF),
          title: 'شناسه‌ی دستگاه',
          subtitle: 'برای پیگیری مشکل با پشتیبانی؛ لمس کن تا کپی شود',
          value: Store.deviceId.substring(0, 10),
          onTap: () {
            Clipboard.setData(ClipboardData(text: Store.deviceId));
            snack(context, 'شناسه‌ی دستگاه کپی شد');
          },
        ),
        STile(icon: Icons.devices_rounded, iconColor: const Color(0xFF3D7BFF), title: 'پلتفرم', value: Platform.operatingSystem),
        STile(icon: Icons.info_rounded, iconColor: const Color(0xFF5B5FE6), title: 'نسخه‌ی برنامه', value: kAppVersion),
        STile(icon: Icons.event_rounded, iconColor: const Color(0xFF14B87D), title: 'تاریخ شروع استفاده', value: _profWhen(Store.installAt)),
      ]);

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return SettingsScaffold(title: 'پروفایل', children: [
      _header(p),
      const SSection('گاوصندوق PRIVPN (بکاپ تنظیمات)'),
      _vault(p),
      const SSection('آمار مصرف روی این دستگاه'),
      _stats(p),
      const SSection('شخصی‌سازی'),
      _personal(p),
      const SSection('اطلاعات دستگاه'),
      _device(p),
    ]);
  }
}

class _PingCtl {
  bool cancelRequested = false;
  final ValueNotifier<int> total = ValueNotifier<int>(0);
  final Completer<void> _c = Completer<void>();
  Future<void> get cancelled => _c.future;
  String code = '';
  String name = '';
  String sub = '';
  void addPing(Object _) {}
  void cancel() {
    cancelRequested = true;
    if (!_c.isCompleted) _c.complete();
  }
}

_PingCtl? _activePing;

Future<String?> _runPingTest(BuildContext context, Future<String?> Function(_PingCtl ctl) test, String Function(String) errText) async {
  final ctl = _PingCtl();
  _activePing = ctl;
  try {
    return await Future.any<String?>([test(ctl), ctl.cancelled.then<String?>((_) => 'cancelled')]);
  } finally {
    if (identical(_activePing, ctl)) _activePing = null;
  }
}

class PingSpinner extends StatefulWidget {
  const PingSpinner({super.key});

  @override
  State<PingSpinner> createState() => _PingSpinnerState();
}

class _PingSpinnerState extends State<PingSpinner> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        width: 24,
        height: 24,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, __) => CustomPaint(painter: _SpinPainter(_c.value)),
        ),
      ),
    );
  }
}

const Color _spinGreen = Color(0xFF29E07F);

class _SpinPainter extends CustomPainter {
  final double t;
  _SpinPainter(this.t);

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(2.5, 2.5, size.width - 5, size.height - 5);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..color = _spinGreen.withOpacity(0.15);
    canvas.drawArc(r, 0, 6.2832, false, track);
    final a = t * 6.2832;
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.8
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: 6.2832,
        colors: [_spinGreen.withOpacity(0), _spinGreen],
        transform: GradientRotation(a - 1.9),
      ).createShader(r);
    canvas.drawArc(r, a - 1.9, 1.9, false, arc);
    final c = r.center;
    final rad = r.width / 2;
    final head = Offset(c.dx + rad * math.cos(a), c.dy + rad * math.sin(a));
    canvas.drawCircle(head, 3.4, Paint()..color = _spinGreen.withOpacity(0.35)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    canvas.drawCircle(head, 2.1, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_SpinPainter o) => o.t != t;
}
