import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_v2ray/flutter_v2ray.dart';
import 'app_tunnel.dart';
import 'store.dart';
import 'xray_config.dart';

typedef AndroidStatusCb = void Function(String state, int up, int down, int upSpeed, int downSpeed, String duration);

/// تنظیمات کاربر که `applyUserTuning` لازم دارد — از اینجا (لایهٔ Flutter)
/// به `xray_config` تزریق می‌شود تا آن فایل بدون `store.dart`/`dart:ui`
/// بماند و تست‌های مستقل `dart run` بتوانند آن را import کنند.
Map<String, dynamic> _tuned(Map<String, dynamic> cfg) => applyUserTuning(
      cfg,
      blockQuic: Store.getBool('block_quic', false),
      blockTorrent: Store.getBool('block_torrent', false),
      blockStun: Store.getBool('block_stun', true),
      dnsChoice: Store.getInt('dns_choice', 0),
      muxOn: Store.getBool('mux_on', false),
    );

class AndroidVpn {
  FlutterV2ray? _v2;

  bool get supported => true;

  // ---------- مسیر قطعی کتابخانه‌های بومی ----------
  // nativeLibraryDir را از خودِ اندروید می‌گیریم؛ حدس‌زدن از روی /proc/self/maps
  // روی بعضی دستگاه‌ها خالی برمی‌گشت و همه‌ی پینگ/اتصال‌های sing-box با
  // «هسته در نسخه‌ی برنامه نیست» می‌مرد.
  static const MethodChannel _ch = MethodChannel('privpn/update');
  static String? _nativeLibDir;
  static bool _dirProbed = false;
  static String _mapsNote = '';

  /// قبل از اولین پینگ/اتصال صدا زده می‌شود (در init) تا مسیر آماده باشد.
  static Future<void> probeCoreDir() async {
    if (_dirProbed) return;
    _dirProbed = true;
    try {
      final m = await _ch.invokeMapMethod<String, Object?>('coreDir');
      final d = '${m?['dir'] ?? ''}';
      if (d.isNotEmpty) _nativeLibDir = d;
    } catch (_) {
      // کانال در دسترس نیست (مثلاً شبیه‌ساز)؛ از جست‌وجوی محلی استفاده می‌شود.
    }
  }

  Future<void> init(AndroidStatusCb cb) async {
    await probeCoreDir();
    _v2 = FlutterV2ray(onStatusChanged: (s) {
      final up = _i(s.upload);
      final down = _i(s.download);
      final secs = _parseDur('${s.duration}');
      _notifUpdate(up: up, down: down, secs: secs);
      cb('${s.state}', up, down, _i(s.uploadSpeed), _i(s.downloadSpeed), '${s.duration}');
    });
    await _v2!.initializeV2Ray(
      notificationIconResourceType: 'drawable',
      notificationIconResourceName: 'ic_stat_logo',
    );
  }

  /// «h:mm:ss» (یا «mm:ss») پلاگین → ثانیه.
  ///
  /// قبلاً فقط بخش اول رشته به‌عنوان ثانیه خوانده می‌شد؛ برای 00:05:30 یعنی
  /// ۰ ثانیه و مدت در نوتیفیکیشن همیشه صفر می‌ماند.
  static int _parseDur(String d) {
    final parts = d.trim().split(':').map((e) => int.tryParse(e) ?? 0).toList();
    if (parts.length == 3) return parts[0] * 3600 + parts[1] * 60 + parts[2];
    if (parts.length == 2) return parts[0] * 60 + parts[1];
    return parts.isEmpty ? 0 : parts.first;
  }

  // نوتیفیکیشن خودمان (دانلود/آپلود + پرچم + رقص نور): سرویس VPN پلاگین فقط
  // عنوان نشان می‌دهد و به‌روزرسانی‌اش نیاز به ری‌استارت سرویس دارد؛ اینجا
  // یک کانال جدا همان id نوتیفیکیشن را هر ثانیه بازنویسی می‌کند.
  static const MethodChannel _notif = MethodChannel('privpn/notif');
  static int _lastUp = 0, _lastDown = 0, _lastSecs = 0;

