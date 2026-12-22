import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'api.dart';
import 'cores.dart';
import 'singbox_config.dart';
import 'dns_tunnel.dart';
import 'store.dart';
import 'sfx.dart';
import 'sim_env.dart';
import 'app_tunnel.dart';
import 'vpn_android.dart';
import 'tor_engine.dart';
import 'geph_engine.dart';
import 'xray_config.dart';

enum Phase { off, connecting, on }

enum StepPhase { wait, run, done, fail }

class StepView {
  final String title;
  final String detail;
  final StepPhase state;
  const StepView(this.title, this.state, [this.detail = '']);
}

class PingRes {
  final String name;
  final int ms;
  const PingRes(this.name, this.ms);
}

class _Sem {
  _Sem(this.n);
  int n;
  final List<Completer<void>> _q = [];

  Future<void> acquire() async {
    if (n > 0) {
      n--;
      return;
    }
    final c = Completer<void>();
    _q.add(c);
    await c.future;
  }

  void release() {
    if (_q.isNotEmpty) {
      _q.removeAt(0).complete();
    } else {
      n++;
    }
  }
}

class VpnStatus {
  final Phase phase;
  final int up, down, upSpeed, downSpeed, seconds;
  const VpnStatus(this.phase, {this.up = 0, this.down = 0, this.upSpeed = 0, this.downSpeed = 0, this.seconds = 0});
  static const idle = VpnStatus(Phase.off);
}

class VpnService with WidgetsBindingObserver {
  static final VpnService I = VpnService._();
  VpnService._();

  final ValueNotifier<VpnStatus> status = ValueNotifier(VpnStatus.idle);
  final ValueNotifier<Geo?> geo = ValueNotifier(null);
  final ValueNotifier<String> note = ValueNotifier('');

  final ValueNotifier<List<StepView>> steps = ValueNotifier(const []);
  final ValueNotifier<List<DnsResult>> dnsResults = ValueNotifier(const []);
  final ValueNotifier<List<PingRes>> pingResults = ValueNotifier(const []);
  final _Sem _winSem = _Sem(Platform.isAndroid ? 4 : 8);
  final _Sem _pingSem = _Sem(16);

  final _Sem _v2Gate = _Sem(1);
  int _pingEpoch = 0;
  final Set<Process> _pingProcs = {};

  final Map<String, int> pingCache = {};
  DateTime? pingCacheAt;
  final ValueNotifier<int> pingCacheRev = ValueNotifier(0);
  bool _cacheUsed = false;
  bool _bgPinging = false;
  List<DnsResult> _dns = const [];
  DnsTunnelSession? _tunnel;
  bool _askingPermission = false;
  bool _leftApp = false;
  Timer? _clearSteps;
  final AndroidVpn _android = AndroidVpn();
  bool _ready = false;
  Process? _proc;
  Process? _sbProc;
  File? _sbCfg;
  bool _sbDead = false;
  final Map<String, String> _ipCache = {};
  Timer? _tick;
  Timer? _ping;
  int _lastUp = 0;
  int _lastDown = 0;
  String _protocol = '';
  String _transport = '';
  String _session = '';
  final ValueNotifier<int> health = ValueNotifier(0);
  final ValueNotifier<int> homeRev = ValueNotifier(0);

  Future<void> _captureHome() async {
    try {
      final g = await Api.geo(attempts: 1);
      if (g == null || g.code.length != 2) return;
      if (status.value.phase != Phase.connecting || _reported) return;
      await Store.setStr('homeGeoCode', g.code.toUpperCase());
      homeRev.value++;
    } catch (_) {}
  }

  Timer? _healthT;
  int _healthFails = 0;
  bool _reported = false;
  bool _connectSent = false;
  bool _connecting = false;
  bool _cancel = false;
  bool _procDead = false;
  String lastError = '';

  final List<String> attemptLog = [];

  String lastTarget = '';
  String _connId = '';

  void _alog(String s) {
    final d = DateTime.now();
    String z(int n) => n.toString().padLeft(2, '0');
    var line = '${z(d.hour)}:${z(d.minute)}:${z(d.second)} $s'.replaceAll('\n', ' ');
    if (line.length > 260) line = line.substring(0, 260);
    attemptLog.add(line);
    if (attemptLog.length > 32) attemptLog.removeAt(0);
  }

  String targetLabel(Map<String, dynamic> cfg) {
    final link = '${cfg['link']}';
    var proto = 'unknown', tr = '', se = '';
    try {
      final info = parseLink(link);
      if (info.protocol.isNotEmpty) proto = info.protocol;
      if (info.transport.isNotEmpty) tr = '/${info.transport}';
      final sec = '${(info.outbound?['streamSettings'] as Map?)?['security'] ?? ''}';
      if (sec.isNotEmpty && sec != 'none') se = '/$sec';
    } catch (_) {}
    return '${cfgTitle(cfg)} | $proto$tr$se | ${Api.hostPortOf(link)} | ${cfg['id']}';
  }

  static String profileName(int p) {
    switch (p) {
      case 2:
        return 'سازگار (مثل v2rayNG)';
      case 3:
        return 'خام/مستقیم';
      case 1:
        return 'DNS ساده';
      default:
        return 'فرگمنت+DoH';
    }
  }
  Timer? _cfgTimer;

  bool get supported => SimEnv.active || Platform.isAndroid || _desktop;

  static bool get _desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  static String get _sep => Platform.pathSeparator;
  static String get _appDir => File(Platform.resolvedExecutable).parent.path;
  static String get _xrayDir => '$_appDir${_sep}xray';
  static String get _xrayExe => '$_xrayDir$_sep${Platform.isWindows ? 'xray.exe' : 'xray'}';
  static String _tmpFile(String name) => '${Directory.systemTemp.path}$_sep$name';

  Future<void>? _initF;

  Future<void> init() => _initF ??= _doInit();

  Future<void> _doInit() async {
    if (_ready) return;
    _ready = true;
    if (SimEnv.active) {
      Store.configs.addListener(_cfgChanged);
      _cfgTimer = Timer.periodic(const Duration(seconds: 3), (_) => Api.pollConfigs());
      return;
    }
    WidgetsBinding.instance.addObserver(this);
    Store.configs.addListener(_cfgChanged);
    _cfgTimer = Timer.periodic(const Duration(seconds: 3), (_) => Api.pollConfigs());
    unawaited(Cores.refresh());
    Timer.periodic(const Duration(seconds: 45), (_) => Cores.refresh());
    if (Platform.isAndroid) {
      await _android.init(_onAndroid);
    } else if (_desktop) {
      unawaited(_cleanupDesktopStartup());
    }
  }

  Future<void> _cleanupDesktopStartup() async {
    try {
      if (Platform.isWindows) {
        await Process.run('taskkill', ['/F', '/IM', 'xray.exe']);
        await Process.run('taskkill', ['/F', '/IM', 'sing-box.exe']);
      } else {
        await Process.run('pkill', ['-9', '-x', 'xray']);
        await Process.run('pkill', ['-9', '-x', 'sing-box']);
      }
    } catch (_) {}
    await _setProxy(false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (!_connecting || _askingPermission) return;
    if (!Platform.isAndroid) return;
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      _leftApp = true;
      _cancel = true;
      note.value = 'از برنامه خارج شدی؛ اتصال لغو شد';
    }
  }

  String _cancelCode() => _leftApp ? 'left_app' : 'cancelled';

  static const List<String> _titles = [
    'ساخت تونل شخصی',
    'بررسی مسیر امن',
    'پینگ واقعی همه‌ی لوکیشن‌ها و انتخاب کمترین',
    'برقراری اتصال امن',
  ];

  void _resetSteps({bool exact = false}) {
    _clearSteps?.cancel();
    dnsResults.value = const [];
    pingResults.value = const [];
    final t = List<String>.from(_titles);
    if (exact) t[2] = 'تست پینگ لوکیشن انتخابی';
    steps.value = [for (final x in t) StepView(x, StepPhase.wait)];
  }

  void _step(int i, StepPhase st, [String detail = '']) {
    final l = List<StepView>.from(steps.value);
    if (i < 0 || i >= l.length) return;
    l[i] = StepView(l[i].title, st, detail);
    steps.value = l;
  }

  void _clearStepsLater(int seconds) {
    _clearSteps?.cancel();
    _clearSteps = Timer(Duration(seconds: seconds), () {
      if (!_connecting) {
        steps.value = const [];
        dnsResults.value = const [];
        pingResults.value = const [];
      }
    });
  }

  List<String> _dnsXray() => [for (final r in _dns.where((e) => e.ok)) r.xray];

  void _onAndroid(String state, int up, int down, int upSpeed, int downSpeed, String duration) {
    if (state == 'CONNECTED') {
      status.value = VpnStatus(Phase.on,
          up: up, down: down, upSpeed: upSpeed, downSpeed: downSpeed, seconds: _parseDuration(duration));
      if (!_connecting && !_reported) _afterConnected(Store.config.value);
    } else if (state == 'CONNECTING') {
      if (status.value.phase != Phase.on) status.value = const VpnStatus(Phase.connecting);
    } else {
      if (_connecting) return;
      _afterDisconnected();
    }
  }

  int _parseDuration(String d) {
    final p = d.split(':').map((e) => int.tryParse(e) ?? 0).toList();
    if (p.length == 3) return p[0] * 3600 + p[1] * 60 + p[2];
    if (p.length == 2) return p[0] * 60 + p[1];
    return int.tryParse(d) ?? 0;
  }

