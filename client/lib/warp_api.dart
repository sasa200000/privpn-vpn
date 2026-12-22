import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

import 'store.dart';

/// WARP کلودفلر: ثبت‌نام خودکار و ساخت کانفیگ `warp://` بدون اکانت.
///
/// کلودفلر برای هر دستگاه یک اکانت WARP رایگان می‌سازد
/// (`POST /reg` روی api.cloudflareclient.com): کلیدهای X25519 و
/// اکانت برمی‌گرداند. کانفیگی که از آن می‌سازیم همان `warp://` است که
/// sing-box مستقیم اجرا می‌کند (endpoint WireGuard با پورت 2408).
class WarpApi {
  WarpApi._();

  static const _reg = 'https://api.cloudflareclient.com/v0i1909051800/reg';
  static const _kReg = 'warp_reg';
  static const _kCount = 'warp_count';
  static const _ua = 'okhttp/3.12.1';

  /// تعدادهای انتخابیِ کانفیگ WARP (مثل Proton/Windscribe).
  static const List<int> configCounts = [5, 8, 15, 20];

  /// تعداد انتخابی؛ پیش‌فرض ۵.
  static int get configCount {
    final n = Store.getInt(_kCount, configCounts.first);
    return configCounts.contains(n) ? n : configCounts.first;
  }

  static Future<void> setConfigCount(int n) => Store.setStr(_kCount, '$n');

  static Future<int> _nextKey() async {
    final n = Store.getInt(_kReg, 0) + 1;
    await Store.setStr(_kReg, '$n');
    return n;
  }

  /// یک اکانت WARP می‌سازد و لینک `warp://` را برمی‌گرداند؛ null یعنی نتوانست
  /// (شبکه بسته یا پاسخ نامعتبر).
  static Future<String?> register({String? name}) async {
    final kp = await X25519().newKeyPair();
    final priv = base64.encode(await kp.extractPrivateKeyBytes());
    final pub = base64.encode((await kp.extractPublicKey()).bytes);

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.postUrl(Uri.parse(_reg));
      req.headers.set('User-Agent', _ua);
      req.headers.set('Content-Type', 'application/json');
      req.headers.set('CF-Client-Version', 'a-6.11-2223');
      req.add(utf8.encode(jsonEncode(<String, dynamic>{
        'key': pub,
        'install_id': '',
        'fcm_token': '',
        'tos': DateTime.now().toUtc().toIso8601String(),
        'model': 'PC',
        'serial_number': '',
        'locale': 'en_US',
      })));
      final res = await req.close().timeout(const Duration(seconds: 20));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        return null;
      }
      final root = jsonDecode(body) as Map<String, dynamic>;
      // پاسخ API داخل `result` است (نه ریشه): {result: {config: {...}}}
      final j = (root['result'] as Map<String, dynamic>?) ?? root;
      final cfg = j['config'] as Map<String, dynamic>?;
      final peers = cfg?['peers'] as List?;
      final peer = peers?.isNotEmpty == true ? peers!.first as Map : null;
      final endpoint = peer?['endpoint'] as Map?;
      // endpoint.host در API جدید خودش «host:port» است و فیلد port جدا ندارد.
      final rawHost = '${endpoint?['host'] ?? 'engage.cloudflareclient.com'}';
      final host = rawHost.contains(':') ? rawHost.split(':').first : rawHost;
      final port = endpoint?['port'] ?? (rawHost.contains(':') ? int.tryParse(rawHost.split(':').last) ?? 2408 : 2408);
      final peerPub = '${peer?['public_key'] ?? ''}';
      final iface = cfg?['interface'] as Map?;
      final addrs = (iface?['addresses'] as Map?) ?? <String, dynamic>{};
      final v4 = '${addrs['v4'] ?? '172.16.0.2'}';
      final v6 = '${addrs['v6'] ?? ''}';
      if (peerPub.isEmpty) return null;
      final label = name ?? 'Cloudflare WARP';
      final link = 'warp://${Uri.encodeComponent(priv)}@$host:$port'
          '?publickey=${Uri.encodeQueryComponent(peerPub)}'
          '&address=${Uri.encodeQueryComponent(v4.contains('/') ? v4 : '$v4/32')}'
          '${v6.isEmpty ? '' : '&address6=${Uri.encodeQueryComponent(v6)}'}'
          '#${Uri.encodeComponent(label)}';
      return link;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// یک یا چند کانفیگ WARP به `count` عدد می‌سازد و به لیست شخصی اضافه می‌کند.
  /// تعداد اضافه‌شده را برمی‌گرداند (۰ = شبکه بسته بود).
  static Future<int> addConfigs(int count) async {
    var added = 0;
    for (var i = 0; i < count; i++) {
      final n = await _nextKey();
      final link = await register(name: 'WARP ${i + 1}');
      if (link == null) break;
      final info = link.split('#').first;
      await Store.addCustom(<String, dynamic>{
        'id': 'custom-warp-$n',
        'name': 'Cloudflare WARP ${i + 1}',
        'quotaGb': 0,
        'expires': '',
        'link': link,
        'protocol': 'warp',
        'transport': 'udp',
        'country': 'Cloudflare',
        'code': '',
      });
      added++;
      // چند ثبت‌نام پشت‌سرهم؛ کمی فاصله تا سرور محدودیت نزند.
      if (i + 1 < count) await Future<void>.delayed(const Duration(seconds: 2));
    }
    return added;
  }
}