  /// کد کشور برای پرچم نوتیفیکیشن.
  ///
  /// کانفیگ‌های WireGuard/Proton و WARP فیلد `code` ندارند؛ قبلاً همین باعث
  /// می‌شد پرچم هیچ‌وقت نمایش داده نشود. مثل لیست لوکیشن‌ها از geoCache
  /// (نتیجهٔ معکوس‌جغرافیایی هاست) هم استفاده می‌شود.
  static String _countryCode() {
    if (_notifCountry.length == 2) return _notifCountry;
    final cfg = Store.config.value;
    var code = '${cfg?['code'] ?? ''}'.trim().toUpperCase();
    if (code.length != 2 && cfg != null) {
      final gc = _geoCodeOf('${cfg['link'] ?? ''}');
      if (gc.isNotEmpty) code = gc;
    }
    return code.length == 2 ? code : '';
  }

  /// کد کشورِ کش جغرافیایی برای یک لینک (بدون وابستگی به api.dart).
  static String _geoCodeOf(String link) {
    try {
      final u = Uri.parse(link.trim());
      final host = u.host;
      final gc = Store.geoCache[host];
      if (gc is List && gc.length == 2) return '${gc[1]}'.toUpperCase();
    } catch (_) {}
    return '';
  }

  static String _notifTitleOf() => _notifTitle.isNotEmpty
      ? _notifTitle
      : (Store.config.value == null
          ? 'Privpn VPN'
          : '${Store.config.value!['name'] ?? 'Privpn VPN'}');

  static Future<void> _notifUpdate({int? up, int? down, int? secs}) async {
    if (up != null) _lastUp = up;
    if (down != null) _lastDown = down;
    if (secs != null) _lastSecs = secs;
    try {
      await _notif.invokeMethod<void>('update', {
        'title': _notifTitleOf(),
        'country': _countryCode(),
        'up': _lastUp,
        'down': _lastDown,
        'secs': _lastSecs,
      });
    } catch (_) {}
  }

  /// شروع نوتیفیکیشن زنده‌ی اتصال (بعد از برقراری VPN).
  static Future<void> notifShow() async {
    try {
      await _notif.invokeMethod<void>('show', {
        'title': _notifTitleOf(),
        'country': _countryCode(),
        'up': _lastUp,
        'down': _lastDown,
        'secs': _lastSecs,
        'disconnectLabel': 'قطع اتصال',
      });
    } catch (_) {}
  }

  static Future<void> notifHide() async {
    try {
      await _notif.invokeMethod<void>('hide');
    } catch (_) {}
  }

  /// «قطع اتصال» از نوتیفیکیشن → همان مسیر دکمه‌ی داخل اپ.
  ///
  /// هندلر از بیرون داده می‌شود (vpn_service) تا این فایل به vpn_service
  /// وابسته نشود (وابستگی حلقه‌ای).
  static void notifListen(Future<void> Function() onDisconnect) {
    if (_notifListening) return;
    _notifListening = true;
    _notif.setMethodCallHandler((call) async {
      if (call.method == 'disconnect') {
        await onDisconnect();
      }
      return null;
    });
  }

  static bool _notifListening = false;

  /// ارسال مستقیم آمار به نوتیفیکیشن (موتورهایی مثل Firefox که جریان
  /// وضعیت flutter_v2ray ندارند). در دسکتاپ stub بی‌اثر است.
  static Future<void> notifPush({
    int? up,
    int? down,
    int? secs,
    String? country,
    String? title,
  }) async {
    if (country != null && country.length == 2) _notifCountry = country;
    if (title != null) _notifTitle = title;
    await _notifUpdate(up: up, down: down, secs: secs);
  }

