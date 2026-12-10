import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'firefox/cloudflare_relay.dart';

/// خطای Cloudflare با پیام فارسی (toString همان پیام است)
class CfError implements Exception {
  final String message;
  const CfError(this.message);
  @override
  String toString() => message;
}

/// پشتیبان کانفیگ‌های سرور روی Cloudflare:
/// یک فضای KV + یک ورکر عمومی‌خوان که لیست کانفیگ‌ها را بدون توکن برمی‌گرداند.
/// جایگزین Supabase (که به دلیل سقف مصرف مسدود شده) — توکن فقط برای
/// ساخت/انتشار لازم است؛ خواندن از همهٔ دستگاه‌ها با لینک عمومی انجام می‌شود.
class CfConfig {
  static const _nsTitle = 'privpn-configs';
  static const scriptName = 'privpn-configs';
  static const healthMarker = 'privpn-configs-ok';

  /// ورکر خواننده: مقدار 'list' را از KV برمی‌گرداند
  static const workerJs = '''
export default {
  async fetch(req, env) {
    const u = new URL(req.url);
    if (u.pathname === '/health') return new Response('$healthMarker');
    const v = await env.CONFIGS.get('list', 'json');
    return new Response(JSON.stringify(v || []), {
      headers: { 'content-type': 'application/json', 'access-control-allow-origin': '*' },
    });
  },
};
''';

  /// لینک ساخت توکن با دسترسی‌های لازم این قابلیت
  static String tokenPageUrl() {
    final perms = jsonEncode([
      {'key': 'workers_kv_storage', 'type': 'edit'},
      {'key': 'workers_scripts', 'type': 'edit'},
      {'key': 'account_settings', 'type': 'read'},
    ]);
    return 'https://dash.cloudflare.com/profile/api-tokens?permissionGroupKeys=${Uri.encodeQueryComponent(perms)}&name=PRIVPN-Configs&accountId=*&zoneId=all';
  }

  /// بررسی توکن + پیدا کردن شناسهٔ حساب
  static Future<String> accountId(String token) async {
    final t = token.trim();
    if (t.length < 20) throw const CfError('توکن API را کامل وارد کن.');
    final v = await CloudflareRelay.apiCall('GET', '/user/tokens/verify', t);
    if (v['success'] != true) {
      if (v['_status'] == 401 || v['_status'] == 403) {
        throw const CfError('توکن نامعتبر است. توکن را دوباره بساز و کامل کپی کن.');
      }
      throw CfError('بررسی توکن ناموفق: ${_err(v)}');
    }
    final st = '${(v['result'] as Map?)?['status'] ?? 'active'}';
    if (st != 'active') throw const CfError('این توکن فعال نیست.');
    final acc = await CloudflareRelay.apiCall('GET', '/accounts?per_page=20', t);
    if (acc['success'] != true) {
      throw CfError('خواندن حساب ناموفق: ${_err(acc)}. دسترسی «Account Settings: Read» را هم بده.');
    }
    final list = (acc['result'] as List?) ?? const [];
    if (list.isEmpty) {
      throw const CfError('حسابی برای این توکن پیدا نشد. هنگام ساخت توکن، Account Resources را روی حساب خودت بگذار.');
    }
    return '${(list.first as Map)['id']}';
  }

  /// پیدا کردن (یا ساخت) فضای KV با عنوان مشخص
  static Future<String> ensureNamespace(String token, String accountId) async {
    final l = await CloudflareRelay.apiCall(
        'GET', '/accounts/$accountId/storage/kv/namespaces?per_page=100', token);
    if (l['success'] != true) throw CfError('خواندن فضاهای KV ناموفق: ${_err(l)}. دسترسی «Workers KV Storage: Edit» را بده.');
    for (final n in (l['result'] as List? ?? const [])) {
      if (n is Map && '${n['title']}' == _nsTitle) return '${n['id']}';
    }
    final c = await CloudflareRelay.apiCall(
        'POST', '/accounts/$accountId/storage/kv/namespaces', token,
        json: {'title': _nsTitle});
    if (c['success'] != true) throw CfError('ساخت فضای KV ناموفق: ${_err(c)}');
    return '${(c['result'] as Map?)?['id']}';
  }