  String _newSession() {
    final r = Random.secure();
    return List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> _afterConnected(Map<String, dynamic>? cfg) async {
    if (_reported) return;
    _reported = true;
    playConnectSound(); // صدای «وصل شد» — همین لحظهٔ وصل شدن، بدون تأخیر (قابل خاموش کردن از تنظیمات پیشرفته)
    if (cfg != null) {
      final info = parseLink('${cfg['link']}');
      _protocol = info.protocol;
      _transport = info.transport;
    }
    _session = _newSession();
    await Future.delayed(const Duration(milliseconds: 500));
    if (!_reported) return;
    var g = await Api.geo(proxy: _desktop ? '127.0.0.1:10809' : null);

    for (var i = 0; i < 4 && _reported && g != null && g.code.toUpperCase() == 'IR' && cfg != null && '${cfg['code'] ?? ''}'.toUpperCase() != 'IR'; i++) {
      await Future.delayed(const Duration(milliseconds: 1500));
      g = await Api.geo(proxy: _desktop ? '127.0.0.1:10809' : null, attempts: 1) ?? g;
    }
    if (!_reported) return;
    geo.value = g;
    _healthFails = g == null ? 2 : 0;
    health.value = g == null ? 2 : 1;
    _healthT?.cancel();
    _healthT = Timer.periodic(const Duration(seconds: 25), (_) async {
      if (!_reported || status.value.phase != Phase.on) return;
      final r = await Api.geo(proxy: _desktop ? '127.0.0.1:10809' : null, attempts: 1);
      if (!_reported) return;
      if (r == null) {
        _healthFails++;
        if (_healthFails >= 2) health.value = 2;
      } else {
        _healthFails = 0;
        health.value = 1;
        if (geo.value == null) geo.value = r;
      }
    });
    if (g == null) _retryGeo();
    await Api.event({
      'type': 'connect',
      'session': _session,
      'configId': cfg == null ? '' : '${cfg['id']}',
      'protocol': _protocol,
      'transport': _transport,
      'country': g?.country ?? '',
    });
    _connectSent = true;
    if (Platform.isWindows && Store.autoTimezoneSync) {
      unawaited(Api.syncWindowsTimezone(g?.code ?? (cfg == null ? '' : '${cfg['code'] ?? ''}')));
    }
    _ping?.cancel();
    _alerted = false;
    _remindDone = false;
    _capDone = false;
    if (Store.getBool('haptic', true)) HapticFeedback.mediumImpact();
    _ping = Timer.periodic(const Duration(seconds: 60), (_) {
      final st = status.value;
      Api.event({'type': 'ping', 'session': _session, 'up': st.up, 'down': st.down, 'seconds': st.seconds});
      _applyLimits(st);
    });
  }

  bool _alerted = false;
  bool _remindDone = false;
  bool _capDone = false;

  void _applyLimits(VpnStatus st) {
    if (st.phase != Phase.on) return;
    final h = Store.autoOffHours;
    if (h > 0 && st.seconds >= h * 3600) {
      if (Store.getBool('advNotif', true)) note.value = 'اتصال بعد از $h ساعت، طبق تنظیمات قطع شد';
      disconnect();
      return;
    }
    final mb = Store.usageAlertMb;
    if (mb > 0 && !_alerted && (st.up + st.down) >= mb * 1048576) {
      _alerted = true;
      if (Store.getBool('advNotif', true)) note.value = 'مصرف این اتصال به ${fmtBytes(mb * 1048576)} رسید';
    }
    final rh = Store.getInt('remind_h', 0);
    if (rh > 0 && !_remindDone && st.seconds >= rh * 3600) {
      _remindDone = true;
      if (Store.getBool('advNotif', true)) note.value = 'حدود $rh ساعت است که وصل هستی';
    }
    final cap = Store.getInt('total_cap_gb', 0);
    if (cap > 0 && !_capDone && (Store.statUp + Store.statDown + st.up + st.down) >= cap * 1073741824) {
      _capDone = true;
      if (Store.getBool('advNotif', true)) note.value = 'مصرف کل این دستگاه به $cap گیگابایت رسید';
    }
  }

  Future<void> _retryGeo() async {
    for (var i = 0; i < 6 && _reported && geo.value == null; i++) {
      await Future.delayed(const Duration(seconds: 6));
      if (!_reported || geo.value != null) return;
      final g = await Api.geo(proxy: _desktop ? '127.0.0.1:10809' : null, attempts: 1);
      if (!_reported) return;
      if (g != null) {
        geo.value = g;
        _healthFails = 0;
        health.value = 1;
      }
    }
  }

  void _cfgChanged() {
    final id = _connId;
    if (id.isEmpty || status.value.phase != Phase.on) return;
    if (Store.configs.value.any((c) => '${c['id']}' == id)) return;
    note.value = 'این کانفیگ توسط ادمین حذف شد؛ اتصال قطع شد';
    disconnect();
  }

  void _afterDisconnected() {
    if (_connectSent && Store.getBool('haptic', true)) HapticFeedback.heavyImpact();
    _connId = '';
    unawaited(_killSb());
    final s = status.value;
    if (_connectSent) {
      unawaited(Store.addUsage(s.up, s.down, s.seconds));
      Api.event({'type': 'disconnect', 'session': _session, 'up': s.up, 'down': s.down, 'seconds': s.seconds});
    }
    _reported = false;
    _connectSent = false;
    _ping?.cancel();
    _tick?.cancel();
    _healthT?.cancel();
    health.value = 0;
    status.value = VpnStatus.idle;
    geo.value = null;
  }

  Future<String?> _simConnect(bool allServers) async {
    if (_connecting) return 'busy';
    final list = allServers ? List<Map<String, dynamic>>.from(Store.configs.value) : Store.candidates();
    if (list.isEmpty) return 'no_config';
    _connecting = true;
    _cancel = false;
    lastError = '';
    attemptLog.clear();
    _resetSteps(exact: false);
    health.value = 0;
    status.value = const VpnStatus(Phase.connecting);
    unawaited(_captureHome());
    try {
      for (var i = 0; i < 28 && !_cancel; i++) {
        await Future.delayed(const Duration(milliseconds: 250));
      }
      if (_cancel) {
        status.value = VpnStatus.idle;
        return 'cancelled';
      }
      final sc = SimEnv.scenario.value;
      if (sc == 1 || sc == 3) {
        status.value = VpnStatus.idle;
        return sc == 3 ? 'no_valid_ping' : 'error';
      }
      final cfg = list.first;
      final code = '${cfg['code'] ?? ''}'.toUpperCase();
      geo.value = Geo('203.0.113.${10 + list.length}', targetLabel(cfg), code.length == 2 ? code : 'DE');
      _reported = true;
      var secs = 0;
      final rnd = Random();
      _tick?.cancel();
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        secs++;
        final bad = SimEnv.scenario.value == 2;
        final d = bad ? 0 : 200000 + rnd.nextInt(2200000);
        final u = bad ? 0 : 40000 + rnd.nextInt(500000);
        final o = status.value;
        status.value = VpnStatus(Phase.on, up: o.up + u, down: o.down + d, upSpeed: u, downSpeed: d, seconds: secs);
      });
      status.value = const VpnStatus(Phase.on);
      health.value = sc == 2 ? 2 : 1;
      return null;
    } finally {
      _connecting = false;
    }
  }

  Future<String?> connect({bool allServers = false}) async {
    if (SimEnv.active) return _simConnect(allServers);
    if (_connecting) return 'busy';
    if (!supported) return 'unsupported';
    final list = allServers ? List<Map<String, dynamic>>.from(Store.configs.value) : Store.candidates();
    if (list.isEmpty) return 'no_config';
    final sid = Store.serverId;
    final exact = !allServers && sid.isNotEmpty && !sid.startsWith('loc:') && list.length == 1;
    await init();
    _connecting = true;
    _cancel = false;
    _leftApp = false;
    lastError = '';
    attemptLog.clear();
    lastTarget = '';
    _resetSteps(exact: exact);
    _alog('شروع اتصال • حالت: ${allServers ? 'اتصال خودکار هنگام ورود (همه‌ی کانفیگ‌ها)' : exact ? 'سرور انتخاب‌شده' : sid.startsWith('loc:') ? 'لوکیشن انتخاب‌شده' : 'خودکار (کمترین پینگ)'} • ${list.length} کانفیگ');
    health.value = 0;
    status.value = const VpnStatus(Phase.connecting);
    unawaited(_captureHome());
    var err = 'error';
    try {
      // Hysteria / TUIC / WireGuard مستقیم وصل می‌شوند؛ نیازی به تونل شخصی، تست DNS و تست پینگ جداگانه ندارند.
      final direct = list.every(_isDirectCfg);
      final pre = direct ? null : await _prepare();
      if (pre != null) {
        err = pre;
      } else {
        var r = direct ? await _connectDirect(list) : (exact ? await _connectExact(list.first) : await _connectBest(list));
        // سرور انتخاب‌شده (تک‌کانفیگی که خودکار انتخاب شده، مثلاً Tor) جواب نداد →
        // به‌جای شکست کل اتصال، همه‌ی کانفیگ‌ها تست می‌شوند تا «یک کانفیگ» گلوگاه نباشد.
        if (r != null && exact && !_cancel && r != 'permission' && r != 'no_core' && r != 'core_missing') {
          final all = List<Map<String, dynamic>>.from(Store.configs.value);
          if (all.length > 1) {
            _alog('سرور انتخاب‌شده جواب نداد [$r]؛ تست همه‌ی ${all.length} کانفیگ');
            _resetSteps(exact: false);
            final allDirect = all.every(_isDirectCfg);
            r = allDirect ? await _connectDirect(all) : await _connectBest(all);
          }
        }
        if (r == null) {
          _clearStepsLater(2);
          return null;
        }
        err = r;
      }
    } catch (e) {
      lastError = '$e';
      err = 'error';
    } finally {
      _connecting = false;
      note.value = '';
    }
    await _stopCore();
    status.value = VpnStatus.idle;
    _clearStepsLater(5);
    return err;
  }

  bool _isDirectCfg(Map<String, dynamic> cfg) {
    try {
      return parseLink('${cfg['link']}').engine == 'singbox';
    } catch (_) {
      return false;
    }
  }

  /// اتصال مستقیم: بدون تونل شخصی/DNS/پینگ؛ کانفیگ‌ها به ترتیب (اول کمترین پینگ کش‌شده) امتحان می‌شوند.
  Future<String?> _connectDirect(List<Map<String, dynamic>> all) async {
    final list = List<Map<String, dynamic>>.from(all);
    int pg(Map<String, dynamic> c) {
      final v = pingCache['${c['id']}'] ?? -1;
      return Api.validPing(v) ? v : 1 << 30;
    }

    list.sort((a, b) => pg(a).compareTo(pg(b)));
    for (var i = 0; i < 4; i++) {
      if (i < steps.value.length) _step(i, StepPhase.done);
    }
    _step(3, StepPhase.run, 'در حال اتصال...');
    var err = 'timeout';
    for (final cfg in list.take(8)) {
      if (_cancel) return _cancelCode();
      final r = await _attempt(cfg);
      if (_cancel) {
        await _stopCore();
        return _cancelCode();
      }
      if (r == null) {
        await Store.setConfig(cfg);
        _connId = '${cfg['id']}';
        _step(3, StepPhase.done, 'متصل شد');
        unawaited(_afterConnected(cfg));
        return null;
      }
      err = r;
      if (r == 'permission' || r == 'no_core' || r == 'core_missing') {
        _step(3, StepPhase.fail, _shortErr(r));
        return r;
      }
      await _stopCore();
    }
    _step(3, StepPhase.fail, _shortErr(err));
    return err;
  }

  Future<String?> _prepare() async {
    _step(0, StepPhase.run, 'در حال ساخت تونل شخصی...');

    _tunnel = null;
    try {
      _tunnel = await DnsTunnelSession.create();
    } catch (e) {
      _alog('ساخت تونل شخصی ناموفق بود؛ ادامه بدون آن: ${'$e'.length > 80 ? '$e'.substring(0, 80) : e}');
    }
    if (_cancel) return _cancelCode();
    _step(0, StepPhase.done, _tunnel != null ? 'تونل شخصی ساخته شد' : 'تونل شخصی رد شد • اتصال مستقیم');

    _step(1, StepPhase.run, 'در حال بررسی مسیر امن...');
    note.value = 'در حال بررسی مسیر امن...';
    final found = <DnsResult>[];
    try {
      final probing = DnsProbe.probeAll(onResult: (r) {
        dnsResults.value = [...dnsResults.value, r];
        if (r.ok) found.add(r);
      });
      final firstOk = Completer<void>();
      unawaited(probing.then((_) {
        if (!firstOk.isCompleted) firstOk.complete();
      }).catchError((_) {
        if (!firstOk.isCompleted) firstOk.complete();
      }));

      final sw = Stopwatch()..start();
      while (!firstOk.isCompleted && sw.elapsedMilliseconds < 2500 && !_cancel) {
        await Future.delayed(const Duration(milliseconds: 40));
        if (found.isNotEmpty && sw.elapsedMilliseconds > 300) break;
      }
    } catch (e) {
      _alog('تست DNS خطا داد؛ ادامه بدون DNS: ${'$e'.length > 80 ? '$e'.substring(0, 80) : e}');
    }
    if (_cancel) return _cancelCode();
    final ok = List<DnsResult>.from(found)..sort((a, b) => a.ms.compareTo(b.ms));
    if (ok.isEmpty) {

      _dns = const [];
      _alog('هیچ DNS رمزنگاری‌شده‌ای جواب نداد؛ اتصال با DNS پیش‌فرض');
      _step(1, StepPhase.done, 'مسیر امن جواب نداد • اتصال مستقیم رمزنگاری‌شده');
      return null;
    }
    _dns = ok;
    if (DnsTunnelSession.configured && _tunnel != null) {
      _step(1, StepPhase.run, 'در حال اتصال تونل شخصی...');
      try {
        final hs = await _tunnel!.handshake(ok);
        if (_cancel) return _cancelCode();
        if (!hs.ok) {

          _alog('دست‌دهی تونل DNS بدون پاسخ؛ ادامه بدون آن');
          _step(1, StepPhase.done, 'مسیر امن بدون پاسخ • ادامه‌ی اتصال');
          return null;
        }
      } catch (e) {
        _alog('دست‌دهی تونل DNS خطا داد؛ ادامه بدون آن');
        _step(1, StepPhase.done, 'مسیر امن خطا داد • ادامه‌ی اتصال');
        return null;
      }
    }
    _step(1, StepPhase.done, 'کمترین پینگ: ${ok.first.ms}ms');
    return null;
  }

  static String _shortErr(String r) {

    return 'اتصال برقرار نشد';
  }

  Future<String?> _connectExact(Map<String, dynamic> cfg) async {
    final id = '${cfg['id']}';
    var title = cfgTitle(cfg);
    _step(2, StepPhase.run, 'در حال تست پینگ همین لوکیشن...');
    note.value = 'در حال تست پینگ $title...';
    final ms = await relayPing('${cfg['link']}', id: id);
    if (_cancel) return _cancelCode();
    if (title.length > 16) title = title.substring(0, 16);
    pingResults.value = [PingRes(title, ms)];
    pingCacheAt = DateTime.now();
    final valid = Api.validPing(ms);
    _alog('پینگ واقعی «${cfgTitle(cfg)}»: ${valid ? '${ms}ms' : 'ناموفق/Timeout'}');
    _step(2, StepPhase.done, valid ? 'پینگ همین لوکیشن: ${ms}ms' : 'پینگ جواب نداد • تلاش مستقیم برای اتصال');
    _step(3, StepPhase.run, 'در حال اتصال...');
    var err = 'timeout';
    for (var k = 0; k < 1; k++) {
      if (_cancel) return _cancelCode();
      note.value = valid ? 'اتصال با پینگ ${ms}ms' : 'در حال اتصال...';
      final r = await _attempt(cfg);
      if (_cancel) {
        await _stopCore();
        return _cancelCode();
      }
      if (r == null) {
        await Store.setConfig(cfg);
        _connId = id;
        _step(3, StepPhase.done, valid ? 'متصل شد • پینگ ${ms}ms' : 'متصل شد');
        unawaited(_afterConnected(cfg));
        return null;
      }
      err = r;
      if (r == 'permission' || r == 'no_core') {
        _step(3, StepPhase.fail, r == 'permission' ? 'دسترسی VPN داده نشد' : 'هسته اتصال پیدا نشد');
        return r;
      }
      await _stopCore();
    }
    _step(3, StepPhase.fail, _shortErr(err));
    return err;
  }

  Future<String?> _connectBest(List<Map<String, dynamic>> all) async {
    final list = List<Map<String, dynamic>>.from(all);
    var err = 'no_valid_ping';
    var anyValid = false;
    final tried = <String>{};

    Future<String?> tryOne(Map<String, dynamic> cfg, int ms) async {
      note.value = ms >= 1 ? 'اتصال با پینگ ${ms}ms' : 'در حال اتصال...';
      _alog('پینگ واقعی «${cfgTitle(cfg)}»: ${ms >= 1 ? '${ms}ms' : 'بدون پینگ معتبر'}');
      final r = await _attempt(cfg);
      if (_cancel) {
        await _stopCore();
        return _cancelCode();
      }
      if (r == null) {
        await Store.setConfig(cfg);
        _connId = '${cfg['id']}';
        _step(3, StepPhase.done, ms >= 1 ? 'متصل شد • پینگ ${ms}ms' : 'متصل شد');
        unawaited(_afterConnected(cfg));
        return null;
      }
      err = r;
      if (r == 'permission' || r == 'no_core') {
        _step(3, StepPhase.fail, r == 'permission' ? 'دسترسی VPN داده نشد' : 'هسته اتصال پیدا نشد');
        return r;
      }
      await _stopCore();
      return '';
    }

    final at = pingCacheAt;
    final useCache = at != null &&
        DateTime.now().difference(at).inSeconds < 120 &&
        list.every((c) => pingCache.containsKey('${c['id']}'));
    _cacheUsed = true;
    if (useCache) {
      final cached = <MapEntry<Map<String, dynamic>, int>>[
        for (final c in list)
          if (Api.validPing(pingCache['${c['id']}'] ?? -1)) MapEntry(c, pingCache['${c['id']}']!)
      ]..sort((x, y) => x.value.compareTo(y.value));
      if (cached.isNotEmpty) {
        anyValid = true;
        _step(2, StepPhase.done, 'کمترین پینگ (کش): ${cached.first.value}ms');
        _step(3, StepPhase.run, 'در حال اتصال...');
        for (final e in cached) {
          if (_cancel) return _cancelCode();
          tried.add('${e.key['id']}');
          final r = await tryOne(e.key, e.value);
          if (r != '') return r;
        }
      }
    }

    final rest = [for (final c in list) if (!tried.contains('${c['id']}')) c];
    if (anyValid) _step(2, StepPhase.run, 'کش جواب نداد؛ تست تازه...');
    else _step(2, StepPhase.run, 'در حال تست پینگ واقعی سرورها...');

    final leftover = <Map<String, dynamic>>[];

    Future<String?> testChunk(List<Map<String, dynamic>> chunk, bool early) async {
      note.value = 'در حال تست پینگ واقعی...';
      final ms = List<int>.filled(chunk.length, -2);

      final alive = <int>[for (var i = 0; i < chunk.length; i++) i];
      alive.sort();
      for (final i in alive) {
        if (_cancel) return _cancelCode();
        final c = chunk[i];
        final v = await relayPing('${c['link']}', id: '${c['id']}');
        ms[i] = v;
        var nm = cfgTitle(c);
        if (nm.length > 16) nm = nm.substring(0, 16);
        pingResults.value = [...pingResults.value, PingRes(nm, v)];
      }
      final bad = [for (var i = 0; i < chunk.length; i++) if (!Api.validPing(ms[i])) cfgTitle(chunk[i])];
      if (bad.isNotEmpty) {
        _alog('پینگ واقعی ناموفق/Timeout: ${bad.length} از ${chunk.length} کانفیگ (${bad.take(8).join('، ')})');
      }
      pingCacheAt = DateTime.now();
      if (_cancel) return _cancelCode();
      final idx = [
        for (var i = 0; i < chunk.length; i++)
          if (Api.validPing(ms[i])) i
      ]..sort((a, b) => ms[a].compareTo(ms[b]));
      if (idx.isEmpty) return '';
      if (!anyValid) {
        anyValid = true;
        _step(2, StepPhase.done, 'کمترین پینگ واقعی: ${ms[idx.first]}ms');
        _step(3, StepPhase.run, 'در حال اتصال...');
      }
      for (final i in idx) {
        if (_cancel) return _cancelCode();
        final r = await tryOne(chunk[i], ms[i]);
        if (r != '') return r;
      }
      return '';
    }

    final batch = max(rest.length, 1);
    for (var s = 0; s < rest.length; s += batch) {
      if (_cancel) return _cancelCode();
      final r = await testChunk(rest.sublist(s, min(s + batch, rest.length)), true);
      if (r != '') return r;
    }
    if (leftover.isNotEmpty) {
      final again = List<Map<String, dynamic>>.from(leftover);
      leftover.clear();
      for (var s = 0; s < again.length; s += batch) {
        if (_cancel) return _cancelCode();
        final r = await testChunk(again.sublist(s, min(s + batch, again.length)), false);
        if (r != '') return r;
      }
    }
    if (!anyValid) {
      _step(2, StepPhase.done, 'پینگ جواب نداد • تلاش مستقیم برای اتصال');
      _step(3, StepPhase.run, 'در حال اتصال...');
      for (final c in list.take(5)) {
        if (_cancel) return _cancelCode();
        final r = await tryOne(c, 0);
        if (r != '') return r;
      }
      _step(3, StepPhase.fail, 'هیچ‌کدام از کانفیگ‌ها وصل نشد • ${_shortErr(err)}');
      return err == 'no_valid_ping' ? 'timeout' : err;
    }
    _step(3, StepPhase.fail, 'هیچ‌کدام از کانفیگ‌های سالم وصل نشد • ${_shortErr(err)}');
    return err;
  }

  Future<void> startBackgroundPing({bool force = false}) async {
    if (_bgPinging || _connecting || !supported) return;

    final list = List<Map<String, dynamic>>.from(Store.candidates());
    if (list.isEmpty) return;
    final at = pingCacheAt;
    if (!force && at != null && DateTime.now().difference(at).inMinutes < 5 && list.every((c) => pingCache.containsKey('${c['id']}'))) return;
    _bgPinging = true;
    try {
      await init();
      var next = 0;
      Future<void> worker() async {
        while (!_connecting) {
          final i = next++;
          if (i >= list.length) return;
          final c = list[i];
          await relayPing('${c['link']}', id: '${c['id']}');
        }
      }

      await Future.wait([for (var k = 0; k < 8; k++) worker()]);
      pingCacheAt = DateTime.now();
      pingCacheRev.value++;
    } catch (_) {
    } finally {
      _bgPinging = false;
    }
  }

  void cancelPings() {
    _pingEpoch++;
    for (final p in _pingProcs.toList()) {
      try {
        p.kill();
      } catch (_) {}
    }
    _pingProcs.clear();
  }

  /// موتورهایی که پینگ ناموفق دادند را می‌بندد تا اتصال بعدی روی پروسهٔ
  /// نیمه‌مرده بازاستفاده نشود (start گپ فقط به زنده بودن پروسه اعتماد نمی‌کند،
  /// ولی نگه‌داشتنشان حافظه و سوکت هم می‌گیرد).
  Future<void> dropIdleEngines() async {
    try {
      await GephEngine.stop();
    } catch (_) {}
  }

  Future<int> relayPing(String link, {String? id}) async {
    await init();
    if (SimEnv.active) {
      await Future.delayed(Duration(milliseconds: 250 + link.hashCode.abs() % 700));
      final ms = SimEnv.scenario.value == 3 ? -1 : 55 + link.hashCode.abs() % 260;
      if (id != null) pingCache[id] = ms;
      return ms;
    }
    final info = parseLink(link);
    if (info.outbound == null) {
      if (id != null) pingCache[id] = -1;
      return -1;
    }
    // پینگ Tor از همان پروسه در حال اجرا استفاده میکند؛ تعویض گروه فقط موقع اتصال
    // واقعی در _attemptCore انجام میشود تا پینگ گروهها سریع بماند (یک بار bootstrap).

    if (!Cores.allows(link)) {
      if (id != null) pingCache[id] = -1;
      return -1;
    }
    final epoch = _pingEpoch;
    await _pingSem.acquire();
    if (epoch != _pingEpoch) {
      _pingSem.release();
      return -1;
    }
    var ms = -1;
    final useGate = Platform.isAndroid && info.engine == 'xray';
    var gated = false;
    try {
      if (useGate) {
        await _v2Gate.acquire();
        gated = true;
        if (epoch != _pingEpoch) return -1;
      }

      final Future<int> f;
      if (info.engine == 'tor') {
        // پینگ فقط «آیا از این مسیر اینترنت داریم» را می‌سنجد؛ گروه پل‌ها فقط
        // برای اتصال واقعی مهم است. قبلاً اینجا setGroup زده می‌شد و چون
        // هر کانفیگ گروه خودش را دارد، setGroup پروسهٔ Tor را برای هر
        // کانفیگ stop و دوباره bootstrap می‌کرد (تا ۱۱۰ ثانیه هر بار) و
        // همهٔ کانفیگ‌ها Timeout می‌شدند.
        f = Platform.isAndroid ? TorEngine.delay() : Future<int>.value(-1);
      } else if (info.engine == 'geph') {
        final secret = '${info.outbound?['secret'] ?? ''}';
        f = Platform.isAndroid && secret.isNotEmpty
            ? GephEngine.start(
                secret: secret,
                bootstrapSec: 60,
                exitConstraint: info.outbound?['exit_constraint'])
                .then((ok) => ok ? GephEngine.delay(timeoutSec: 12) : -1)
            : Future<int>.value(-1);
      } else if (info.engine != 'xray') {

        f = (_desktop || Platform.isAndroid) && info.engine == 'singbox' ? _sbDelay(link) : Future<int>.value(-1);
      } else {

        f = Platform.isAndroid ? _android.delay(link, info.outbound!, dns: _dnsXray()) : (_desktop ? _winDelay(link) : Future<int>.value(-1));
      }

      // تایم‌اوت بیرونی: sing-box تا ~۱۷ ثانیه، Tor تا ~۱۱۴ ثانیه (۱۲ خواندن پل + ۹۰ بالا آمدن + ۱۲ پروکسی)
      // کار می‌کنند؛ ۱۴ ثانیه همیشه زودتر می‌رسید و پینگ حتی با هسته‌ی سالم -1 می‌شد.
      final budget = useGate ? 28 : (info.engine == 'singbox' ? 24 : (info.engine == 'geph' ? 80 : (info.engine == 'tor' ? 140 : 14)));
      ms = await f.timeout(Duration(seconds: budget), onTimeout: () => -1);
    } catch (_) {
      ms = -1;
    } finally {
      if (gated) _v2Gate.release();
      _pingSem.release();
    }
    if (epoch != _pingEpoch) return -1;
    if (id != null) {
      pingCache[id] = ms;
      pingCacheRev.value++;
    }
    return ms;
  }

  Future<int> _freePort() async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final p = s.port;
    await s.close();
    return p;
  }

  Future<int> _winDelay(String link) async {
    final exe = _xrayExe;
    if (!File(exe).existsSync()) return -1;
    final epoch = _pingEpoch;
    await _winSem.acquire();
    if (epoch != _pingEpoch) {
      _winSem.release();
      return -1;
    }
    Process? p;
    File? f;
    try {
      final hp = await _freePort();
      final sp = await _freePort();
      final ap = await _freePort();
      final conf = buildXrayConfig(link, httpPort: hp, socksPort: sp, apiPort: ap, profile: 2);
      if (conf == null) return -1;
      f = File(_tmpFile('privpn_ping_${hp}_${DateTime.now().microsecondsSinceEpoch}.json'));
      await f.writeAsString(jsonEncode(conf));
      p = await Process.start(exe, ['run', '-c', f.path], workingDirectory: _xrayDir);
      _pingProcs.add(p);
      p.stdout.listen((_) {});
      p.stderr.listen((_) {});
      var up = false;
      for (var i = 0; i < 70; i++) {
        if (epoch != _pingEpoch) return -1;
        try {
          final s = await Socket.connect('127.0.0.1', hp, timeout: const Duration(milliseconds: 150));
          s.destroy();
          up = true;
          break;
        } catch (_) {
          await Future.delayed(const Duration(milliseconds: 40));
        }
      }
      if (!up) return -1;
      return await Api.delayVia('127.0.0.1:$hp');
    } catch (_) {
      return -1;
    } finally {
      if (p != null) _pingProcs.remove(p);
      p?.kill();
      try {
        f?.deleteSync();
      } catch (_) {}
      _winSem.release();
    }
  }

  Future<String?> _attempt(Map<String, dynamic> cfg) async {
    lastTarget = targetLabel(cfg);
    _alog('شروع اتصال به: $lastTarget');
    final sw = Stopwatch()..start();
    final r = await _attemptCore(cfg);
    final t = '${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)}s';
    final why = r == null || lastError.trim().isEmpty ? '' : ' • ${lastError.trim()}';
    _alog(r == null ? 'نتیجه: متصل شد ($t)' : 'نتیجه: ناموفق [$r] ${connReasonFa(r)}$why ($t)');
    return r;
  }

  /// خلاصهٔ وضعیت مسیریابی هستهٔ sing-box برای گزارش تشخیصی (مسیر + دیاگنوستیک extract)
  String get coreDiag => 'singbox=${AndroidVpn.singboxPath ?? 'یافت‌نشد'} • ${AndroidVpn.libDiag}';

  /// وضعیت پلتفرم برای گزارش تشخیصی: هستهٔ VPN اندروید و کتابخانهٔ Tor.
  /// برای تشخیصِ «فیکسها روی این دستگاه هستند یا نه» (مثلاً uid پروسهٔ u0_a…
  /// و مسیر فعلی کتابخانه‌ها که بعد از هر آپدیت عوض می‌شود).
  String get androidDiag {
    if (!Platform.isAndroid) return 'desktop';
    return 'vpn=${status.value.phase} • '
        'tor=${TorEngine.running ? 'up:${TorEngine.socksPort}' : 'down'}';
  }

  Future<String?> _attemptCore(Map<String, dynamic> cfg) async {
    final link = '${cfg['link']}';
    final info = parseLink(link);
    if (info.outbound == null) return 'bad_link';
    // Tor با گروه مربوطه بالا میآید (پلهای متفاوت برای هر کانفیگ) سپس پینگ/اتصال.
    final group = '${info.outbound?['group'] ?? ''}';
    if (info.engine == 'tor' && group.isNotEmpty) await TorEngine.setGroup(group);
    _protocol = info.protocol;
    _transport = info.transport;
    if (!Cores.allows(link)) return 'core_disabled';
    if (info.engine == 'amneziawg') return 'awg_unsupported';
    if (info.engine == 'tor') {
      if (Platform.isAndroid) return _attemptTor(cfg);
      return 'core_missing';
    }
    if (info.engine == 'geph') {
      if (Platform.isAndroid) {
        // secret داخل لینک است (geph://SECRET[@CC]#name)، نه داخل ردیف کانفیگ.
        // قبلاً cfg['secret'] خوانده می‌شد که همیشه خالی بود → bad_link.
        final patched = <String, dynamic>{
          ...cfg,
          'secret': '${info.outbound?['secret'] ?? ''}',
          'exit_constraint': info.outbound?['exit_constraint'],
        };
        return _attemptGeph(patched);
      }
      return 'core_missing';
    }
    if (info.engine != 'xray') {
      if (info.engine == 'singbox' && Platform.isAndroid) return _attemptSingboxAndroid(cfg, link);
      if (info.engine == 'singbox' && _desktop) return _attemptSingbox(link);
      return 'core_missing';
    }
    if (Platform.isAndroid) {

      const order = [2, 3, 1, 0];
      var last = 'timeout';
      for (var n = 0; n < order.length; n++) {
        final profile = order[n];
        final pn = profileName(profile);
        if (_cancel) return _cancelCode();
        if (n >= 1) {
          await _android.stop();
          await Future.delayed(const Duration(milliseconds: 600));
          if (_cancel) return _cancelCode();
          status.value = const VpnStatus(Phase.connecting);
        }
        note.value = n == 0 ? 'در حال اتصال...' : 'در حال اتصال (روش $pn)...';
        bool ok;
        _askingPermission = true;
        try {
          ok = await _android.start(link, cfgTitle(cfg), info.outbound!, dns: profile == 3 ? const <String>[] : _dnsXray(), profile: profile);
        } finally {
          await Future.delayed(const Duration(milliseconds: 400));
          _askingPermission = false;
        }
        if (!ok) {
          _alog('روش «$pn»: دسترسی VPN داده نشد');
          return 'permission';
        }
        if (!await _waitOn(const Duration(seconds: 10))) {
          _alog('روش «$pn»: هسته تا ۱۰ ثانیه بالا نیامد');
          last = 'timeout';
          continue;
        }

        final chk = await Api.tunnelCheck();
        if (_cancel) return _cancelCode();
        if (!chk.ok) {
          _alog('روش «$pn»: تونل بالا آمد ولی ${chk.detail}');
          last = chk.code;
          continue;
        }
        _alog('روش «$pn»: متصل شد و داده عبور کرد • ${chk.detail}');
        return null;
      }
      return last;
    }
    return _attemptWindows(link);
  }

  Future<bool> _waitOn(Duration max) async {
    final end = DateTime.now().add(max);
    while (DateTime.now().isBefore(end)) {
      if (_cancel) return false;
      if (status.value.phase == Phase.on) return true;
      await Future.delayed(const Duration(milliseconds: 120));
    }
    return false;
  }

  static String get _sbDir => '$_appDir${_sep}singbox';
  static String get _sbExe => Platform.isAndroid ? (AndroidVpn.singboxPath ?? '') : '$_sbDir$_sep${Platform.isWindows ? 'sing-box.exe' : 'sing-box'}';

  Future<int> _sbDelay(String link) async {
    final exe = _sbExe;
    if (exe.isEmpty || !File(exe).existsSync()) {
      _alog('پینگ sing-box: باینری پیدا نشد (${AndroidVpn.libDiag})');
      return -1;
    }
    var sb = parseSingboxLink(link);
    if (sb == null) {
      _alog('پینگ sing-box: لینک قابل پارس نیست');
      return -1;
    }
    final resolved = await _withIp(sb);
    if (resolved != null) {
      sb = resolved;
    } else {
      // resolve نشد (مثلاً DNS آلوده)؛ با نام دامنه ادامه می‌دهیم تا خود sing-box حل کند.
      // قبلاً روی اندروید همین‌جا بی‌صدا -1 برمی‌گشت و پینگ WARP همیشه می‌مرد.
      _alog('پینگ sing-box: resolve ناموفق ${sb.host}؛ با نام دامنه ادامه می‌دهیم');
    }
    final epoch = _pingEpoch;
    await _winSem.acquire();
    // سمافور گرفته شد؛ اگر در صف بودیم و تست لغو شده epoch عوض شده است.
    // (قبلاً return -1 بدون release باعث نشت سمافور و Timeout شدن بقیه می‌شد.)
    if (epoch != _pingEpoch) {
      _winSem.release();
      return -1;
    }
    Process? p;
    File? f;
    try {
      final hp = await _freePort();
      final conf = buildSingboxConfig(sb, httpPort: hp, socksPort: hp, template: Cores.templateFor(link), android: Platform.isAndroid);
      if (conf == null) return -1;
      f = File(_tmpFile('privpn_sb_ping_${hp}_${DateTime.now().microsecondsSinceEpoch}.json'));
      await f.writeAsString(jsonEncode(conf));
      p = await Process.start(exe, ['run', '-c', f.path], workingDirectory: Platform.isAndroid ? Directory.systemTemp.path : _sbDir);
      _pingProcs.add(p);
      final sbuf = StringBuffer();
      void feed(String s) {
        if (sbuf.length < 500) sbuf.write(s);
      }

      p.stdout.transform(utf8.decoder).listen(feed, onError: (_) {});
      p.stderr.transform(utf8.decoder).listen(feed, onError: (_) {});
      final portDeadline = DateTime.now().add(const Duration(seconds: 8));
      var up = false;
      while (DateTime.now().isBefore(portDeadline)) {
        if (epoch != _pingEpoch) return -1;
        try {
          final s = await Socket.connect('127.0.0.1', hp, timeout: const Duration(milliseconds: 150));
          s.destroy();
          up = true;
          break;
        } catch (_) {
          await Future.delayed(const Duration(milliseconds: 40));
        }
      }
      if (!up) {
        _alog('پینگ sing-box: پورت باز نشد • ${sbuf.toString().trim()}');
        return -1;
      }
      // WARP روی مسیرهای کند (Handshake اول) به بیش از ۳ ثانیه نیاز دارد.
      // کلِ این تابع باید قبل از تایم‌اوت بیرونیِ relayPing تمام شود وگرنه
      // پینگ -1 می‌خورد و پروسه‌ی sing-box یتیم می‌ماند.
      var ms = await Api.delayVia('127.0.0.1:$hp', timeoutSec: 6)
          .timeout(const Duration(seconds: 8), onTimeout: () => -1);
      if (!Api.validPing(ms)) {
        // اولین بستهٔ WireGuard ممکن است handshake کند و گم شود؛ یک بار
        // دیگر با مهلت بیشتر (مسیر فیلترشده کند است).
        await Future<void>.delayed(const Duration(milliseconds: 400));
        ms = await Api.delayVia('127.0.0.1:$hp', timeoutSec: 10)
            .timeout(const Duration(seconds: 12), onTimeout: () => -1);
      }
      if (!Api.validPing(ms)) _alog('پینگ sing-box: تست HTTP جواب نداد (ms=$ms) • ${sbuf.toString().trim()}');
      return ms;
    } catch (e) {
      _alog('پینگ sing-box: خطا $e');
      return -1;
    } finally {
      if (p != null) _pingProcs.remove(p);
      p?.kill();
      try {
        f?.deleteSync();
      } catch (_) {}
      _winSem.release();
    }
  }

  Future<String?> _attemptSingbox(String link) async {
    final exe = _sbExe;
    if (!File(exe).existsSync()) {
      lastError = 'sing-box در این مسیر پیدا نشد: $exe';
      return 'core_missing';
    }
    final sb0 = parseSingboxLink(link);
    if (sb0 == null) return 'bad_link';
    final sb = (await _withIp(sb0)) ?? sb0;
    final conf = buildSingboxConfig(sb, httpPort: 10809, socksPort: 10808, template: Cores.templateFor(link));
    if (conf == null) return 'bad_link';
    try {
      if (Platform.isWindows) {
        await Process.run('taskkill', ['/F', '/IM', 'sing-box.exe']);
      } else {
        await Process.run('pkill', ['-9', '-x', 'sing-box']);
      }
    } catch (_) {}
    final cfgFile = File(_tmpFile('privpn_singbox.json'));
    await cfgFile.writeAsString(jsonEncode(conf));
    _procDead = false;
    final p = await Process.start(exe, ['run', '-c', cfgFile.path], workingDirectory: _sbDir);
    _proc = p;
    final buf = StringBuffer();
    p.stdout.transform(utf8.decoder).listen((s) {
      if (buf.length < 2000) buf.write(s);
    });
    p.stderr.transform(utf8.decoder).listen((s) {
      if (buf.length < 2000) buf.write(s);
    });
    p.exitCode.then((_) {
      _procDead = true;
      if (identical(_proc, p) && !_connecting && status.value.phase != Phase.off) _stopWindowsState();
    });
    await Future.delayed(const Duration(milliseconds: 1500));
    if (_procDead) {
      lastError = buf.toString();
      return 'core_failed';
    }
    var pm = -1;
    for (var k = 0; k < 3 && !_cancel; k++) {
      pm = await Api.reachMs(proxy: '127.0.0.1:10809', timeout: 6);
      if (pm >= 1 && pm <= 8000) break;
      await Future.delayed(const Duration(milliseconds: 600));
    }
    if (pm < 1 || pm > 8000) return 'no_internet';
    await _setProxy(true);
    status.value = const VpnStatus(Phase.on);
    _tick?.cancel();
    final sw = Stopwatch()..start();

    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (status.value.phase == Phase.on) status.value = VpnStatus(Phase.on, seconds: sw.elapsedMilliseconds ~/ 1000);
    });
    return null;
  }

  Future<void> _killSb() async {
    final p = _sbProc;
    _sbProc = null;
    if (p != null) {
      try {
        p.kill(ProcessSignal.sigterm);
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 120));
      try {
        p.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }
    try {
      _sbCfg?.deleteSync();
    } catch (_) {}
    _sbCfg = null;
  }

  Future<SingboxLink?> _withIp(SingboxLink l) async {
    final h = l.host;
    if (h.isEmpty) return null;
    if (InternetAddress.tryParse(h) != null) return l;
    final c = _ipCache[h];
    if (c != null) return l.withServerIp(c);
    // WARP: اول IP شناخته‌شدهٔ کلودفلر — DNS ممکن است مسدود/خراب باشد یا فقط
    // AAAA (IPv6 ناقص) برگرداند؛ در هر دو حالت پینگ/اتصال وارپ می‌مرد.
    String? ip = _knownWarpIp(h);
    if (ip != null) {
      _alog('WARP: بدون DNS، از IP شناخته‌شده $ip استفاده شد');
    } else {
      try {
        final r = await InternetAddress.lookup(h, type: InternetAddressType.IPv4).timeout(const Duration(seconds: 5));
        if (r.isNotEmpty) ip = r.first.address;
      } catch (_) {}
      if (ip == null) {
        for (final u in const ['https://1.1.1.1/dns-query', 'https://8.8.8.8/dns-query']) {
          final id = Random().nextInt(65534) + 1;
          final a = await dohPost(u, dnsQuery(h, 1, id), timeoutMs: 3000);
          if (a != null) ip = _firstA(a);
          if (ip != null) break;
        }
      }
      if (ip == null) return null;
    }
    if (ip == null) return null;
    _ipCache[h] = ip;
    return l.withServerIp(ip);
  }

  /// IP آنی‌کست Cloudflare WARP — بدون وابستگی به DNS دستگاه
  static String? _knownWarpIp(String host) {
    final h = host.toLowerCase();
    if (h == 'engage.cloudflareclient.com' || h.endsWith('.cloudflareclient.com')) {
      return '162.159.192.1'; // تست‌شده: پاسخ 204 از همین IP
    }
    return null;
  }

  String? _firstA(Uint8List a) {
    if (a.length < 12) return null;
    final qd = (a[4] << 8) | a[5];
    final an = (a[6] << 8) | a[7];
    int skip(int o) {
      while (o < a.length) {
        final l = a[o];
        if (l == 0) return o + 1;
        if ((l & 0xC0) == 0xC0) return o + 2;
        o += l + 1;
      }
      return o;
    }

    var i = 12;
    for (var q = 0; q < qd; q++) {
      i = skip(i) + 4;
    }
    for (var k = 0; k < an && i < a.length; k++) {
      i = skip(i);
      if (i + 10 > a.length) return null;
      final t = (a[i] << 8) | a[i + 1];
      final rl = (a[i + 8] << 8) | a[i + 9];
      i += 10;
      if (t == 1 && rl == 4 && i + 4 <= a.length) return '${a[i]}.${a[i + 1]}.${a[i + 2]}.${a[i + 3]}';
      i += rl;
    }
    return null;
  }

  Future<bool> _portUp(int port, {int tries = 60}) async {
    for (var i = 0; i < tries; i++) {
      if (_sbDead || _cancel) return false;
      try {
        final s = await Socket.connect('127.0.0.1', port, timeout: const Duration(milliseconds: 150));
        s.destroy();
        return true;
      } catch (_) {
        await Future.delayed(const Duration(milliseconds: 100));
      }
    }
    return false;
  }

  String _lastLines(StringBuffer b) {
    final t = b.toString().trim().split('\n').where((e) => e.trim().isNotEmpty).toList();
    if (t.isEmpty) return '';
    return t.sublist(max(0, t.length - 3)).join('\n');
  }

  Future<String?> _attemptSingboxAndroid(Map<String, dynamic> cfg, String link) async {
    final exe = AndroidVpn.singboxPath;
    if (exe == null) {
      lastError = 'libsingbox.so کنار کتابخانه‌های برنامه پیدا نشد (${AndroidVpn.libDiag}). نسخه‌ی کامل (universal یا مخصوص معماری گوشی) را نصب کن؛ نه «شبیه ساز».';
      return 'core_missing';
    }
    final sb0 = parseSingboxLink(link);
    if (sb0 == null) return 'bad_link';
    note.value = 'در حال پیدا کردن آدرس سرور...';
    final sb = (await _withIp(sb0)) ?? sb0;
    if (_cancel) return _cancelCode();
    await _killSb();
    final httpPort = await _freePort();
    final socksPort = await _freePort();
    final conf = buildSingboxConfig(sb, httpPort: httpPort, socksPort: socksPort, template: Cores.templateFor(link), android: true);
    if (conf == null) return 'bad_link';
    final cf = File(_tmpFile('privpn_sb_$socksPort.json'));
    await cf.writeAsString(jsonEncode(conf));
    _sbCfg = cf;
    _sbDead = false;
    final log = StringBuffer();
    note.value = 'در حال بالا آوردن هسته‌ی sing-box...';
    Process p;
    try {
      p = await Process.start(exe, ['run', '-c', cf.path], workingDirectory: Directory.systemTemp.path);
    } catch (e) {
      lastError = '$e';
      return 'core_exec';
    }
    _sbProc = p;
    void feed(String s) {
      if (log.length < 4000) log.write(s);
    }

    p.stdout.transform(utf8.decoder).listen(feed, onError: (_) {});
    p.stderr.transform(utf8.decoder).listen(feed, onError: (_) {});
    unawaited(p.exitCode.then((code) {
      if (!identical(_sbProc, p)) return;
      _sbProc = null;
      _sbDead = true;
      if (!_connecting && status.value.phase == Phase.on) {
        note.value = 'هسته‌ی sing-box بسته شد (کد $code)؛ اتصال قطع شد';
        unawaited(_android.stop());
      }
    }));
    if (!await _portUp(socksPort)) {
      if (_cancel) return _cancelCode();
      lastError = _lastLines(log).isEmpty ? 'هسته بدون خروجی بسته شد یا پورت باز نشد' : _lastLines(log);
      return _sbDead ? 'core_failed' : 'core_timeout';
    }

    note.value = 'در حال تست مسیر سرور...';
    var ms = -1;
    for (var k = 0; k < 3 && !_cancel && !_sbDead; k++) {
      ms = await Api.reachMs(proxy: '127.0.0.1:$httpPort', timeout: 9);
      if (ms >= 1 && ms <= 9000) break;
    }
    if (_cancel) return _cancelCode();
    if (ms < 1 || ms > 9000) {
      final l = _lastLines(log);
      lastError = l.isEmpty ? 'هسته بالا آمد ولی از سرور جوابی نیامد' : l;
      return _sbDead ? 'core_failed' : 'tunnel_no_internet';
    }

    note.value = 'در حال برقراری VPN...';
    bool ok;
    _askingPermission = true;
    try {
      ok = await _android.startChain(cfgTitle(cfg), socksPort);
    } finally {
      await Future.delayed(const Duration(milliseconds: 400));
      _askingPermission = false;
    }
    if (!ok) {
      await _killSb();
      return 'permission';
    }
    if (!await _waitOn(const Duration(seconds: 10))) {
      await _killSb();
      return 'timeout';
    }

    var pm = -1;
    for (var k = 0; k < 3 && !_cancel && !_sbDead; k++) {
      pm = await Api.reachMs(proxy: '127.0.0.1:10809', timeout: 6);
      if (pm >= 1 && pm <= 8000) break;
      await Future.delayed(const Duration(milliseconds: 500));
    }
    if (pm < 1 || pm > 8000) {
      lastError = _lastLines(log);
      return 'chain_failed';
    }
    return null;
  }

  /// اتصال با موتور Tor + WebTunnel: بالا آوردن پروسه‌ی libtor.so، تست واقعی از
  /// داخل تونل، بعد زنجیره‌ی Xray VPN ← SOCKS محلیِ Tor (chainConfig outbound socks دارد).
  Future<String?> _attemptTor(Map<String, dynamic> cfg) async {
    _step(2, StepPhase.run, 'در حال بالا آوردن Tor (WebTunnel)...');
    note.value = 'در حال بالا آوردن Tor...';
    final up = await TorEngine.start(onLog: _alog, bootstrapSec: 110);
    if (!up) {
      lastError = TorEngine.lastError;
      return 'core_failed';
    }
    final socks = TorEngine.socksPort;
    _step(2, StepPhase.done, 'Tor متصل شد • SOCKS $socks');
    if (_cancel) {
      await TorEngine.stop();
      return _cancelCode();
    }

    note.value = 'در حال تست مسیر Tor...';
    final ms = await TorEngine.delay(timeoutSec: 10);
    if (!Api.validPing(ms)) {
      await TorEngine.stop();
      lastError = TorEngine.log.join(' | ');
      return 'tunnel_no_internet';
    }
    _step(2, StepPhase.done, 'پینگ Tor: ${ms}ms');
    if (_cancel) {
      await TorEngine.stop();
      return _cancelCode();
    }

    _step(3, StepPhase.run, 'در حال اتصال...');
    bool ok;
    _askingPermission = true;
    try {
      ok = await _android.startChain(cfgTitle(cfg), socks);
    } finally {
      await Future.delayed(const Duration(milliseconds: 400));
      _askingPermission = false;
    }
    if (!ok) {
      await TorEngine.stop();
      return 'permission';
    }
    if (!await _waitOn(const Duration(seconds: 10))) {
      await TorEngine.stop();
      return 'timeout';
    }
    var pm = -1;
    for (var k = 0; k < 3 && !_cancel; k++) {
      pm = await Api.reachMs(proxy: '127.0.0.1:10809', timeout: 6);
      if (pm >= 1 && pm <= 8000) break;
      await Future.delayed(const Duration(milliseconds: 500));
    }
    if (pm < 1 || pm > 8000) {
      lastError = TorEngine.log.join(' | ');
      await TorEngine.stop();
      return 'chain_failed';
    }
    return null;
  }

  Future<String?> _attemptGeph(Map<String, dynamic> cfg) async {
    _step(2, StepPhase.run, 'در حال بالا آوردن Geph...');
    note.value = 'در حال بالا آوردن Geph...';
    final secret = '${cfg['secret'] ?? ''}';
    if (secret.isEmpty) {
      lastError = 'کد حساب Geph وارد نشده — از صفحهٔ Geph حساب رایگان بساز';
      return 'bad_link';
    }
    final up = await GephEngine.start(
        secret: secret,
        bootstrapSec: 60,
        exitConstraint: cfg['exit_constraint']);
    if (!up) {
      lastError = GephEngine.lastError;
      return 'core_failed';
    }
    final socks = GephEngine.socksPort;
    _step(2, StepPhase.done, 'Geph متصل شد • SOCKS $socks');
    if (_cancel) {
      await GephEngine.stop();
      return _cancelCode();
    }

    note.value = 'در حال تست مسیر Geph...';
    final ms = await GephEngine.delay(timeoutSec: 12);
    if (!Api.validPing(ms)) {
      await GephEngine.stop();
      lastError = GephEngine.log.join(' | ');
      return 'tunnel_no_internet';
    }
    _step(2, StepPhase.done, 'پینگ Geph: ${ms}ms');
    if (_cancel) {
      await GephEngine.stop();
      return _cancelCode();
    }

    _step(3, StepPhase.run, 'در حال اتصال...');
    bool ok;
    _askingPermission = true;
    try {
      ok = await _android.startChain(cfgTitle(cfg), socks);
    } finally {
      await Future.delayed(const Duration(milliseconds: 400));
      _askingPermission = false;
    }
    if (!ok) {
      await GephEngine.stop();
      return 'permission';
    }
    if (!await _waitOn(const Duration(seconds: 10))) {
      await GephEngine.stop();
      return 'timeout';
    }
    var pm = -1;
    for (var k = 0; k < 3 && !_cancel; k++) {
      pm = await Api.reachMs(proxy: '127.0.0.1:10809', timeout: 6);
      if (pm >= 1 && pm <= 8000) break;
      await Future.delayed(const Duration(milliseconds: 500));
    }
    if (pm < 1 || pm > 8000) {
      lastError = GephEngine.log.join(' | ');
      await GephEngine.stop();
      return 'chain_failed';
    }
    return null;
  }

  Future<String?> _attemptWindows(String link) async {
    var last = 'no_internet';
    for (final profile in const [2, 3, 1]) {
      if (_cancel) return _cancelCode();
      _alog('روش «${profileName(profile)}»');
      final r = await _attemptDesktopOnce(link, profile);
      if (r == null) return null;
      _alog('روش «${profileName(profile)}» ناموفق [$r]');
      if (r == 'bad_link' || r == 'no_core' || _cancel) return r;
      last = r;
      try {
        _proc?.kill();
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 400));
    }
    return last;
  }

  Future<String?> _attemptDesktopOnce(String link, int profile) async {
    final conf = buildXrayConfig(
      link,
      httpPort: 10809,
      socksPort: 10808,
      dns: profile == 1 ? _dnsXray() : const <String>[],
      profile: profile,
      upstreamProxy: Store.upstreamProxyEnabled ? Store.upstreamProxy : null,
      tune: profile != 3,
      blockQuic: Store.getBool('block_quic', false),
      blockTorrent: Store.getBool('block_torrent', false),
      blockStun: Store.getBool('block_stun', true),
      dnsChoice: Store.getInt('dns_choice', 0),
      muxOn: Store.getBool('mux_on', false),
    );
    if (conf == null) return 'bad_link';
    final exe = _xrayExe;
    if (!File(exe).existsSync()) return 'no_core';
    try {
      if (Platform.isWindows) {
        await Process.run('taskkill', ['/F', '/IM', 'xray.exe']);
      } else {
        await Process.run('pkill', ['-9', '-x', 'xray']);
      }
    } catch (_) {}
    final cfgFile = File(_tmpFile('privpn_xray.json'));
    await cfgFile.writeAsString(jsonEncode(conf));
    _procDead = false;
    final p = await Process.start(exe, ['run', '-c', cfgFile.path], workingDirectory: _xrayDir);
    _proc = p;
    final buf = StringBuffer();
    p.stdout.transform(utf8.decoder).listen((s) {
      if (buf.length < 2000) buf.write(s);
    });
    p.stderr.transform(utf8.decoder).listen((s) {
      if (buf.length < 2000) buf.write(s);
    });
    p.exitCode.then((_) {
      _procDead = true;
      if (identical(_proc, p) && !_connecting && status.value.phase != Phase.off) _stopWindowsState();
    });
    await Future.delayed(const Duration(milliseconds: 1800));
    if (_procDead) {
      lastError = buf.toString();
      return 'core_failed';
    }
    var pm = -1;
    for (var k = 0; k < 3 && !_cancel; k++) {
      pm = await Api.reachMs(proxy: '127.0.0.1:10809');
      if (pm >= 1 && pm <= 8000) break;
      await Future.delayed(const Duration(milliseconds: 700));
    }
    if (pm < 1 || pm > 8000) return 'no_internet';
    await _setProxy(true);
    _lastUp = 0;
    _lastDown = 0;
    var secs = 0;
    status.value = const VpnStatus(Phase.on);
    _tick?.cancel();
    final sw = Stopwatch()..start();
    var lastMs = 0;
    var statsBusy = false;
    _tick = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (statsBusy) return;
      statsBusy = true;
      try {
        final t = await _queryStats(exe);
        final nowMs = sw.elapsedMilliseconds;
        final dt = (nowMs - lastMs) / 1000.0;
        lastMs = nowMs;
        final upS = dt > 0 ? ((t[0] - _lastUp) / dt).round() : 0;
        final downS = dt > 0 ? ((t[1] - _lastDown) / dt).round() : 0;
        _lastUp = t[0];
        _lastDown = t[1];
        secs = nowMs ~/ 1000;
        if (status.value.phase == Phase.on) {
          status.value = VpnStatus(Phase.on, up: t[0], down: t[1], upSpeed: upS < 0 ? 0 : upS, downSpeed: downS < 0 ? 0 : downS, seconds: secs);
        }
      } finally {
        statsBusy = false;
      }
    });
    return null;
  }

  Future<List<int>> _queryStats(String exe) async {
    try {
      final r = await Process.run(exe, ['api', 'statsquery', '--server=127.0.0.1:10085']);
      final m = jsonDecode('${r.stdout}') as Map<String, dynamic>;
      var up = 0;
      var down = 0;
      for (final s in (m['stat'] as List? ?? [])) {
        final n = '${s['name']}';
        final v = int.tryParse('${s['value']}') ?? 0;
        if (n.endsWith('>>>uplink') && n.contains('outbound>>>proxy')) up = v;
        if (n.endsWith('>>>downlink') && n.contains('outbound>>>proxy')) down = v;
      }
      return [up, down];
    } catch (_) {
      return [_lastUp, _lastDown];
    }
  }

  Future<void> _setProxy(bool on) async {

    if (on && !Store.getBool('sysProxy', true)) return;
    // تونل‌سازی جداگانه «فقط انتخاب‌شده‌ها»: پروکسی سیستم روشن نمی‌شود؛ برنامه‌ها با «اجرا با تونل» وصل می‌شوند
    if (on && AppTunnel.mode == TunnelMode.only) return;
    if (Platform.isWindows) {
      const key = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
      await Process.run('reg', ['add', key, '/v', 'ProxyEnable', '/t', 'REG_DWORD', '/d', on ? '1' : '0', '/f']);
      if (on) {

        await Process.run('reg', ['add', key, '/v', 'ProxyServer', '/t', 'REG_SZ', '/d', 'http=127.0.0.1:10809;https=127.0.0.1:10809;socks=127.0.0.1:10808', '/f']);

        try {
          await Process.run('reg', ['add', r'HKCU\Environment', '/v', 'HTTP_PROXY', '/t', 'REG_SZ', '/d', 'http://127.0.0.1:10809', '/f']);
          await Process.run('reg', ['add', r'HKCU\Environment', '/v', 'HTTPS_PROXY', '/t', 'REG_SZ', '/d', 'http://127.0.0.1:10809', '/f']);
          await Process.run('reg', ['add', r'HKCU\Environment', '/v', 'ALL_PROXY', '/t', 'REG_SZ', '/d', 'socks5://127.0.0.1:10808', '/f']);
        } catch (_) {}
      } else {
        try {
          await Process.run('reg', ['delete', r'HKCU\Environment', '/v', 'HTTP_PROXY', '/f']);
          await Process.run('reg', ['delete', r'HKCU\Environment', '/v', 'HTTPS_PROXY', '/f']);
          await Process.run('reg', ['delete', r'HKCU\Environment', '/v', 'ALL_PROXY', '/f']);
        } catch (_) {}
      }
    } else if (Platform.isMacOS) {
      await _setProxyMac(on);
    } else if (Platform.isLinux) {
      await _setProxyLinux(on);
    }
  }

  Future<void> _run(String exe, List<String> args) async {
    try {
      await Process.run(exe, args);
    } catch (_) {

    }
  }

  Future<void> _setProxyMac(bool on) async {
    try {
      final r = await Process.run('networksetup', ['-listallnetworkservices']);
      final services = '${r.stdout}'
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty && !e.startsWith('*') && !e.startsWith('An asterisk'))
          .toList();
      for (final svc in services) {
        if (on) {
          await _run('networksetup', ['-setwebproxy', svc, '127.0.0.1', '10809']);
          await _run('networksetup', ['-setsecurewebproxy', svc, '127.0.0.1', '10809']);
          await _run('networksetup', ['-setsocksfirewallproxy', svc, '127.0.0.1', '10808']);
        }
        final st = on ? 'on' : 'off';
        await _run('networksetup', ['-setwebproxystate', svc, st]);
        await _run('networksetup', ['-setsecurewebproxystate', svc, st]);
        await _run('networksetup', ['-setsocksfirewallproxystate', svc, st]);
      }
    } catch (_) {}
  }

  Future<void> _setProxyLinux(bool on) async {
    const g = 'org.gnome.system.proxy';
    if (on) {
      for (final proto in ['http', 'https']) {
        await _run('gsettings', ['set', '$g.$proto', 'host', '127.0.0.1']);
        await _run('gsettings', ['set', '$g.$proto', 'port', '10809']);
      }
      await _run('gsettings', ['set', '$g.socks', 'host', '127.0.0.1']);
      await _run('gsettings', ['set', '$g.socks', 'port', '10808']);
    }
    await _run('gsettings', ['set', g, 'mode', on ? 'manual' : 'none']);
    for (final kw in ['kwriteconfig6', 'kwriteconfig5']) {
      const grp = 'Proxy Settings';
      await _run(kw, ['--file', 'kioslaverc', '--group', grp, '--key', 'ProxyType', on ? '1' : '0']);
      if (on) {
        await _run(kw, ['--file', 'kioslaverc', '--group', grp, '--key', 'httpProxy', 'http://127.0.0.1 10809']);
        await _run(kw, ['--file', 'kioslaverc', '--group', grp, '--key', 'httpsProxy', 'http://127.0.0.1 10809']);
        await _run(kw, ['--file', 'kioslaverc', '--group', grp, '--key', 'socksProxy', 'socks5://127.0.0.1 10808']);
      }
    }
  }

  Future<void> _stopWindowsState() async {
    _proc = null;
    await _setProxy(false);
    if (Platform.isWindows && Store.autoTimezoneSync) {
      unawaited(Api.restoreWindowsTimezone());
    }
    _afterDisconnected();
  }

  Future<void> _stopCore() async {
    _tick?.cancel();
    if (Platform.isAndroid) {
      await _android.stop();
      await _killSb();
      await TorEngine.stop();
      await Future.delayed(const Duration(milliseconds: 400));
      if (_connecting) status.value = const VpnStatus(Phase.connecting);
    } else if (_desktop) {
      final p = _proc;
      _proc = null;
      p?.kill();
      await _setProxy(false);
      if (Platform.isWindows && Store.autoTimezoneSync) {
        unawaited(Api.restoreWindowsTimezone());
      }
      await Future.delayed(const Duration(milliseconds: 500));
    }
  }

  Future<void> disconnect() async {
    _cancel = true;
    if (SimEnv.active) {
      _afterDisconnected();
      return;
    }
    if (Platform.isAndroid) {
      await _android.stop();
      await _killSb();
      await TorEngine.stop();
      _afterDisconnected();
    } else if (_desktop) {
      final p = _proc;
      _proc = null;
      p?.kill();
      await _setProxy(false);
      if (Platform.isWindows && Store.autoTimezoneSync) {
        unawaited(Api.restoreWindowsTimezone());
      }
      _afterDisconnected();
    } else {
      status.value = VpnStatus.idle;
    }
  }
}

