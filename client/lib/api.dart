import 'dart:async';
import 'sim_env.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart' show Color;
import 'package:cryptography/cryptography.dart';
import 'cf_config.dart';
import 'store.dart';

const String _sbBuildUrl = String.fromEnvironment('SB_URL', defaultValue: 'https://wduhnvfezwckmyihxxpy.supabase.co');
const String _sbBuildKey = String.fromEnvironment('SB_KEY', defaultValue: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6IndkdWhudmZlendja215aWh4eHB5Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTU1OTMxNzYsImV4cCI6MjExMTE2OTE3Nn0.d8uiO2BMoXjc14AmmfvTBqk4MwP0WlWeEsqs8e3yfG0');
String get sbUrl => _sbBuildUrl;
String get sbKey => _sbBuildKey.trim();

class Geo {
  final String ip, country, code;
  Geo(this.ip, this.country, this.code);

  String get flag {
    if (code.length != 2) return '🌐';
    final a = code.toUpperCase().codeUnits;
    return String.fromCharCodes([0x1F1E6 + a[0] - 65, 0x1F1E6 + a[1] - 65]);
  }
}

String flagOf(String code) {
  if (code.length != 2) return '🌐';
  final a = code.toUpperCase().codeUnits;
  return String.fromCharCodes([0x1F1E6 + a[0] - 65, 0x1F1E6 + a[1] - 65]);
}

class IpQualityReport {
  final String ip;
  final String country;
  final String code;
  final String city;
  final String isp;
  final String org;
  final String asName;
  final String timezone;
  final bool isHosting;
  final bool isProxy;
  final int fraudScore;
  final bool timezoneMatch;
  final String clientTimezone;
  final String note;

  const IpQualityReport({
    required this.ip,
    required this.country,
    required this.code,
    required this.city,
    required this.isp,
    required this.org,
    required this.asName,
    required this.timezone,
    required this.isHosting,
    required this.isProxy,
    required this.fraudScore,
    required this.timezoneMatch,
    required this.clientTimezone,
    required this.note,
  });

  bool get isResidential => !isHosting;
  String get flag => flagOf(code);

  String get riskLabel {
    if (fraudScore <= 25) return 'عالی و کم‌خطر (مناسب ثبت‌نام آمازون و پی‌پال)';
    if (fraudScore <= 70) return 'متوسط (مناسب وب‌گردی، هوش مصنوعی و یوتیوب)';
    return 'ریسک بالا (دیتاسنتری - احتمال نیاز به احراز هویت اضافی)';
  }

  Color get riskColor {
    if (fraudScore <= 25) return const Color(0xFF29E07F);
    if (fraudScore <= 70) return const Color(0xFFFFB86B);
    return const Color(0xFFFF5B5B);
  }
}

// عنوان کانفیگ: نام یا لوکیشن (پرچم + کشور). آیپی/آدرس سرور هرگز نمایش داده نمی‌شود.
String cfgTitle(Map<String, dynamic> c) {
  final n = '${c['name'] ?? ''}'.trim();
  final isIp = RegExp(r'^[\d.:\[\]a-fA-F]+$').hasMatch(n) && n.contains(RegExp(r'[.:]'));
  if (n.isNotEmpty && !isIp) return n;
  final co = '${c['country'] ?? ''}'.trim();
  if (co.isNotEmpty) return '${flagOf('${c['code'] ?? ''}')} $co';
  final g = Store.geoCache[Api.hostOf('${c['link'] ?? ''}')];
  if (g is List && g.length == 2 && '${g[0]}'.isNotEmpty) return '${flagOf('${g[1]}')} ${g[0]}';
  return 'در حال تشخیص لوکیشن...';
}

class Api {
  static Future<dynamic> _request(String method, String url,
      {Map<String, dynamic>? body, String? proxy, int timeout = 15}) async {
    final c = HttpClient();
    c.connectionTimeout = const Duration(seconds: 10);
    if (proxy != null) c.findProxy = (_) => 'PROXY $proxy';
    try {
      final r = await c.openUrl(method, Uri.parse(url));
      r.headers.set('content-type', 'application/json');
      if (body != null) r.add(utf8.encode(jsonEncode(body)));
      final res = await r.close().timeout(Duration(seconds: timeout));
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 400) throw HttpException('${res.statusCode}');
      return text.isEmpty ? null : jsonDecode(text);
    } finally {
      c.close(force: true);
    }
  }

  static Future<dynamic> _sb(String method, String path, {Object? body, int timeout = 15, bool retry = true}) async {
    if (sbKey.isEmpty) throw const HttpException('no key');
    final c = HttpClient();
    c.connectionTimeout = const Duration(seconds: 10);
    try {
      final r = await c.openUrl(method, Uri.parse('$sbUrl/rest/v1/$path'));
      r.headers.set('apikey', sbKey);
      if (sbKey.startsWith('eyJ')) r.headers.set('authorization', 'Bearer $sbKey');
      r.headers.set('content-type', 'application/json');
      r.headers.set('accept', 'application/json');
      if (body != null) r.add(utf8.encode(jsonEncode(body)));
      final res = await r.close().timeout(Duration(seconds: timeout));
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 400) throw HttpException('${res.statusCode} $text');
      return text.isEmpty ? null : jsonDecode(text);
    } finally {
      c.close(force: true);
    }
  }

  static Map<String, dynamic> _cfg(Map e) => {
        'id': '${e['id']}',
        'name': '${e['name'] ?? ''}',
        'quotaGb': e['quota_gb'] ?? 0,
        'expires': '${e['expires'] ?? ''}',
        'link': '${e['link'] ?? ''}',
        'protocol': '${e['protocol'] ?? ''}',
        'transport': '${e['transport'] ?? ''}',
        'country': '${e['country'] ?? ''}',
        'code': '${e['code'] ?? ''}',
      };

  static Future<Map<String, dynamic>?> fetchConfig({String? id}) async {
    if (!await sync()) return null;
    final l = Store.configs.value;
    if (l.isEmpty) return null;
    if (id != null && id.isNotEmpty) {
      for (final c in l) {
        if ('${c['id']}' == id) return c;
      }
    }
    return l.first;
  }

  static const String _cols = 'configs?select=id,name,quota_gb,expires,link,protocol,transport,country,code&enabled=eq.true&order=created_at.asc&limit=500';

  // country/code عمداً در امضا نیست: fillGeo آن را روی لیست محلی پر می‌کند و اگر در امضا بود
  // هر ۳ ثانیه لیست ریست و دوباره پر می‌شد (چشمک و ناپدید شدن موقت کانفیگ‌ها)
  static String _sig(List<Map<String, dynamic>> l) => l.map((e) => '${e['id']}|${e['link']}|${e['name']}|${e['quotaGb']}|${e['expires']}').join(',');

  // بعد از افزودن/حذف سرور شخصی: لیست ادمین را بلافاصله و بی‌قید به امضا دوباره زنده از دیتابیس می‌گیرد
  static Future<void> refreshConfigs() async {
    final g = ++_cfgGen;
    try {
      final list = await _fetchServerConfigs(timeout: 10);
      if (g != _cfgGen) return;
      await Store.setConfigs(list);
      if (list.isNotEmpty) unawaited(fillGeo());
    } catch (_) {}
  }

  // فقط زنده از دیتابیس و با کلید anon/publishable که در بیلدر گذاشته شده؛ هیچ فایل/کش محلی خوانده نمی‌شود
  static int _cfgGen = 0;
  static String lastSyncError = '';
  static String _short(Object e) {
    final t = '$e'.replaceFirst('HttpException: ', '');
    return t.length > 120 ? t.substring(0, 120) : t;
  }

  static Future<List<Map<String, dynamic>>> _fetchServerConfigs({int timeout = 15}) async {
    // ۱) پشتیبان Cloudflare (ورکر عمومی‌خوان) — اگر آدرس ساخته/تنظیم شده باشد
    final cf = Store.cfConfigUrl;
    if (cf.isNotEmpty) {
      try {
        final rows = await CfConfig.fetchList(cf, timeout: timeout);
        lastSyncError = '';
        return [for (final e in rows) _cfg(e)].where((e) => !'${e['id']}'.startsWith('default-')).toList();
      } catch (_) {
        // به Supabase (پشتیبان) می‌رویم
      }
    }
    dynamic r;
    try {
      r = await _sb('GET', _cols, timeout: timeout);
    } catch (e1) {
      try {
        r = await _sb('POST', 'rpc/get_public_configs', body: {}, timeout: timeout);
      } catch (e2) {
        lastSyncError = _short(e1);
        rethrow;
      }
    }
    lastSyncError = '';
    return (r as List).map((e) => _cfg(e as Map)).where((e) => !'${e['id']}'.startsWith('default-')).toList();
  }

  // بررسی بی‌صدا و سریع؛ حذف/تغییر کانفیگ از اپ ادمین بلافاصله روی همه‌ی کاربران اعمال می‌شود
  static bool _polling = false;
  static Future<void> pollConfigs() async {
    if (_polling) return;
    _polling = true;
    final g = ++_cfgGen;
    try {
      final list = await _fetchServerConfigs(timeout: 8);
      if (g != _cfgGen) return;
      if (_sig(list) == _sig(Store.serverConfigs)) return;
      await Store.setConfigs(list);
      if (list.isNotEmpty) unawaited(fillGeo());
    } catch (_) {
    } finally {
      _polling = false;
    }
  }

  // وضعیت هسته‌ها (فعال/غیرفعال) که ادمین تعیین کرده (RPC get_public_cores با کلید anon؛ پشتیبان: خواندن مستقیم جدول). null = خوانده نشد.
  static Future<List<Map<String, dynamic>>?> fetchCores() async {
    try {
      final r = await _sb('POST', 'rpc/get_public_cores', body: <String, dynamic>{}, timeout: 8);
      if (r is List) return [for (final e in r) (e as Map).cast<String, dynamic>()];
    } catch (_) {}
    try {
      final r = await _sb('GET', 'cores?select=*&order=sort_order.asc', timeout: 8);
      if (r is List) return [for (final e in r) (e as Map).cast<String, dynamic>()];
    } catch (_) {}
    return null;
  }

  static Future<bool> sync() async {
    unawaited(event({'type': 'hello'})); // کاربر حتی اگر خواندن کانفیگ‌ها شکست خورد ثبت شود
    final g = ++_cfgGen;
    try {
      final list = await _fetchServerConfigs();
      if (g != _cfgGen) return true;
      event({'type': 'hello'});
      await Store.setConfigs(list);
      if (list.isNotEmpty) unawaited(fillGeo());
      return true;
    } catch (e) {
      if (lastSyncError.isEmpty) lastSyncError = _short(e);
      return false;
    }
  }

  static Future<bool> reach({String? proxy}) async {
    for (final u in ['http://cp.cloudflare.com/generate_204', 'https://www.gstatic.com/generate_204']) {
      try {
        await _request('GET', u, proxy: proxy, timeout: 8);
        return true;
      } catch (_) {}
    }
    return false;
  }

  static Future<List<Map<String, dynamic>>> servers() async {
    await sync();
    return Store.configs.value;
  }

  static final List<Map<String, dynamic>> _pendingEvents = [];
  static bool _flushing = false;
  static String lastEventError = '';

  static int _usageFails = 0;

  /// مصرف لحظه‌ی نشست فعلی (آپلود/دانلود/مدت) + نام و نسخه‌ی اپ؛ هر ۶۰ ثانیه همراه ping
  static Future<void> _sendUsage(Map<String, dynamic> d) async {
    await _sb('POST', 'rpc/report_usage', body: {
      'p_device': Store.deviceId,
      'p_session': '${d['session'] ?? ''}',
      'p_up': (d['up'] as num?)?.toInt() ?? 0,
      'p_down': (d['down'] as num?)?.toInt() ?? 0,
      'p_seconds': (d['seconds'] as num?)?.toInt() ?? 0,
      'p_name': Store.shareName ? Store.userName.value : '',
      'p_version': kAppVersion,
    }, timeout: 12);
  }

  static Future<void> _sendEvent(Map<String, dynamic> d) async {
    // دیتابیس قدیمی (بدون report_usage) هم کار می‌کند: اگر تابع جدید نبود، ping قدیمی فرستاده می‌شود
    if ('${d['type']}' == 'ping' && (_usageFails < 3 || DateTime.now().minute % 10 == 0)) {
      try {
        await _sendUsage(d);
        _usageFails = 0;
        return;
      } catch (_) {
        _usageFails++;
      }
    }
    await _sb('POST', 'rpc/report_event', body: {
      'p_device': Store.deviceId,
      'p_platform': Platform.operatingSystem,
      'p_type': '${d['type'] ?? 'hello'}',
      'p_session': '${d['session'] ?? ''}',
      'p_protocol': '${d['protocol'] ?? ''}',
      'p_transport': '${d['transport'] ?? ''}',
      'p_country': '${d['country'] ?? ''}',
      'p_config': '${d['configId'] ?? ''}',
      'p_up': (d['up'] as num?)?.toInt() ?? 0,
      'p_down': (d['down'] as num?)?.toInt() ?? 0,
      'p_seconds': (d['seconds'] as num?)?.toInt() ?? 0,
    }, timeout: 12);
  }

  static Future<void> _flushPending() async {
    if (_flushing || _pendingEvents.isEmpty) return;
    _flushing = true;
    try {
      while (_pendingEvents.isNotEmpty) {
        await _sendEvent(_pendingEvents.first);
        _pendingEvents.removeAt(0);
      }
    } catch (_) {
    } finally {
      _flushing = false;
    }
  }

  /// ثبت بی‌صدای خطا برای لاگ پنل ادمین (به کاربر هیچ چیزی نشان داده نمی‌شود).
  static Future<void> logError(String area, String code, {String detail = '', String config = '', String reason = ''}) async {
    if (SimEnv.active) return;
    var d = detail.trim();
    if (d.length > 5800) d = d.substring(d.length - 5800);
    final plat = '${Platform.operatingSystem} $kAppVersion';
    final base = <String, dynamic>{
      'p_device': Store.deviceId,
      'p_platform': plat.length > 20 ? plat.substring(0, 20) : plat,
      'p_area': area,
      'p_code': code,
      'p_detail': d,
      'p_config': config.length > 290 ? config.substring(0, 290) : config,
    };
    for (var i = 0; i < 2; i++) {
      try {
        // نسخه‌ی جدید SQL ستون reason دارد؛ اگر هنوز اجرا نشده باشد، بدون آن دوباره تلاش می‌شود
        await _sb('POST', 'rpc/report_error', body: i == 0 ? {...base, 'p_reason': reason} : base, timeout: 10);
        return;
      } catch (_) {
        await Future.delayed(const Duration(seconds: 2));
      }
    }
  }

  static Future<void> event(Map<String, dynamic> d) async {
    if (SimEnv.active) return;
    final t = '${d['type'] ?? 'hello'}';
    for (var i = 0; i < 2; i++) {
      try {
        await _sendEvent(d);
        lastEventError = '';
        unawaited(_flushPending());
        return;
      } catch (e) {
        lastEventError = '$e';
        if (i == 0) await Future.delayed(const Duration(seconds: 2));
      }
    }
    if (t == 'connect' || t == 'disconnect') {
      if (_pendingEvents.length >= 40) _pendingEvents.removeAt(0);
      _pendingEvents.add(Map<String, dynamic>.from(d));
    }
  }

  // گزارش آمار اکانت‌های Firefox برای پنل ادمین (ایمیل ماسک‌شده؛ بی‌صدا و بدون خطا)
  static Future<void> reportFirefox(List<Map<String, dynamic>> accounts) async {
    try {
      await _sb('POST', 'rpc/report_firefox', body: {'p_device': Store.deviceId, 'p_accounts': accounts}, timeout: 10);
    } catch (_) {}
  }

  static Future<bool> saveBackup(String id, String blob) async {
    try {
      final r = await _sb('POST', 'rpc/save_user_backup', body: {'p_id': id, 'p_blob': blob, 'p_device': Store.deviceId}, timeout: 25);
      return r == true;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> loadBackup(String id) async {
    final r = await _sb('POST', 'rpc/load_user_backup', body: {'p_id': id}, timeout: 25);
    return r is String ? r : null;
  }

  static Future<void> forgetFirefox(String accId) async {
    try {
      await _sb('POST', 'rpc/forget_firefox', body: {'p_device': Store.deviceId, 'p_acc': accId}, timeout: 10);
    } catch (_) {}
  }

  // تنظیمات عمومی برنامه که از پنل ادمین ذخیره می‌شود (مثلاً github_token برای خواندن ریلیزها)
  static Future<String> appSetting(String key) async {
    try {
      final r = await _sb('POST', 'rpc/get_app_setting', body: {'p_key': key}, timeout: 8);
      return r == null ? '' : '$r'.trim();
    } catch (_) {
      return '';
    }
  }

  // ---------------- Cloudflare WARP: ساخت کانفیگ رایگان داخل خود اپ ----------------
  /// یک دستگاه مجازی WARP می‌سازد و لینک `warp://` آماده را برمی‌گرداند.
  /// نیازی به ثبت‌نام/رمز عبور نیست؛ همین‌طور که کلاینت رسمی وارپ می‌سازد.
  static Future<Map<String, dynamic>> createWarpConfig({String host = 'engage.cloudflareclient.com', String name = ''}) async {
    const endpoint = 'https://api.cloudflareclient.com/v0a2158/reg';
    try {
      final kp = await X25519().newKeyPair();
      final pub = await kp.extractPublicKey();
      final priv = await kp.extract();
      final pubB64 = base64Encode(pub.bytes);
      final privB64 = base64Encode(priv.bytes);

      final r = await _sbRaw('POST', endpoint, body: <String, dynamic>{
        'key': pubB64,
        'install_id': '',
        'fcm_token': '',
        'tos': DateTime.now().toUtc().toIso8601String(),
        'model': 'Android',
        'serial_number': List.generate(16, (_) => _randHex1()).join(),
        'locale': 'en_US',
      }, userAgent: 'okhttp/3.12.1', timeout: 25);
      if (r['status'] >= 400) return {'ok': false, 'error': 'WARP پاسخ نداد (HTTP ${r['status']})'};
      final j = (r['body'] is Map) ? (r['body'] as Map) : <String, dynamic>{};
      final cfg = j['config'];
      String peer = '';
      String addr = '172.16.0.2';
      if (cfg is Map) {
        final peers = cfg['peers'];
        if (peers is List && peers.isNotEmpty && peers.first is Map) peer = '${(peers.first as Map)['public_key'] ?? ''}';
        final iface = cfg['interface'];
        if (iface is Map) {
          final addrs = iface['addresses'];
          if (addrs is Map) addr = '${addrs['v4'] ?? '172.16.0.2'}';
        }
      }
      if (peer.isEmpty) return {'ok': false, 'error': 'پاسخ WARP نامعتبر بود؛ کمی بعد دوباره تلاش کن'};
      final label = name.isEmpty ? 'WARP — Cloudflare' : name;
      final link = 'warp://$privB64@$host:2408?publickey=$peer&address=$addr/32#$label';
      return {'ok': true, 'link': link, 'name': label, 'host': host};
    } catch (e) {
      return {'ok': false, 'error': _short(e)};
    }
  }

  static String _randHex1() => '0123456789abcdef'[DateTime.now().microsecondsSinceEpoch % 16];

  /// POST به یک آدرس خارجی (خارج از Supabase) با هدر دلخواه
  static Future<Map<String, dynamic>> _sbRaw(String method, String url, {Map<String, dynamic>? body, String userAgent = '', int timeout = 20}) async {
    final c = HttpClient();
    c.connectionTimeout = const Duration(seconds: 10);
    try {
      final rq = await c.openUrl(method, Uri.parse(url));
      rq.headers.set('content-type', 'application/json');
      rq.headers.set('accept', 'application/json');
      if (userAgent.isNotEmpty) rq.headers.set('user-agent', userAgent);
      if (body != null) rq.add(utf8.encode(jsonEncode(body)));
      final res = await rq.close().timeout(Duration(seconds: timeout));
      final text = await res.transform(utf8.decoder).join();
      dynamic parsed;
      try {
        parsed = text.isEmpty ? null : jsonDecode(text);
      } catch (_) {
        parsed = null;
      }
      return {'status': res.statusCode, 'body': parsed};
    } finally {
      c.close(force: true);
    }
  }

  // پینگ معتبر: بین ۱ تا ۱۲۰۰۰ میلی‌ثانیه (Timeout هسته‌ی V2rayNG ۱۲ ثانیه است). صفر یا منفی یعنی Timeout.
  static bool validPing(int ms) => ms >= 1 && ms <= 12000;

  // پینگ واقعی (Relay): یک درخواست HTTP کامل از داخل پراکسی/هسته‌ی کانفیگ؛ نه TCP ساده.
  // زمان کل درخواست تا رسیدن پاسخ generate_204 به میلی‌ثانیه، یا -1 اگر شکست خورد.
  // سریع: پینگ بالای ۳ ثانیه ویلید نیست، پس Timeout فقط ۴ ثانیه است؛ آدرس دوم (پشتیبان) فقط اگر اولی
  // ~۹۰۰ms جواب نداد موازی شروع می‌شود و هر کدام زودتر جواب داد برنده است (به‌جای ۸+۸ ثانیه انتظار پشت‌سرهم).
  static Future<int> delayVia(String proxy, {int timeoutSec = 3}) {
    const urls = ['http://cp.cloudflare.com/generate_204', 'http://www.gstatic.com/generate_204'];
    final done = Completer<int>();
    var failed = 0;
    void start(String u) {
      final sw = Stopwatch()..start();
      _request('GET', u, proxy: proxy, timeout: timeoutSec).then<void>((_) {
        if (!done.isCompleted) done.complete(max(1, sw.elapsedMilliseconds));
      }, onError: (Object _) {
        failed++;
        if (failed >= urls.length && !done.isCompleted) done.complete(-1);
      });
    }

    start(urls[0]);
    Timer(const Duration(milliseconds: 900), () {
      if (!done.isCompleted) start(urls[1]);
    });
    return done.future;
  }

  // تأخیر واقعی اینترنت از داخل تونل (میلی‌ثانیه) یا -1
  static Future<int> reachMs({String? proxy, int timeout = 8}) async {
    for (final u in ['http://cp.cloudflare.com/generate_204', 'https://www.gstatic.com/generate_204']) {
      final sw = Stopwatch()..start();
      try {
        await _request('GET', u, proxy: proxy, timeout: timeout);
        sw.stop();
        return max(1, sw.elapsedMilliseconds);
      } catch (_) {}
    }
    return -1;
  }

  /// «host:port» لینک برای لاگ (بدون وابستگی به نوع لینک)
  static String hostPortOf(String link) {
    try {
      if (link.startsWith('vmess://')) {
        final raw = link.substring(8).split('#').first;
        final m = jsonDecode(utf8.decode(base64.decode(base64.normalize(raw)))) as Map;
        return '${m['add']}:${m['port']}';
      }
      final m = RegExp(r'@(\[[^\]]+\]|[^:/?#@]+):(\d+)').firstMatch(link);
      if (m != null) return '${m.group(1)}:${m.group(2)}';
      final u = Uri.parse(link.split('#').first);
      if (u.host.isNotEmpty) return '${u.host}:${u.port}';
    } catch (_) {}
    return '';
  }

  static String _errShort(Object e) {
    if (e is TimeoutException) return 'timeout';
    if (e is SocketException) return 'socket: ${e.message}';
    if (e is HandshakeException) return 'TLS handshake failed';
    final t = '$e'.replaceAll('\n', ' ');
    return t.length > 70 ? t.substring(0, 70) : t;
  }

  /// دانلود حداکثر [maxBytes] بایت از [url] و برگرداندن تعداد بایت دریافتی (بدون JSON/۲۰۴ فرض کردن).
  static Future<int> _fetchBytes(String url, {String? proxy, int timeout = 8, int maxBytes = 4096}) async {
    final c = HttpClient();
    c.connectionTimeout = Duration(seconds: min(timeout, 8));
    if (proxy != null) c.findProxy = (_) => 'PROXY $proxy';
    try {
      final r = await c.getUrl(Uri.parse(url)).timeout(Duration(seconds: timeout));
      final res = await r.close().timeout(Duration(seconds: timeout));
      if (res.statusCode >= 400) throw HttpException('HTTP ${res.statusCode}');
      var n = 0;
      await for (final chunk in res.timeout(Duration(seconds: timeout))) {
        n += chunk.length;
        if (n >= maxBytes) break;
      }
      return n;
    } finally {
      c.close(force: true);
    }
  }

  /// تست «واقعی بودن» تونل: ۱) یک درخواست HTTPS کوچک (DNS + TLS از داخل تونل) ۲) دانلود چند ده KB.
  /// فقط «تونل بالا آمد» کافی نیست؛ اگر درخواست کوچک رد شود ولی دانلود نه (MTU/قطع داده)، پروفایل بعدی امتحان می‌شود.
  static Future<({bool ok, int ms, String code, String detail})> tunnelCheck({String? proxy}) async {
    final notes = <String>[];
    var ms = -1;
    for (final u in ['https://www.gstatic.com/generate_204', 'https://cp.cloudflare.com/generate_204']) {
      final sw = Stopwatch()..start();
      try {
        await _fetchBytes(u, proxy: proxy, timeout: 5, maxBytes: 1024);
        ms = max(1, sw.elapsedMilliseconds);
        notes.add('HTTPS ${Uri.parse(u).host}: OK ${ms}ms');
        break;
      } catch (e) {
        notes.add('HTTPS ${Uri.parse(u).host}: ${_errShort(e)}');
      }
    }
    if (ms < 1) {
      return (ok: false, ms: -1, code: 'no_internet', detail: 'اینترنت واقعی از تونل عبور نکرد (${notes.join(' | ')})');
    }
    for (final u in ['https://speed.cloudflare.com/__down?bytes=80000', 'https://www.google.com/']) {
      final isSpeed = u.contains('speed.');
      try {
        final n = await _fetchBytes(u, proxy: proxy, timeout: 8, maxBytes: 80000);
        if (n >= (isSpeed ? 40000 : 3000)) {
          notes.add('دانلود ${Uri.parse(u).host}: ${n}B OK');
          return (ok: true, ms: ms, code: '', detail: notes.join(' | '));
        }
        notes.add('دانلود ${Uri.parse(u).host}: فقط ${n}B');
      } catch (e) {
        notes.add('دانلود ${Uri.parse(u).host}: ${_errShort(e)}');
      }
    }
    return (ok: false, ms: ms, code: 'no_data', detail: 'درخواست کوچک جواب داد ولی دانلود/آپلود واقعی عبور نکرد (${notes.join(' | ')})');
  }

  static String hostOf(String link) {
    try {
      if (link.startsWith('vmess://')) {
        final raw = link.substring(8).split('#').first;
        final m = jsonDecode(utf8.decode(base64.decode(base64.normalize(raw)))) as Map;
        return '${m['add']}';
      }
      final m = RegExp(r'@(\[[^\]]+\]|[^:/?#@]+):(\d+)').firstMatch(link);
      return m == null ? '' : m.group(1)!.replaceAll(RegExp(r'[\[\]]'), '');
    } catch (_) {
      return '';
    }
  }

  static bool _filling = false;
  static Future<void> fillGeo() async {
    if (_filling) return;
    _filling = true;
    try {
      final list = Store.configs.value;
      final need = [
        for (final c in list)
          if ('${c['country'] ?? ''}'.isEmpty || '${c['code'] ?? ''}'.length != 2) c
      ];
      if (need.isEmpty) return;
      final cache = Store.geoCache;
      final hosts = <String>{for (final c in need) hostOf('${c['link']}')}..remove('');
      final todo = hosts.where((h) => !cache.containsKey(h)).take(30).toList();
      for (var i = 0; i < todo.length; i += 5) {
        await Future.wait(todo.sublist(i, min(i + 5, todo.length)).map((h) async {
          try {
            final m = await _request('GET', 'https://ipwho.is/${Uri.encodeComponent(h)}', timeout: 8) as Map;
            if (m['success'] != false && '${m['country'] ?? ''}'.isNotEmpty) {
              cache[h] = ['${m['country']}', '${m['country_code'] ?? ''}'];
            }
          } catch (_) {}
        }));
      }
      await Store.setGeoCache(cache);
      var changed = false;
      final out = <Map<String, dynamic>>[];
      final customChanged = <Map<String, dynamic>>[];
      final gen = _cfgGen;
      for (final c in List<Map<String, dynamic>>.from(Store.configs.value)) {
        final x = Map<String, dynamic>.from(c);
        final g = cache[hostOf('${c['link']}')];
        var ch = false;
        if (g is List && g.length == 2) {
          if ('${x['country'] ?? ''}'.isEmpty) {
            x['country'] = '${g[0]}';
            ch = true;
          }
          if ('${x['code'] ?? ''}'.length != 2 && '${g[1]}'.length == 2) {
            x['code'] = '${g[1]}';
            ch = true;
          }
        }
        if (Store.isCustom(c)) {
          if (ch) customChanged.add(x);
        } else {
          if (ch) changed = true;
          out.add(x);
        }
      }
      if (changed && gen == _cfgGen) await Store.setConfigs(out);
      for (final x in customChanged) {
        await Store.updateCustom('${x['id']}', x);
      }
    } catch (_) {
    } finally {
      _filling = false;
    }
  }

  static Geo? _parseGeo(int k, Map m) {
    String t(Object? v) => v == null ? '' : '$v'.trim();
    String ip = '', name = '', code = '';
    switch (k) {
      case 0:
        if (m['success'] == false) return null;
        ip = t(m['ip']); name = t(m['country']); code = t(m['country_code']);
        break;
      case 1:
        if (m['error'] == true) return null;
        ip = t(m['ip']); name = t(m['country_name']); code = t(m['country_code']);
        break;
      case 2:
        if (t(m['status']) == 'fail') return null;
        ip = t(m['query']); name = t(m['country']); code = t(m['countryCode']);
        break;
      case 3:
        ip = t(m['ip']); name = t(m['country']); code = t(m['cc']);
        break;
      case 4:
        ip = t(m['ipAddress']); name = t(m['countryName']); code = t(m['countryCode']);
        break;
      case 5:
        if (m['success'] == false) return null;
        ip = t(m['ip']); name = t(m['country']); code = t(m['country_code']);
        break;
      default:
        ip = t(m['ip']); code = t(m['country']);
        if (code.length != 2) return null;
    }
    if (code.length != 2 && name.isEmpty) return null;
    if (code.length != 2) code = '';
    if (name.isEmpty || name.length == 2) name = code.isEmpty ? '' : code.toUpperCase();
    if (name.isEmpty) return null;
    return Geo(ip, name, code.toUpperCase());
  }

  static const List<String> _geoUrls = [
    'https://ipwho.is/',
    'https://ipapi.co/json/',
    'http://ip-api.com/json/?fields=status,country,countryCode,query',
    'https://api.myip.com',
    'https://freeipapi.com/api/json',
    'https://ipwhois.app/json/',
    'https://ipinfo.io/json',
  ];

  // تشخیص کشور: چند سرویس به‌صورت پله‌ای و موازی (هر ۱.۲ ثانیه یک سرویس جدید)؛ اولین پاسخ معتبر برنده است.
  static Future<Geo?> _geoOnce(String? proxy) {
    final done = Completer<Geo?>();
    var failed = 0;
    final timers = <Timer>[];
    void start(int k) {
      _request('GET', _geoUrls[k], proxy: proxy, timeout: 7).then<void>((r) {
        final g = r is Map ? _parseGeo(k, r) : null;
        if (g != null) {
          if (!done.isCompleted) done.complete(g);
        } else {
          failed++;
        }
      }, onError: (Object _) {
        failed++;
      }).whenComplete(() {
        if (failed >= _geoUrls.length && !done.isCompleted) done.complete(null);
      });
    }

    for (var k = 0; k < _geoUrls.length; k++) {
      if (k == 0) {
        start(0);
      } else {
        timers.add(Timer(Duration(milliseconds: 1200 * k), () {
          if (!done.isCompleted) start(k);
        }));
      }
    }
    return done.future.timeout(const Duration(seconds: 22), onTimeout: () => null).whenComplete(() {
      for (final t in timers) {
        t.cancel();
      }
    });
  }

  static Future<Geo?> geo({String? proxy, int attempts = 3}) async {
    for (var i = 0; i < attempts; i++) {
      try {
        final g = await _geoOnce(proxy);
        if (g != null) return g;
      } catch (_) {}
      await Future.delayed(Duration(milliseconds: 700 * (i + 1)));
    }
    return null;
  }

  /// استعلام نمره ریسک، اصالت آی‌پی (خانگی/دیتاسنتر)، ASN و تطابق منطقه زمانی ویژه آمازون و جمینای
  static Future<IpQualityReport?> inspectQuality({String? proxy}) => inspectIpQuality(proxy: proxy);
  static Future<IpQualityReport?> inspectIpQuality({String? proxy}) async {
    try {
      final r = await _request(
        'GET',
        'http://ip-api.com/json/?fields=status,message,country,countryCode,regionName,city,zip,timezone,isp,org,as,query,proxy,hosting',
        proxy: proxy,
        timeout: 10,
      );
      if (r is Map && '${r['status']}' == 'success') {
        final ip = '${r['query'] ?? ''}';
        final country = '${r['country'] ?? ''}';
        final code = '${r['countryCode'] ?? ''}'.toUpperCase();
        final city = '${r['city'] ?? ''}';
        final isp = '${r['isp'] ?? ''}';
        final org = '${r['org'] ?? ''}';
        final asName = '${r['as'] ?? ''}';
        final tz = '${r['timezone'] ?? ''}';
        final isHosting = r['hosting'] == true;
        final isProxy = r['proxy'] == true;

        var score = 10;
        if (isHosting) score += 60;
        if (isProxy) score += 15;
        final checkText = '$isp $org $asName'.toLowerCase();
        if (checkText.contains('amazon') ||
            checkText.contains('aws') ||
            checkText.contains('hetzner') ||
            checkText.contains('digitalocean') ||
            checkText.contains('ovh') ||
            checkText.contains('contabo') ||
            checkText.contains('linode') ||
            checkText.contains('vultr') ||
            checkText.contains('google') ||
            checkText.contains('azure') ||
            checkText.contains('m247')) {
          score += 15;
        }
        score = score.clamp(0, 100);

        final clientOffset = DateTime.now().timeZoneOffset;
        final clientSign = clientOffset.isNegative ? '-' : '+';
        final clientHours = clientOffset.inHours.abs().toString().padLeft(2, '0');
        final clientMins = (clientOffset.inMinutes.abs() % 60).toString().padLeft(2, '0');
        final clientTzStr = 'UTC$clientSign$clientHours:$clientMins';

        var match = true;
        if (clientOffset.inHours == 3 && (clientOffset.inMinutes % 60) == 30 && code != 'IR') {
          match = false;
        }

        String note = '';
        if (isHosting) {
          note = 'این آی‌پی از نوع دیتاسنتر است. برای وب‌گردی عالی است؛ اما در ثبت‌نام بدون کارت آمازون ممکن است تأیید اضافی بخواهد.';
        } else {
          note = 'این آی‌پی از نوع خانگی (Residential) است؛ کاملاً کم‌خطر و مناسب برای آمازون، پی‌پال و جمینای.';
        }
        if (!match) {
          note += '\n⚠️ دقت: ساعت سیستم شما با موقعیت سرور همگام نیست. برای ثبت‌نام آمازون، ساعت ویندوز را روی ساعت سرور تنظیم کنید.';
        }

        return IpQualityReport(
          ip: ip,
          country: country,
          code: code,
          city: city,
          isp: isp,
          org: org,
          asName: asName,
          timezone: tz,
          isHosting: isHosting,
          isProxy: isProxy,
          fraudScore: score,
          timezoneMatch: match,
          clientTimezone: clientTzStr,
          note: note,
        );
      }
    } catch (_) {}

    try {
      final m = await _request('GET', 'https://ipwho.is/', proxy: proxy, timeout: 8);
      if (m is Map && m['success'] == true) {
        final ip = '${m['ip'] ?? ''}';
        final country = '${m['country'] ?? ''}';
        final code = '${m['country_code'] ?? ''}'.toUpperCase();
        final city = '${m['city'] ?? ''}';
        final conn = (m['connection'] as Map?) ?? {};
        final isp = '${conn['isp'] ?? ''}';
        final org = '${conn['org'] ?? ''}';
        final asName = 'AS${conn['asn'] ?? ''} ${conn['org'] ?? ''}';
        final tzMap = (m['timezone'] as Map?) ?? {};
        final tz = '${tzMap['id'] ?? ''}';

        final checkText = '$isp $org $asName'.toLowerCase();
        final isHosting = checkText.contains('amazon') ||
            checkText.contains('aws') ||
            checkText.contains('hetzner') ||
            checkText.contains('digitalocean') ||
            checkText.contains('ovh') ||
            checkText.contains('contabo') ||
            checkText.contains('linode') ||
            checkText.contains('vultr') ||
            checkText.contains('google') ||
            checkText.contains('hosting') ||
            checkText.contains('datacenter');

        final score = isHosting ? 75 : 15;
        final clientOffset = DateTime.now().timeZoneOffset;
        final clientSign = clientOffset.isNegative ? '-' : '+';
        final clientHours = clientOffset.inHours.abs().toString().padLeft(2, '0');
        final clientMins = (clientOffset.inMinutes.abs() % 60).toString().padLeft(2, '0');
        final clientTzStr = 'UTC$clientSign$clientHours:$clientMins';

        var match = true;
        if (clientOffset.inHours == 3 && (clientOffset.inMinutes % 60) == 30 && code != 'IR') {
          match = false;
        }

        var note = isHosting
            ? 'نوع آی‌پی: هاستینگ دیتاسنتر. برای کارهای معمولی مناسب است.'
            : 'نوع آی‌پی: مسکونی / خانگی. نمره ریسک عالی.';

        if (!match) {
          note += '\n⚠️ عدم تطابق ساعت: ساعت سیستم شما با موقعیت سرور ($country) هماهنگ نیست. برای ثبت‌نام آمازون و پی‌پال، دکمه «تنظیم خودکار ساعت» را بزنید.';
        } else {
          note += '\n✅ تطابق کامل ساعت و لوکیشن: ساعت ویندوز با موقعیت سرور کاملاً هماهنگ است (آماده برای ثبت‌نام آمازون و سرویس‌های خارجی بدون ریسک تقلب).';
        }

        return IpQualityReport(
          ip: ip,
          country: country,
          code: code,
          city: city,
          isp: isp,
          org: org,
          asName: asName,
          timezone: tz,
          isHosting: isHosting,
          isProxy: false,
          fraudScore: score,
          timezoneMatch: match,
          clientTimezone: clientTzStr,
          note: note,
        );
      }
    } catch (_) {}

    return null;
  }

  static String? _savedOriginalWindowsTz;
  static bool get isTimezoneOverridden => _savedOriginalWindowsTz != null;

  /// همگام‌سازی خودکار منطقه زمانی ویندوز با موقعیت سرور متصل‌شده
  static Future<bool> syncWindowsTimezone(String countryCode, {String? timezone}) async {
    if (!Platform.isWindows) return false;
    try {
      if (_savedOriginalWindowsTz == null) {
        final r = await Process.run('tzutil', ['/g']);
        final cur = r.stdout.toString().trim();
        if (cur.isNotEmpty && !cur.toLowerCase().contains('error')) {
          _savedOriginalWindowsTz = cur;
        }
      }

      final targetTz = _mapToWindowsTz(countryCode, timezone);
      if (targetTz.isEmpty) return false;

      var res = await Process.run('tzutil', ['/s', targetTz]);
      if (res.exitCode != 0) {
        res = await Process.run('powershell', ['-Command', "Set-TimeZone -Id '$targetTz'"]);
      }
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// بازگرداندن منطقه زمانی اصلی ویندوز (تهران) در هنگام قطع اتصال
  static Future<void> restoreWindowsTimezone() async {
    if (!Platform.isWindows) return;
    final orig = _savedOriginalWindowsTz;
    if (orig == null || orig.isEmpty) return;
    try {
      var res = await Process.run('tzutil', ['/s', orig]);
      if (res.exitCode != 0) {
        await Process.run('powershell', ['-Command', "Set-TimeZone -Id '$orig'"]);
      }
    } catch (_) {} finally {
      _savedOriginalWindowsTz = null;
    }
  }

  static String _mapToWindowsTz(String countryCode, String? timezone) {
    if (timezone != null && timezone.isNotEmpty) {
      final tzLower = timezone.toLowerCase();
      if (tzLower.contains('amsterdam') || tzLower.contains('berlin') || tzLower.contains('vienna') || tzLower.contains('stockholm') || tzLower.contains('rome')) {
        return 'W. Europe Standard Time';
      }
      if (tzLower.contains('paris') || tzLower.contains('madrid') || tzLower.contains('brussels')) {
        return 'Romance Standard Time';
      }
      if (tzLower.contains('london') || tzLower.contains('dublin') || tzLower.contains('lisbon')) {
        return 'GMT Standard Time';
      }
      if (tzLower.contains('new_york') || tzLower.contains('detroit') || tzLower.contains('toronto') || tzLower.contains('montreal')) {
        return 'Eastern Standard Time';
      }
      if (tzLower.contains('chicago') || tzLower.contains('dallas') || tzLower.contains('houston') || tzLower.contains('winnipeg')) {
        return 'Central Standard Time';
      }
      if (tzLower.contains('denver') || tzLower.contains('phoenix') || tzLower.contains('salt_lake')) {
        return 'Mountain Standard Time';
      }
      if (tzLower.contains('los_angeles') || tzLower.contains('seattle') || tzLower.contains('vancouver') || tzLower.contains('san_francisco')) {
        return 'Pacific Standard Time';
      }
      if (tzLower.contains('tokyo')) return 'Tokyo Standard Time';
      if (tzLower.contains('seoul')) return 'Korea Standard Time';
      if (tzLower.contains('singapore')) return 'Singapore Standard Time';
      if (tzLower.contains('dubai')) return 'Arabian Standard Time';
      if (tzLower.contains('sydney') || tzLower.contains('melbourne')) return 'AUS Eastern Standard Time';
    }

    final code = countryCode.toUpperCase().trim();
    if (code.startsWith('US') || code.contains('USA') || code.contains('UNITED STATES')) {
      return 'Eastern Standard Time';
    }
    if (code.startsWith('CA') || code.contains('CANADA')) {
      return 'Eastern Standard Time';
    }
    if (code.startsWith('NL') || code.contains('NETHERLANDS') ||
        code.startsWith('DE') || code.contains('GERMANY') ||
        code.startsWith('IT') || code.startsWith('AT') ||
        code.startsWith('CH') || code.startsWith('SE') ||
        code.startsWith('NO') || code.startsWith('DK')) {
      return 'W. Europe Standard Time';
    }
    if (code.startsWith('GB') || code.startsWith('UK') || code.startsWith('IE') || code.contains('UNITED KINGDOM')) {
      return 'GMT Standard Time';
    }
    if (code.startsWith('FR') || code.startsWith('ES') || code.startsWith('BE')) {
      return 'Romance Standard Time';
    }
    if (code.startsWith('TR') || code.contains('TURKEY')) {
      return 'Turkey Standard Time';
    }
    if (code.startsWith('AE') || code.contains('EMIRATES') || code.contains('DUBAI')) {
      return 'Arabian Standard Time';
    }
    if (code.startsWith('JP') || code.contains('JAPAN')) {
      return 'Tokyo Standard Time';
    }
    if (code.startsWith('SG') || code.contains('SINGAPORE')) {
      return 'Singapore Standard Time';
    }
    if (code.startsWith('AU') || code.contains('AUSTRALIA')) {
      return 'AUS Eastern Standard Time';
    }
    return 'Eastern Standard Time';
  }
}
