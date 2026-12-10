import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

class RelayDeployResult {
  final bool ok;
  final String message;
  final String host;
  final String secret;
  final String url;
  const RelayDeployResult(this.ok, this.message, {this.host = '', this.secret = '', this.url = ''});
}

class _CfError implements Exception {
  final String message;
  _CfError(this.message);
  @override
  String toString() => message;
}

class CloudflareRelay {
  static const String _api = 'https://api.cloudflare.com/client/v4';

  static String tokenPageUrl() {
    final perms = jsonEncode([
      {'key': 'workers_scripts', 'type': 'edit'},
      {'key': 'account_settings', 'type': 'read'},
    ]);
    return 'https://dash.cloudflare.com/profile/api-tokens?permissionGroupKeys=${Uri.encodeQueryComponent(perms)}&name=PRIVPN-Relay&accountId=*&zoneId=all';
  }

  static String _rand(int n, {bool lower = false}) {
    final chars = lower ? 'abcdefghijklmnopqrstuvwxyz' : 'abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = Random.secure();
    return List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
  }

  static Future<Map<String, dynamic>> _call(
    String method,
    String path,
    String token, {
    Object? json,
    List<int>? body,
    String? contentType,
  }) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await c.openUrl(method, Uri.parse('$_api$path'));
      req.headers.set('Authorization', 'Bearer $token');
      req.headers.set('Accept', 'application/json');
      List<int>? payload = body;
      var ct = contentType;
      if (json != null) {
        payload = utf8.encode(jsonEncode(json));
        ct = 'application/json';
      }
      if (ct != null) req.headers.set('Content-Type', ct);
      if (payload != null) {
        req.headers.set('Content-Length', '${payload.length}');
        req.add(payload);
      }
      final res = await req.close().timeout(const Duration(seconds: 40));
      final text = await res.transform(utf8.decoder).join();
      Map<String, dynamic> m;
      try {
        m = (jsonDecode(text) as Map).cast<String, dynamic>();
      } catch (_) {
        m = {'success': false, 'errors': []};
      }
      m['_status'] = res.statusCode;
      return m;
    } on SocketException {
      throw _CfError('اتصال به API کلادفلر برقرار نشد. اینترنت یا VPN را بررسی کن.');
    } on TimeoutException {
      throw _CfError('پاسخی از کلادفلر نیامد. دوباره تلاش کن.');
    } on HandshakeException {
      throw _CfError('اتصال امن به کلادفلر برقرار نشد.');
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

  static bool _ok(Map<String, dynamic> m) => m['success'] == true;

  /// دسترسی عمومی به API کلادفلر برای ماژول‌های دیگر (cf_config.dart)
  static Future<Map<String, dynamic>> apiCall(
    String method,
    String path,
    String token, {
    Object? json,
    List<int>? body,
    String? contentType,
  }) =>
      _call(method, path, token, json: json, body: body, contentType: contentType);

  static Future<RelayDeployResult> deploy({
    required String token,
    required String workerCode,
    required void Function(String step) onStep,
  }) async {
    final t = token.trim();
    if (t.length < 20) return const RelayDeployResult(false, 'توکن API را کامل وارد کن.');
    try {
      onStep('بررسی توکن...');
      final v = await _call('GET', '/user/tokens/verify', t);
      if (!_ok(v)) {
        if (v['_status'] == 401 || v['_status'] == 403) {
          return const RelayDeployResult(false, 'توکن نامعتبر است. توکن را دوباره بساز و کامل کپی کن.');
        }
        return RelayDeployResult(false, 'بررسی توکن ناموفق: ${_err(v)}');
      }
      final st = '${(v['result'] as Map?)?['status'] ?? 'active'}';
      if (st != 'active') return const RelayDeployResult(false, 'این توکن فعال نیست.');

      onStep('پیدا کردن حساب کلادفلر...');
      final acc = await _call('GET', '/accounts?per_page=20', t);
      if (!_ok(acc)) return RelayDeployResult(false, 'خواندن حساب ناموفق: ${_err(acc)}. دسترسی «Account Settings: Read» را هم بده.');
      final list = (acc['result'] as List?) ?? const [];
      if (list.isEmpty) return const RelayDeployResult(false, 'حسابی برای این توکن پیدا نشد. هنگام ساخت توکن، Account Resources را روی حساب خودت بگذار.');
      final accountId = '${(list.first as Map)['id']}';

      onStep('آماده‌سازی آدرس workers.dev...');
      var sub = '';
      final s0 = await _call('GET', '/accounts/$accountId/workers/subdomain', t);
      if (_ok(s0)) sub = '${(s0['result'] as Map?)?['subdomain'] ?? ''}';
      if (sub.isEmpty) {
        final name = 'privpn-${_rand(8, lower: true)}';
        final s1 = await _call('PUT', '/accounts/$accountId/workers/subdomain', t, json: {'subdomain': name});
        if (!_ok(s1)) return RelayDeployResult(false, 'ساخت زیردامنه‌ی workers.dev ناموفق: ${_err(s1)}');
        sub = '${(s1['result'] as Map?)?['subdomain'] ?? name}';
      }

      final secret = _rand(32);
      final script = 'privpn-relay-${_rand(6, lower: true)}';
      onStep('ساخت و آپلود رله...');
      final boundary = '----privpn${_rand(24)}';
      final meta = jsonEncode({
        'main_module': 'worker.js',
        'compatibility_date': '2025-01-01',
        'bindings': [
          {'type': 'secret_text', 'name': 'RELAY_SECRET', 'text': secret},
        ],
      });
      final b = BytesBuilder();
      void part(String name, String? filename, String type, String data) {
        b.add(utf8.encode('--$boundary\r\nContent-Disposition: form-data; name="$name"${filename == null ? '' : '; filename="$filename"'}\r\nContent-Type: $type\r\n\r\n'));
        b.add(utf8.encode(data));
        b.add(utf8.encode('\r\n'));
      }

      part('metadata', null, 'application/json', meta);
      part('worker.js', 'worker.js', 'application/javascript+module', workerCode);
      b.add(utf8.encode('--$boundary--\r\n'));
      final up = await _call('PUT', '/accounts/$accountId/workers/scripts/$script', t, body: b.toBytes(), contentType: 'multipart/form-data; boundary=$boundary');
      if (!_ok(up)) {
        if (up['_status'] == 403) return const RelayDeployResult(false, 'دسترسی «Workers Scripts: Edit» در توکن فعال نیست.');
        return RelayDeployResult(false, 'آپلود رله ناموفق: ${_err(up)}');
      }

      onStep('فعال‌سازی آدرس رله...');
      final en = await _call('POST', '/accounts/$accountId/workers/scripts/$script/subdomain', t, json: {'enabled': true, 'previews_enabled': false});
      if (!_ok(en)) return RelayDeployResult(false, 'فعال‌سازی آدرس ناموفق: ${_err(en)}');

      final host = '$script.$sub.workers.dev';
      final url = 'https://$host/?secret=${Uri.encodeQueryComponent(secret)}';
      onStep('تست سلامت رله...');
      var healthy = false;
      for (var i = 0; i < 8 && !healthy; i++) {
        await Future<void>.delayed(Duration(seconds: i == 0 ? 3 : 4));
        healthy = await _health('$url&health=1');
      }
      if (!healthy) {
        return RelayDeployResult(true, 'رله ساخته شد ولی هنوز جواب نمی‌دهد (ممکن است چند دقیقه طول بکشد یا workers.dev در شبکه‌ی تو بسته باشد). ذخیره کن و بعدا «تست سلامت» بزن.', host: host, secret: secret, url: url);
      }
      return RelayDeployResult(true, 'رله ساخته شد و سالم است.', host: host, secret: secret, url: url);
    } on _CfError catch (e) {
      return RelayDeployResult(false, e.message);
    } catch (e) {
      return RelayDeployResult(false, 'خطای ناشناخته: $e');
    }
  }

  static Future<bool> _health(String url) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await c.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 10));
      final text = await res.transform(utf8.decoder).join();
      return res.statusCode == 200 && text.contains('privpn-vpn');
    } catch (_) {
      return false;
    } finally {
      c.close(force: true);
    }
  }
}
