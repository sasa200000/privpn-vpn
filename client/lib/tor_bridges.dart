import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart' show rootBundle;

import 'store.dart';

/// یک گروه کانفیگ Tor (کلید گروه + نام نمایشی)
class TorGroup {
  const TorGroup(this.key, this.name);
  final String key, name;
}

/// لیست پل‌های WebTunnelِ Tor.
///
/// برخلاف کانفیگ‌های معمولی، پل‌های Tor را می‌شود بدون نصب نسخه‌ی جدید به‌روز کرد:
/// موقع باز شدن اپ (و با دکمه‌ی «تازه کردن پل‌ها») از چند فایل عمومیِ
/// OnionHop-Bridges-Collector خوانده می‌شود و در SharedPreferences کش می‌شود.
/// اول `cdn.jsdelivr.net` (آینهٔ GitHub که روی شبکه‌های فیلترشده معمولاً باز است)
/// خوانده می‌شود، بعد `gcore.jsdelivr.net` و در نهایت خودِ raw.githubusercontent.
/// اگر هیچ‌کدام در دسترس نباشد، کش (تازه یا کهنه) و در نهایت فایل داخلی
/// `assets/tor/bridges-webtunnel.txt` استفاده می‌شود — پس اتصال هرگز وابسته به سرور ما نیست.
class TorBridges {
  static const _cacheKey = 'tor_bridges_cache';
  static const _timeKey = 'tor_bridges_at';
  static const _maxAge = Duration(hours: 12);
  static const _limit = 400;

  /// با رسیدن به این تعداد پلِ تازه از شبکه، بقیهٔ منابع خوانده نمی‌شوند
  /// (تا اگر آینهٔ اول جواب داد، وقتِ منابع بعدی تلف نشود).
  static const _enoughFresh = 150;

  static const List<String> sources = [
    // آینهٔ jsDelivr از GitHub — معمولاً روی شبکهٔ فیلترشده در دسترس است
    'https://cdn.jsdelivr.net/gh/center2055/OnionHop-Bridges-Collector@main/bridge/webtunnel_tested.txt',
    'https://cdn.jsdelivr.net/gh/center2055/OnionHop-Bridges-Collector@main/bridge/webtunnel.txt',
    'https://gcore.jsdelivr.net/gh/center2055/OnionHop-Bridges-Collector@main/bridge/webtunnel_tested.txt',
    'https://gcore.jsdelivr.net/gh/center2055/OnionHop-Bridges-Collector@main/bridge/webtunnel.txt',
    // خودِ GitHub (اگر در دسترس باشد)
    'https://raw.githubusercontent.com/center2055/OnionHop-Bridges-Collector/main/bridge/webtunnel_tested.txt',
    'https://raw.githubusercontent.com/center2055/OnionHop-Bridges-Collector/main/bridge/webtunnel.txt',
  ];

  /// گروه‌های کانفیگ Tor: هر کدام پل‌های جدا دارند و مسیر جداگانه‌ای می‌زنند.
  static const List<TorGroup> groups = [
    TorGroup('webtunnel1', 'Tor · WebTunnel 1'),
    TorGroup('webtunnel2', 'Tor · WebTunnel 2'),
    TorGroup('webtunnel3', 'Tor · WebTunnel 3'),
    TorGroup('webtunnel4', 'Tor · WebTunnel 4'),
    TorGroup('webtunnel5', 'Tor · WebTunnel 5'),
    TorGroup('webtunnel6', 'Tor · WebTunnel 6'),
    TorGroup('webtunnel7', 'Tor · WebTunnel 7'),
    TorGroup('webtunnel8', 'Tor · WebTunnel 8'),
    TorGroup('webtunnel9', 'Tor · WebTunnel 9'),
    TorGroup('webtunnel10', 'Tor · WebTunnel 10'),
    TorGroup('webtunnel11', 'Tor · WebTunnel 11'),
    TorGroup('webtunnel12', 'Tor · WebTunnel 12'),
    TorGroup('webtunnel13', 'Tor · WebTunnel 13'),
    TorGroup('webtunnel14', 'Tor · WebTunnel 14'),
    TorGroup('webtunnel15', 'Tor · WebTunnel 15'),
    TorGroup('webtunnel16', 'Tor · WebTunnel 16'),
    TorGroup('webtunnel17', 'Tor · WebTunnel 17'),
    TorGroup('webtunnel18', 'Tor · WebTunnel 18'),
    TorGroup('webtunnel19', 'Tor · WebTunnel 19'),
    TorGroup('webtunnel20', 'Tor · WebTunnel 20'),
  ];

