import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// پل HTTP → SOCKS5 روی localhost.
///
/// `HttpClient.findProxy` در dart:io فقط پروکسی HTTP (`PROXY host:port`) را
/// می‌پذیرد و مقدار `SOCKS5 ...` را با `Invalid proxy configuration` رد می‌کند
/// (روی همین SDK تست شده). موتور Tor و بیشتر پروکسی‌های محلی اما فقط SOCKS5
/// می‌دهند. این کلاس یک سرور کوچک حلقه‌ای بالا می‌آورد که هر درخواست `CONNECT`
/// را به دست‌دادن SOCKS5 ترجمه می‌کند؛ پس درخواست‌های HTTPS (مثل API پروتون)
/// می‌توانند از پل‌های WebTunnel یا پروکسی SOCKS5 کاربر رد شوند.
///
/// هر مقصدِ SOCKS یک پلِ جدا با کلید خودش دارد (`tor`، `user`، …) تا مسیرِ
/// ذخیره‌شده همیشه به پورت درست اشاره کند.
class ProxyBridge {
  ProxyBridge._(this.key, this.host, this._portOf);

  static final Map<String, ProxyBridge> _all = <String, ProxyBridge>{};

  final String key;
  final String host;
  int Function() _portOf;
  ServerSocket? _srv;
  int _port = 0;

  /// مقدار مناسب برای `HttpClient.findProxy`؛ رشتهٔ خالی یعنی پل بالا نیامده.
  static String findProxy(String key) {
    final b = _all[key];
    return (b == null || b._port == 0) ? '' : 'PROXY 127.0.0.1:${b._port}';
  }