String connReasonFa(String code) {
  switch (code) {
    case 'no_internet':
      return 'تونل وصل شد ولی اینترنت واقعی عبور نکرد';
    case 'no_data':
      return 'تونل وصل شد و درخواست کوچک جواب داد ولی دانلود/آپلود واقعی عبور نکرد (MTU یا قطع داده)';
    case 'timeout':
      return 'هسته در ۱۰ ثانیه بالا نیامد';
    case 'core_failed':
      return 'هسته بالا آمد و بلافاصله بسته شد (کانفیگ/لینک مشکل دارد)';
    case 'core_timeout':
      return 'هسته اجرا شد ولی پورت محلی آماده نشد';
    case 'core_exec':
      return 'اجرای هسته روی این دستگاه ممکن نشد';
    case 'core_missing':
      return 'هسته‌ی این پروتکل در نسخه‌ی برنامه نیست';
    case 'no_core':
      return 'فایل هسته‌ی اتصال پیدا نشد';
    case 'tunnel_no_internet':
      return 'هسته sing-box بالا آمد ولی سرور جواب نداد (پورت/رمز/UDP یا فیلترینگ)';
    case 'chain_failed':
      return 'VPN بالا آمد ولی مسیر تا sing-box جواب نداد';
    case 'server_dns':
      return 'آدرس (دامنه) سرور resolve نشد';
    case 'permission':
      return 'کاربر دسترسی VPN را نداد';
    case 'bad_link':
      return 'لینک کانفیگ معتبر نیست';
    case 'core_disabled':
      return 'هسته توسط ادمین غیرفعال است';
    case 'no_valid_ping':
      return 'هیچ کانفیگی پینگ معتبر نداشت';
    case 'no_config':
      return 'کانفیگی دریافت نشده بود';
    case 'awg_unsupported':
      return 'AmneziaWG در این پلتفرم پشتیبانی نمی‌شود';
    default:
      return 'خطای نامشخص';
  }
}