  /// تعداد کانفیگ‌های Tor که باید ساخته شود (پیش‌فرض ۶).
  /// کلید جدید `torGroupCountN` عددی است؛ کلید قدیمی بولی فقط برای مهاجرت خوانده می‌شود.
  static int groupCount() {
    final n = Store.getInt('torGroupCountN', 0);
    if (n >= 1 && n <= groups.length) return n;
    return Store.getBool('torGroupCount', true) ? 6 : 1;
  }

  static Future<void> setGroupCount(int n) =>
      Store.setInt('torGroupCountN', n.clamp(1, groups.length));

  static final List<String> _pool = <String>[];
  static bool _loaded = false;
  static int lastCount = 0;

  static bool _valid(String l) =>
      l.startsWith('webtunnel ') && l.contains('url=https://');

  static String _keyOf(String l) {
    final m = RegExp(r'url=(\S+)').firstMatch(l);
    return m?.group(1) ?? l;
  }

  static String _hostOf(String l) {
    final m = RegExp(r'url=https://([^/]+)').firstMatch(l);
    return m?.group(1) ?? 'misc';
  }

  static List<String> _parse(String text) {
    final out = <String>[];
    final seen = <String>{};
    for (final raw in const LineSplitter().convert(text)) {
      final l = raw.trim();
      if (!_valid(l)) continue;
      if (seen.add(_keyOf(l))) out.add(l);
    }
    return out;
  }

  static List<String> _cached() {
    try {
      final raw = Store.getStr(_cacheKey);
      if (raw.isEmpty) return const <String>[];
      return _parse(raw).take(_limit).toList();
    } catch (_) {
      return const <String>[];
    }
  }

  static void _setPool(List<String> list) {
    _pool
      ..clear()
      ..addAll(list.take(_limit));
    _loaded = true;
    lastCount = _pool.length;
  }

  static Future<void> _saveCache(List<String> all) async {
    try {
      await Store.setStr(_cacheKey, all.take(_limit).join('\n'));
      await Store.setStr(_timeKey, '${DateTime.now().millisecondsSinceEpoch}');
    } catch (_) {}
  }