  /// بالا آوردن پل با کلید [key] (یا فقط عوض کردن مقصد SOCKS آن).
  /// تا حد ممکن پورت ثابت نگه داشته می‌شود تا مسیرِ ذخیره‌شده معتبر بماند.
  static Future<String> ensure(
    String key, {
    required int Function() portOf,
    String host = '127.0.0.1',
    int preferred = 10810,
  }) async {
    final old = _all[key];
    if (old != null) {
      old._portOf = portOf;
      return findProxy(key);
    }
    final b = ProxyBridge._(key, host, portOf);
    try {
      ServerSocket? srv;
      try {
        srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, preferred);
      } catch (_) {
        srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      }
      b._srv = srv;
      b._port = srv.port;
      srv.listen(b._onConn, onError: (Object _) {}, cancelOnError: false);
      _all[key] = b;
    } catch (_) {
      b._srv = null;
      b._port = 0;
    }
    return findProxy(key);
  }

  static Future<void> stop(String key) async {
    final b = _all.remove(key);
    await b?._close();
  }

  Future<void> _close() async {
    final s = _srv;
    _srv = null;
    _port = 0;
    try {
      await s?.close();
    } catch (_) {}
  }

  // --------------------------------------------------------------- اتصال

  Future<void> _onConn(Socket client) async {
    Socket? up;
    try {
      // ۱) درخواست CONNECT را بخوان (کلاینت منتظر پاسخ ۲۰۰ می‌ماند)
      final reader = _ByteReader(StreamIterator<List<int>>(client));
      final head = await _readHead(reader);
      if (head == null) return;
      final m = RegExp(r'^CONNECT\s+([^:\s]+):(\d+)', caseSensitive: false)
          .firstMatch(head.$1);
      if (m == null) {
        client.add(ascii.encode('HTTP/1.1 400 Bad Request\r\n'
            'Connection: close\r\n\r\n'));
        await client.flush();
        return;
      }
      final target = m.group(1)!;
      final port = int.tryParse(m.group(2)!) ?? 443;

      // ۲) دست‌دادن SOCKS5 با مقصد
      final sp = _portOf();
      if (sp <= 0) throw const SocketException('socks port is down');
      up = await Socket.connect(host, sp, timeout: const Duration(seconds: 15));
      final ur = _ByteReader(StreamIterator<List<int>>(up));
      up.add(const <int>[0x05, 0x01, 0x00]); // SOCKS5 · روش بدون احراز هویت
      final hs = await ur.take(2);
      if (hs.length < 2 || hs[0] != 0x05 || hs[1] != 0x00) {
        throw const SocketException('socks auth failed');
      }
      final hb = utf8.encode(target);
      up.add(<int>[
        0x05, 0x01, 0x00, 0x03, hb.length, ...hb,
        (port >> 8) & 0xff, port & 0xff,
      ]);
      final rp = await ur.take(4);
      if (rp.length < 4 || rp[1] != 0x00) {
        throw const SocketException('socks connect refused');
      }
      // ATYP: 0x01=IPv4 · 0x04=IPv6 · 0x03=نام دامنه. آدرس برگشتی باید خوانده
      // شود وگرنه بایت‌های مانده جای داده‌های TLS را می‌گیرند.
      if (rp[3] == 0x01) {
        await ur.take(6);
      } else if (rp[3] == 0x04) {
        await ur.take(18);
      } else if (rp[3] == 0x03) {
        final lb = await ur.take(1);
        if (lb.isEmpty) throw const SocketException('socks bad reply');
        await ur.take(lb.first + 2);
      } else {
        throw const SocketException('socks bad atyp');
      }

      // ۳) تونل باز است
      client.add(ascii.encode('HTTP/1.1 200 Connection Established\r\n\r\n'));
      await client.flush();

      // ۴) پمپ دوطرفه؛ هر سمت که بسته شد، سمت مقابل هم بسته می‌شود
      await Future.wait<void>(<Future<void>>[
        _pump(reader, up),
        _pump(ur, client),
      ]);
    } catch (_) {
      try {
        client.add(ascii.encode('HTTP/1.1 502 Bad Gateway\r\n'
            'Connection: close\r\n\r\n'));
        await client.flush();
      } catch (_) {}
    } finally {
      try {
        up?.destroy();
      } catch (_) {}
      try {
        client.destroy();
      } catch (_) {}
    }
  }

  /// خواندن هدر درخواست تا `\r\n\r\n`. خروجی: (خط اول، بایت‌های اضافی).
  static Future<(String, List<int>)?> _readHead(_ByteReader r) async {
    final buf = BytesBuilder(copy: false);
    final limit = DateTime.now().add(const Duration(seconds: 20));
    while (true) {
      if (DateTime.now().isAfter(limit)) return null;
      final text = latin1.decode(buf.toBytes());
      final i = text.indexOf('\r\n\r\n');
      if (i >= 0) {
        return (text.substring(0, i), latin1.encode(text.substring(i + 4)));
      }
      final chunk = await r.next();
      if (chunk == null) return null;
      buf.add(chunk);
    }
  }

  static Future<void> _pump(_ByteReader from, Socket to) async {
    while (true) {
      final chunk = await from.next();
      if (chunk == null) break;
      to.add(chunk);
    }
    try {
      await to.flush();
    } catch (_) {}
    // Socket نیمه‌بسته (shutdown(send)) ندارد؛ بستن کامل مقصد، تونل را پایان
    // می‌دهد و طرف دیگر هم در حلقهٔ خودش تمام می‌شود.
    try {
      await to.close();
    } catch (_) {}
  }
}

/// خواندن بایت از یک سوکتِ تک‌اشتراک با بافر؛ `take(n)` دقیقاً n بایت
/// برمی‌گرداند و `next()` اول باقی‌ماندهٔ بافر و بعد تکهٔ بعدی را می‌دهد.
class _ByteReader {
  _ByteReader(this._it);

  final StreamIterator<List<int>> _it;
  final List<int> _buf = <int>[];

  Future<List<int>?> next() async {
    if (_buf.isNotEmpty) {
      final out = List<int>.from(_buf);
      _buf.clear();
      return out;
    }
    if (!await _it.moveNext()) return null;
    return _it.current;
  }

  Future<List<int>> take(int n) async {
    while (_buf.length < n) {
      if (!await _it.moveNext()) break;
      _buf.addAll(_it.current);
    }
    if (_buf.length <= n) {
      final out = List<int>.from(_buf);
      _buf.clear();
      return out;
    }
    final out = _buf.sublist(0, n);
    _buf.removeRange(0, n);
    return out;
  }
}