  /// استقرار ورکر خواننده (به‌روزرسانی هم همین‌طور؛ نام ثابت است)
  static Future<String> deploy(String token, String accountId, String nsId,
      {void Function(String step)? onStep}) async {
    onStep?.call('آماده‌سازی آدرس workers.dev...');
    var sub = '';
    final s0 = await CloudflareRelay.apiCall(
        'GET', '/accounts/$accountId/workers/subdomain', token);
    if (s0['success'] == true) sub = '${(s0['result'] as Map?)?['subdomain'] ?? ''}';
    if (sub.isEmpty) {
      final name = 'privpn-${_rand(8)}';
      final s1 = await CloudflareRelay.apiCall(
          'PUT', '/accounts/$accountId/workers/subdomain', token,
          json: {'subdomain': name});
      if (s1['success'] != true) throw CfError('ساخت زیردامنه‌ی workers.dev ناموفق: ${_err(s1)}');
      sub = '${(s1['result'] as Map?)?['subdomain'] ?? name}';
    }

    onStep?.call('آپلود ورکر خواننده...');
    final meta = jsonEncode({
      'main_module': 'worker.js',
      'compatibility_date': '2025-01-01',
      'bindings': [
        {'type': 'kv_namespace', 'name': 'CONFIGS', 'namespace_id': nsId},
      ],
    });
    final boundary = '----privpn${_rand(24)}';
    final b = BytesBuilder();
    void part(String name, String? filename, String type, String data) {
      b.add(utf8.encode('--$boundary\r\nContent-Disposition: form-data; name="$name"${filename == null ? '' : '; filename="$filename"'}\r\nContent-Type: $type\r\n\r\n'));
      b.add(utf8.encode(data));
      b.add(utf8.encode('\r\n'));
    }

    part('metadata', null, 'application/json', meta);
    part('worker.js', 'worker.js', 'application/javascript+module', workerJs);
    b.add(utf8.encode('--$boundary--\r\n'));
    final up = await CloudflareRelay.apiCall(
        'PUT', '/accounts/$accountId/workers/scripts/$scriptName', token,
        body: b.toBytes(), contentType: 'multipart/form-data; boundary=$boundary');
    if (up['success'] != true) {
      if (up['_status'] == 403) {
        throw const CfError('دسترسی «Workers Scripts: Edit» در توکن فعال نیست.');
      }
      throw CfError('آپلود ورکر ناموفق: ${_err(up)}');
    }

    onStep?.call('فعال‌سازی آدرس...');
    final en = await CloudflareRelay.apiCall(
        'POST', '/accounts/$accountId/workers/scripts/$scriptName/subdomain', token,
        json: {'enabled': true, 'previews_enabled': false});
    if (en['success'] != true) throw CfError('فعال‌سازی آدرس ناموفق: ${_err(en)}');

    final base = 'https://$scriptName.$sub.workers.dev';
    onStep?.call('تست سلامت...');
    var healthy = false;
    for (var i = 0; i < 8 && !healthy; i++) {
      await Future<void>.delayed(Duration(seconds: i == 0 ? 3 : 4));
      healthy = await _health('$base/health');
    }
    if (!healthy) {
      throw CfError('ورکر ساخته شد ولی هنوز جواب نمی‌دهد ($base)؛ چند دقیقه بعد دوباره «ساخت/بروزرسانی» بزن.');
    }
    return base;
  }

  /// انتشار لیست کانفیگ‌ها در KV (شکل خام ردیف‌ها، همان Supabase)
  static Future<void> publish(String token, String accountId, String nsId,
      List<Map<String, dynamic>> rows) async {
    final r = await CloudflareRelay.apiCall(
        'PUT', '/accounts/$accountId/storage/kv/namespaces/$nsId/values/list', token,
        body: utf8.encode(jsonEncode(rows)), contentType: 'application/json');
    if (r['success'] != true) throw CfError('انتشار ناموفق: ${_err(r)}');
  }

  /// خواندن عمومی لیست (بدون توکن) از ورکر
  static Future<List<Map<String, dynamic>>> fetchList(String url,
      {int timeout = 12}) async {
    final u = url.trim();
    if (u.isEmpty) throw const CfError('آدرس پشتیبان خالی است.');
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await c.getUrl(Uri.parse(u));
      final res = await req.close().timeout(Duration(seconds: timeout));
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) throw CfError('پاسخ ${res.statusCode} از آدرس پشتیبان');
      final j = jsonDecode(text);
      if (j is! List) throw const CfError('پاسخ آدرس پشتیبان لیست نیست');
      return [for (final e in j) (e as Map).cast<String, dynamic>()];
    } on CfError {
      rethrow;
    } on TimeoutException {
      throw const CfError('آدرس پشتیبان جواب نداد (timeout)');
    } on SocketException {
      throw const CfError('اتصال به آدرس پشتیبان برقرار نشد');
    } catch (e) {
      throw CfError('پاسخ نامعتبر از آدرس پشتیبان: $e');
    } finally {
      c.close(force: true);
    }
  }

  static Future<bool> _health(String url) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await c.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 10));
      final text = await res.transform(utf8.decoder).join();
      return res.statusCode == 200 && text.contains(healthMarker);
    } catch (_) {
      return false;
    } finally {
      c.close(force: true);
    }
  }

  static String _err(Map<String, dynamic> m) {
    final e = m['errors'];
    if (e is List && e.isNotEmpty && e.first is Map) {
      final f = e.first as Map;
      return '${f['message'] ?? ''} (${f['code'] ?? m['_status']})';
    }
    return 'خطا ${m['_status']}';
  }

  static String _rand(int n) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = DateTime.now().microsecondsSinceEpoch;
    return List.generate(n, (i) => chars[(r >> (i * 5)) % chars.length]).join();
  }
}