  /// خواندن از همهٔ منابع و ادغام با `base`. آرایهٔ دوم یعنی حداقل یک منبع
  /// واقعاً جواب داده (پس ارزش دارد کش را به‌روز کنیم).
  /// کل زمان خواندن حداکثر `deadline` است تا اولین اجرا (بدون کش) هم نتواند
  /// بودجهٔ پینگ Tor را ببلعد.
  static Future<(List<String>, bool)> _mergeFetch(List<String> base,
      {Duration deadline = const Duration(seconds: 12)}) async {
    final all = <String>[...base];
    final seen = <String>{for (final l in all) _keyOf(l)};
    var gained = 0;
    var ok = false;
    final sw = Stopwatch()..start();
    for (final url in sources) {
      if (sw.elapsed > deadline) break;
      try {
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 4);
        try {
          final req = await client.getUrl(Uri.parse(url));
          req.headers.set('User-Agent', 'PrivpnVPN-Updater');
          final res = await req.close().timeout(const Duration(seconds: 6));
          final body = await res
              .transform(utf8.decoder)
              .join()
              .timeout(const Duration(seconds: 6));
          if (res.statusCode == 200) {
            ok = true;
            final before = all.length;
            for (final l in _parse(body)) {
              if (seen.add(_keyOf(l))) all.add(l);
            }
            gained += all.length - before;
          }
        } finally {
          client.close(force: true);
        }
      } catch (_) {
        // منبع در دسترس نیست؛ منابع بعدی یا کش/فایل داخلی کافی است.
      }
      if (gained >= _enoughFresh) break;
    }
    return (all, ok);
  }

  /// خواندن لیست (از کش تازه یا از منبع). `force=true` یعنی دوباره از منبع بگیر.
  ///
  /// اگر کش کهنه باشد، همان لحظه برگردانده می‌شود و تازه‌سازی در پس‌زمینه می‌رود؛
  /// قبلاً همین تازه‌سازیِ کندِ شبکه (وقتی GitHub بسته بود) داخل بودجهٔ پینگ Tor
  /// می‌نشست و پینگ همیشه -1 می‌شد.
  static Future<List<String>> load({bool force = false}) async {
    if (_loaded && !force && _pool.isNotEmpty) {
      return List<String>.unmodifiable(_pool);
    }

    final cached = _cached();
    final at = int.tryParse(Store.getStr(_timeKey)) ?? 0;
    final fresh =
        DateTime.now().millisecondsSinceEpoch - at < _maxAge.inMilliseconds;

    if (!force && cached.isNotEmpty && fresh) {
      _setPool(cached);
      return List<String>.unmodifiable(_pool);
    }

    if (!force && cached.isNotEmpty) {
      // کش کهنه: همین الان برگردان؛ تازه‌سازی بدون مسدود کردن پینگ ادامه یابد.
      _setPool(cached);
      unawaited(() async {
        final (all, ok) = await _mergeFetch(cached);
        if (ok) {
          await _saveCache(all);
          _setPool(all);
        }
      }());
      return List<String>.unmodifiable(_pool);
    }

    // کش نداریم (یا تازه‌سازی اجباری): همین‌جا از شبکه بخوان.
    var (all, ok) = await _mergeFetch(cached);
    if (all.isEmpty) {
      try {
        final txt = await rootBundle.loadString(
          'assets/tor/bridges-webtunnel.txt',
        );
        all = _parse(txt);
      } catch (_) {}
    }
    if (all.isNotEmpty) await _saveCache(all);
    _setPool(all);
    return List<String>.unmodifiable(_pool);
  }

  /// هشت پلِ متفاوت برای هر گروه (تا کانفیگ‌های Tor واقعاً مسیرهای جدا بزنند).
  /// پل‌ها از میان دامنه‌های مختلف پخش می‌شوند تا خرابی یک دامنه کل گروه را نکُشد.
  static List<String> forGroup(String key, {int take = 8}) {
    final all = List<String>.from(_pool);
    if (all.isEmpty) return const <String>[];

    final byHost = <String, List<String>>{};
    for (final l in all) {
      byHost.putIfAbsent(_hostOf(l), () => <String>[]).add(l);
    }
    final hosts = byHost.keys.toList()..sort();
    final seed = key.hashCode.abs();
    final rnd = Random(seed);
    hosts.shuffle(rnd);

    final out = <String>[];
    for (var i = 0; i < hosts.length * 3 && out.length < take; i++) {
      final h = hosts[i % hosts.length];
      final list = byHost[h]!;
      final pick = list[(seed + i) % list.length];
      if (!out.contains(pick)) out.add(pick);
    }
    if (out.length < take) {
      all.shuffle(Random(seed + 7));
      for (final l in all) {
        if (out.length >= take) break;
        if (!out.contains(l)) out.add(l);
      }
    }
    return out.take(take).toList();
  }

  /// ساخت/هماهنگ‌سازی کانفیگ‌های Tor بعد از نصب یا تغییر تعداد.
  /// قبلاً فقط یک‌بار اجرا می‌شد (`tor_seeded`) و با تعداد ثبت‌شدهٔ همان
  /// لحظه؛ بنابراین عوض کردن ۶ ← ۲۰ هیچ کانفیگی نمی‌ساخت. حالا همیشه
  /// تا `groupCount()` کانفیگ می‌سازد و گروه‌های اضافی خودش را حذف می‌کند.
  /// کانفیگ تکیِ نسخه‌های قدیمی (`tor://webtunnel#...`) هم حذف می‌شود.
  static Future<void> ensureConfigs() async {
    try {
      // موتور Tor فقط روی اندروید وجود دارد (libtor.so)؛ دسکتاپ کانفیگ مرده نمی‌خواهد.
      if (!Platform.isAndroid) return;
      // کاربر همهٔ کانفیگ‌های Tor را حذف کرده و نمی‌خواهد خودسرانه برگردند؛
      // با دکمهٔ «افزودن کانفیگها» دوباره ساخته می‌شوند (tor_off پاک می‌شود).
      if (Store.getBool('tor_off', false)) return;
      final count = groupCount().clamp(1, groups.length);
      final want = <String>{
        for (final g in groups.take(count)) 'tor://${g.key}#${g.name}',
      };
      for (final c in List<Map<String, dynamic>>.from(Store.customConfigs)) {
        final id = '${c['id']}';
        final link = '${c['link']}';
        // تکیِ قدیمی یا گروهی که دیگر در تعداد انتخابی نیست
        if (link == 'tor://webtunnel#Tor + WebTunnel') {
          await Store.removeCustom(id);
        } else if (id.startsWith('custom-tor-') &&
            link.startsWith('tor://') &&
            !want.contains(link)) {
          await Store.removeCustom(id);
        }
      }
      for (final g in groups.take(count)) {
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
      }
      await Store.setBool('tor_seeded', true);
    } catch (_) {}
  }
}