  static String _notifCountry = '';
  static String _notifTitle = '';

  int _i(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;

  // profile 0: قوی‌ترین — outbound برنامه + فرگمنت (tlshello) + DoH رمزنگاری‌شده
  // profile 1: متوسط — outbound برنامه + DNS ساده از داخل تونل (AsIs)
  // profile 2: سازگار — کانفیگ پلاگین v2ray از لینک (مثل v2rayNG/V2Box) + DNS/مسیریابی ایمن؛ همان کانفیگی که «پینگ واقعی» با آن گرفته می‌شود
  // profile 3: خام/مستقیم — کانفیگ پلاگین بدون هیچ تغییری
  /// آیا پلاگین می‌تواند این لینک را خودش بخواند؟ (برای پروفایل خام)
  bool nativeParsable(String link) {
    try {
      final u = FlutterV2ray.parseFromURL(link);
      final m = jsonDecode(u.getFullConfiguration()) as Map<String, dynamic>;
      final outs = m['outbounds'] as List? ?? [];
      return outs.any((o) => o is Map && o['tag'] == 'proxy');
    } catch (_) {
      return false;
    }
  }

  String _config(String link, Map<String, dynamic> outbound, List<String> dns, {int profile = 0}) {
    // profile 3: «خام/مستقیم» — دقیقاً همان کانفیگی که پلاگین از لینک می‌سازد، بدون هیچ دستکاری (DNS، فرگمنت، مسیریابی)
    if (profile == 3 && nativeParsable(link) && !(Store.upstreamProxyEnabled && Store.upstreamProxy.trim().isNotEmpty)) {
      return FlutterV2ray.parseFromURL(link).getFullConfiguration();
    }
    if (profile == 2 && nativeParsable(link) && !(Store.upstreamProxyEnabled && Store.upstreamProxy.trim().isNotEmpty)) {
      final u = FlutterV2ray.parseFromURL(link);
      final nb = jsonDecode(u.getFullConfiguration()) as Map<String, dynamic>;
      final nouts = List<dynamic>.from(nb['outbounds'] as List? ?? []);
      if (!nouts.any((o) => o is Map && o['tag'] == 'direct')) nouts.add({'tag': 'direct', 'protocol': 'freedom', 'settings': {}});
      if (!nouts.any((o) => o is Map && o['tag'] == 'block')) nouts.add({'tag': 'block', 'protocol': 'blackhole', 'settings': {}});
      nb['outbounds'] = nouts;
      nb['dns'] = dnsBlock(dns, safe: true);
      final nr = Map<String, dynamic>.from(nb['routing'] as Map? ?? {});
      nr['domainStrategy'] = 'AsIs';
      final nrules = List<dynamic>.from(nr['rules'] as List? ?? []);
      // فقط بلاک STUN/TURN (جلوگیری از نشت IP)؛ بقیه‌ی مسیریابی همان پیش‌فرض پلاگین
      if (!nrules.any((r) => r is Map && '${r['port']}'.contains('3478'))) {
        nrules.insert(0, {'type': 'field', 'port': '3478,5349', 'outboundTag': 'block'});
      }
      nr['rules'] = nrules;
      nb['routing'] = nr;
      return jsonEncode(_tuned(nb));
    }
    Map<String, dynamic>? base;
    try {
      final u = FlutterV2ray.parseFromURL(link);
      base = jsonDecode(u.getFullConfiguration()) as Map<String, dynamic>;
    } catch (_) {}
    base ??= mobileBaseConfig();
    final outs = List<dynamic>.from(base['outbounds'] as List? ?? []);
    final i = outs.indexWhere((o) => o is Map && o['tag'] == 'proxy');
    if (i >= 0) {
      outs[i] = outbound;
    } else {
      outs.insert(0, outbound);
    }
    final upOut = parseUpstream(Store.upstreamProxyEnabled ? Store.upstreamProxy : '');
    if (upOut != null) {
      upOut['proxySettings'] = {'tag': 'proxy'};
      outs.insert(0, upOut);
    }
    base['outbounds'] = outs;
    if (dns.isNotEmpty) {
      final old = base['dns'] is Map ? Map<String, dynamic>.from(base['dns'] as Map) : <String, dynamic>{};
      old.addAll(dnsBlock(dns));
      base['dns'] = old;
    }
    return jsonEncode(_tuned(base));
  }

  Future<bool> start(String link, String remark, Map<String, dynamic> outbound, {List<String> dns = const [], int profile = 0}) async {
    final v2 = _v2;
    if (v2 == null) return false;
    if (!await v2.requestPermission()) return false;
    // «تونل‌سازی جداگانه»: برنامه‌هایی که نباید از VPN رد شوند
    final blocked = await AppTunnel.androidBlocked();
    v2.startV2Ray(
      remark: remark,
      config: _config(link, outbound, dns, profile: profile),
      proxyOnly: false,
      blockedApps: blocked,
      bypassSubnets: <String>[],
      notificationDisconnectButtonName: 'قطع اتصال',
    );
    return true;
  }

  /// نام بسته‌ی همین برنامه (برای مستثنا کردن خودش از VPN). اندروید: /proc/self/cmdline
  static String get packageName {
    try {
      final raw = File('/proc/self/cmdline').readAsBytesSync();
      final end = raw.indexOf(0);
      final n = utf8.decode(end < 0 ? raw : raw.sublist(0, end), allowMalformed: true).trim();
      // فرایندهای فرعی به‌شکل pkg:name هستند
      return n.split(':').first;
    } catch (_) {
      return '';
    }
  }

  /// آخرین گزارش تشخیص مسیر هسته (برای پیام خطا)
  static String libDiag = '';

  static List<String> _libDirCandidates() {
    final out = <String>[];
    void add(String d) {
      if (d.isNotEmpty && !out.contains(d)) out.add(d);
    }

    // 0) مسیر قطعی که خودِ اندروید داده (nativeLibraryDir از کانال)
    add(_nativeLibDir ?? '');

    // 1) /proc/self/maps — با خواندن تحمل‌پذیر: یک بایت نامعتبر UTF-8 یا یک خطِ
    // خراب نباید کل جست‌وجو را بکشد (قبلاً همین باعث می‌شد هیچ مسیری پیدا نشود
    // و پینگ/اتصال sing-box همه‌جا با «هسته پیدا نشد» شکست بخورد).
    final apks = <String>[];
    try {
      final text = utf8.decode(File('/proc/self/maps').readAsBytesSync(), allowMalformed: true);
      _mapsNote = text.isEmpty ? 'maps خالی' : '';
      for (final line in const LineSplitter().convert(text)) {
        try {
          final i = line.indexOf('/');
          if (i < 0) continue;
          var path = line.substring(i).trim();
          if (path.endsWith(' (deleted)')) path = path.substring(0, path.length - 10);
          final bang = path.indexOf('!/');
          if (bang > 0) path = path.substring(0, bang);
          if (path.endsWith('.apk')) {
            if (!apks.contains(path)) apks.add(path);
          } else if (path.endsWith('.so') && path.contains('/lib/') && !path.startsWith('/system') && !path.startsWith('/apex') && !path.startsWith('/vendor') && !path.startsWith('/data/dalvik-cache')) {
            add(path.substring(0, path.lastIndexOf('/')));
          }
        } catch (_) {}
      }
    } catch (e) {
      _mapsNote = 'maps خطا: ${_short(e)}';
    }
    // کنار base.apk همیشه پوشه‌ی lib/<abi> است (lib/arm64، lib/arm، lib/x86_64، lib/x86)
    for (final apk in apks) {
      final base = apk.substring(0, apk.lastIndexOf('/'));
      for (final abi in const ['arm64', 'arm', 'x86_64', 'x86', 'arm64-v8a', 'armeabi-v7a']) {
        add('$base/lib/$abi');
      }
    }

    // 2) اگر هنوز پوشه‌ای با libsingbox.so پیدا نشد، مستقیم در /data/app می‌گردیم؛
    //    نه به maps وابسته است و نه به هیچ حدسی — پوشه‌ی همین برنامه را پیدا می‌کند.
    if (!out.any(_hasCore)) {
      try {
        for (final e in Directory('/data/app').listSync(followLinks: false)) {
          if (e is! Directory) continue;
          var subs = <FileSystemEntity>[];
          try {
            subs = e.listSync(followLinks: false);
          } catch (_) {
            continue;
          }
          for (final s in subs) {
            if (s is! Directory) continue;
            for (final abi in const ['arm64', 'arm', 'x86_64', 'x86']) {
              final d = '${s.path}/lib/$abi';
              if (_hasCore(d)) add(d);
            }
          }
        }
      } catch (e) {
        final t = _short(e);
        _mapsNote = _mapsNote.isEmpty ? 'data/app: $t' : '$_mapsNote • $t';
      }
    }
    return out;
  }

  static bool _hasCore(String d) {
    try {
      return File('$d/libsingbox.so').existsSync();
    } catch (_) {
      return false;
    }
  }

  static String _short(Object e) {
    final t = '$e';
    return t.length > 70 ? t.substring(0, 70) : t;
  }

  /// پوشه‌ی کتابخانه‌های بومی (nativeLibraryDir)؛ باینری sing-box اینجا با نام libsingbox.so است.
  /// اولویت با پوشه‌ای است که واقعاً libsingbox.so در آن هست.
  static String? get nativeLibDir {
    final c = _libDirCandidates();
    for (final d in c) {
      if (_hasCore(d)) {
        libDiag = 'ok: $d';
        return d;
      }
    }
    // برای گزارش تشخیصی: محتوای هر پوشه تا معلوم شود آیا اصلاً extract شده یا نه
    final note = _mapsNote.isEmpty ? '' : ' • $_mapsNote';
    libDiag = c.isEmpty
        ? 'هیچ مسیری پیدا نشد$note'
        : 'بررسی‌شده: ${c.take(4).map((d) => '$d [${_dirSample(d)}]').join(' ، ')}$note';
    return c.isEmpty ? null : c.first;
  }

  /// نمونهٔ محتوای پوشهٔ کتابخانه‌ها (برای فهمیدن وضعیت extract روی دستگاه)
  static String _dirSample(String d) {
    try {
      final e = Directory(d).listSync().take(4).map((x) => x.path.split('/').last).join(',');
      return e.isEmpty ? 'خالی' : e;
    } catch (_) {
      return 'بدون دسترسی';
    }
  }

  /// مسیر قابل‌اجرای sing-box داخل APK (null = در این APK نیست)
  static String? get singboxPath {
    final d = nativeLibDir;
    if (d == null) return null;
    final f = File('$d/libsingbox.so');
    return f.existsSync() ? f.path : null;
  }

  /// پروفایل «زنجیره‌ی sing-box»: Xray (VPN اندروید) ← SOCKS محلی ← sing-box (Hysteria2 / TUIC / WireGuard).
  /// خود برنامه (و پروسه‌ی فرزند sing-box که UID یکسان دارد) از VPN مستثنا می‌شود تا ترافیک سرور
  /// دوباره داخل تونل نیفتد.
  String chainConfig(int socksPort, List<String> dns) {
    final base = mobileBaseConfig();
    final outs = List<dynamic>.from(base['outbounds'] as List);
    outs.removeWhere((o) => o is Map && o['tag'] == 'fragment');
    outs.insert(0, {
      'tag': 'proxy',
      'protocol': 'socks',
      'settings': {
        'servers': [
          {'address': '127.0.0.1', 'port': socksPort}
        ]
      },
    });
    base['outbounds'] = outs;
    // DNS ساده از داخل خود تونل؛ DoH مستقیم لازم نیست چون خود سرور sing-box دامنه‌ها را resolve می‌کند.
    base['dns'] = dnsBlock(dns, safe: true);
    final rout = Map<String, dynamic>.from(base['routing'] as Map? ?? {});
    rout['domainStrategy'] = 'AsIs';
    base['routing'] = rout;
    return jsonEncode(base);
  }

  Future<bool> startChain(String remark, int socksPort, {List<String> dns = const []}) async {
    final v2 = _v2;
    if (v2 == null) return false;
    if (!await v2.requestPermission()) return false;
    final me = packageName;
    final blocked = <String>{...await AppTunnel.androidBlocked(), if (me.isNotEmpty) me}.toList();
    v2.startV2Ray(
      remark: remark,
      config: chainConfig(socksPort, dns),
      proxyOnly: false,
      blockedApps: blocked,
      bypassSubnets: <String>[],
      notificationDisconnectButtonName: 'قطع اتصال',
    );
    return true;
  }

  Future<void> stop() async {
    _v2?.stopV2Ray();
  }

  // پینگ واقعی (Relay) به سبک V2rayNG: هسته‌ی v2ray کانفیگ را بالا می‌آورد و یک درخواست HTTP کامل
  // (generate_204) از داخل آن می‌زند؛ بدون نیاز به دسترسی VPN و بدون قطع اتصال فعلی. -1 یعنی Timeout/شکست.
  // نکته‌ی مهم: پلاگین flutter_v2ray تست‌ها را پشت‌سرهم (روی یک thread) اجرا می‌کند؛ پس این تابع باید فقط
  // وقتی صدا زده شود که نوبتِ همین تست رسیده باشد (VpnService.relayPing این را با یک دروازه تضمین می‌کند)
  // و Timeout از لحظه‌ی شروع واقعی تست حساب شود، نه از لحظه‌ی صف‌شدن. زمان‌سنج هسته‌ی libv2ray همان ۱۲ ثانیه‌ی V2rayNG است.
  Future<int> delay(String link, Map<String, dynamic> outbound, {List<String> dns = const []}) async {
    final v2 = _v2;
    if (v2 == null) return -1;
    // همان کانفیگی که برای اتصال ساخته می‌شود تست می‌شود تا «پینگ خوب» یعنی «اتصال خوب».
    // اول آدرسی که در شبکه‌ی فیلترشده هم جواب می‌ده (Cloudflare). قبلاً google
    // اول بود و چون در ایران Timeout می‌شد و بکاپ فقط بعد از ۲٫۵ ثانیه بررسی
    // می‌شد، هرگز امتحان نمی‌شد → همه‌ی پینگ‌های xray بی‌دلیل -1 می‌شدند.
    const urls = ['http://cp.cloudflare.com/generate_204', 'https://www.google.com/generate_204'];
    final cfg = _config(link, outbound, dns, profile: 2);
    final sw = Stopwatch()..start();
    for (var i = 0; i < urls.length; i++) {
      // آدرس پشتیبان فقط وقتی امتحان می‌شود که اولی به‌موقع جواب نداده باشد؛
      // اگر اولی تا Timeout طول کشید یعنی تونل اصلاً داده عبور نمی‌دهد.
      if (i > 0 && sw.elapsedMilliseconds > 9000) break;
      try {
        final d = await (v2 as dynamic)
            .getServerDelay(config: cfg, url: urls[i])
            .timeout(const Duration(seconds: 13), onTimeout: () => -1);
        final ms = d is int ? d : int.tryParse('$d') ?? -1;
        if (ms >= 1 && ms <= 12000) return ms;
      } catch (_) {}
    }
    return -1;
  }
}
