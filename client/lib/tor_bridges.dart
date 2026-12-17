import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart' show rootBundle;

import 'store.dart';

/// لیست پل‌های WebTunnelِ Tor.
///
/// برخلاف کانفیگ‌های معمولی، پل‌های Tor را می‌شود بدون نصب نسخه‌ی جدید به‌روز کرد:
/// موقع باز شدن اپ (و با دکمه‌ی «تازه کردن پل‌ها») از دو فایل عمومیِ
/// OnionHop-Bridges-Collector خوانده می‌شوند و در SharedPreferences کش می‌شوند.
/// اگر اینترنت به این فایل‌ها نرسد، فایل داخلی `assets/tor/bridges-webtunnel.txt`
/// استفاده می‌شود — پس اتصال هرگز وابسته به سرور ما نیست.
class TorBridges {
  static const _cacheKey = 'tor_bridges_cache';
  static const _timeKey = 'tor_bridges_at';
  static const _maxAge = Duration(hours: 12);
  static const _limit = 400;

  static const List<String> sources = [
    'https://raw.githubusercontent.com/center2055/OnionHop-Bridges-Collector/main/bridge/webtunnel_tested.txt',
    'https://raw.githubusercontent.com/center2055/OnionHop-Bridges-Collector/main/bridge/webtunnel.txt',
  ];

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

  /// خواندن لیست (از کش تازه یا از منبع). `force=true` یعنی دوباره از منبع بگیر.
  static Future<List<String>> load({bool force = false}) async {
    if (_loaded && !force && _pool.isNotEmpty)
      return List<String>.unmodifiable(_pool);

    final cached = _cached();
    final at = int.tryParse(Store.getStr(_timeKey)) ?? 0;
    final fresh =
        DateTime.now().millisecondsSinceEpoch - at < _maxAge.inMilliseconds;
    if (!force && cached.isNotEmpty && fresh) {
      _pool
        ..clear()
        ..addAll(cached);
      _loaded = true;
      lastCount = _pool.length;
      return List<String>.unmodifiable(_pool);
    }

    final all = <String>[...cached];
    final seen = <String>{for (final l in all) _keyOf(l)};
    for (final url in sources) {
      try {
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 8);
        try {
          final req = await client.getUrl(Uri.parse(url));
          req.headers.set('User-Agent', 'PrivpnVPN-Updater');
          final res = await req.close().timeout(const Duration(seconds: 12));
          final body = await res
              .transform(utf8.decoder)
              .join()
              .timeout(const Duration(seconds: 12));
          if (res.statusCode == 200) {
            for (final l in _parse(body)) {
              if (seen.add(_keyOf(l))) all.add(l);
            }
          }
        } finally {
          client.close(force: true);
        }
      } catch (_) {
        // منبع در دسترس نیست؛ پل‌های کش‌شده یا داخلی کافی است.
      }
      if (all.length >= _limit) break;
    }

    if (all.isEmpty) {
      try {
        final txt = await rootBundle.loadString(
          'assets/tor/bridges-webtunnel.txt',
        );
        all.addAll(_parse(txt));
      } catch (_) {}
    }

    if (all.isNotEmpty) {
      try {
        await Store.setStr(_cacheKey, all.take(_limit).join('\n'));
        await Store.setStr(
          _timeKey,
          '${DateTime.now().millisecondsSinceEpoch}',
        );
      } catch (_) {}
    }

    _pool
      ..clear()
      ..addAll(all.take(_limit));
    _loaded = true;
    lastCount = _pool.length;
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
}
