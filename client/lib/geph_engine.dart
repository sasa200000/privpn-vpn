import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'vpn_android.dart';

/// خطای موتور Geph
class GephError implements Exception {
  const GephError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// نشستِ Geph: یک پروسهٔ `libgeph.so` که روی یک پورت SOCKS5 محلی مینشیند،
/// به همراه سوکت کنترل JSON-RPC (همان الگوی Tor / sing-box در این اپ).
///
/// منبع پیادهسازی و ثابتهای broker:
/// `luciferee6ih/blackdey` › `engine/geph/{GephProcess,GephControl,GephConfig}.kt`
/// (ساختهشده از geph5-client-v0.5.5).
class GephEngine {
  GephEngine._();

  static Process? _proc;
  static int socksPort = 0;
  static String controlPath = '';
  static String lastError = '';
  static final List<String> _log = <String>[];
  static Completer<bool>? _starting;

  /// کلید اجرای فعلی (secret|constraint|dryRun). موتور یک پروسه است و
  /// constraint موقع اجرا عوض نمی‌شود؛ اگر کانفیگِ بعدی کشور دیگری
  /// خواست، مثل TorEngine.setGroup پروسه باید از نو بالا بیاید.
  static String _runningKey = '';

  static bool get running => _proc != null;
  static List<String> get log => List.unmodifiable(_log);

  static void _note(String s) {
    final clean = s.replaceAll(RegExp('\x1B\\[[0-9;]*[A-Za-z]'), '').trim();
    if (clean.isEmpty) return;
    _log.add(clean);
    if (_log.length > 40) _log.removeAt(0);
  }

  static String? get binary {
    final d = AndroidVpn.nativeLibDir;
    if (d == null || d.isEmpty) return null;
    final f = File('$d/libgeph.so');
    return f.existsSync() ? f.path : null;
  }

  static Future<int> _freePort() async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final p = s.port;
    await s.close();
    return p;
  }

  static Future<void> stop() async {
    final p = _proc;
    _proc = null;
    _runningKey = '';
    socksPort = 0;
    if (p == null) return;
    try {
      await _rpc('stop', timeoutMs: 1500);
    } catch (_) {}
    try {
      await p.exitCode.timeout(const Duration(milliseconds: 800));
      return;
    } on TimeoutException {}
    try {
      p.kill();
    } catch (_) {}
    try {
      await p.exitCode.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      try {
        p.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }
  }

  /// اجرای موتور. [dryRun] یعنی فقط سوکت کنترل، بدون تونل (برای ثبتنام
  /// رایگان). در حالت عادی تا **متصل شدن واقعی تونل** صبر می‌کند
  /// (`conn_info == Connected`)، نه فقط تا بالا آمدن سوکت کنترل؛ وگرنه
  /// پینگ/اتصالِ بلافاصله بعد از start همیشه -1 (Timeout) می‌گرفت.
  /// [exitConstraint] همان مقدار JSON پروتکل است (`auto` یا
  /// `{"country":"US"}` / `{"country_city":["US","New York"]}`).
  static Future<bool> start({
    required String secret,
    bool dryRun = false,
    int bootstrapSec = 60,
    Object? exitConstraint,
  }) async {
    final key =
        '$secret|${exitConstraint ?? 'auto'}|${dryRun ? 'dry' : 'live'}';
    if (_proc != null && !dryRun) {
      if (_runningKey == key) {
        // پروسه زنده است ولی شاید تونلش مرده باشد (auth/exit قطع شده)؛
        // اعتماد کورکورانه به _proc باعث می‌شد اتصال بعدی روی موتور مرده
        // بلافاصله -1 بگیرد. فقط وقتی تونل واقعاً Connected است بازاستفاده کن.
        if (await connected()) return true;
        await stop();
      } else {
        // کشور/سکرتِ دیگری لازم است: پروسهٔ قبلی با constraint قدیمی بالا
        // مانده؛ متوقفش کن تا _startNow با کانفیگ جدید بیاید.
        await stop();
      }
    }
    final pending = _starting;
    if (pending != null) return pending.future;
    final c = Completer<bool>();
    _starting = c;
    try {
      final ok = await _startNow(secret, dryRun, bootstrapSec, key,
          exitConstraint: exitConstraint);
      if (!c.isCompleted) c.complete(ok);
      return ok;
    } catch (e) {
      lastError = '$e';
      if (!c.isCompleted) c.complete(false);
      return false;
    } finally {
      _starting = null;
    }
  }

  static Future<bool> _startNow(
      String secret, bool dryRun, int bootstrapSec, String key,
      {Object? exitConstraint}) async {
    lastError = '';
    _log.clear();
    final exe = binary;
    if (exe == null) {
      lastError = 'libgeph.so در APK پیدا نشد — نسخهٔuniversal/معماری گوشی را نصب کن';
      return false;
    }
    final base = await Directory.systemTemp.createTemp('privpn_geph_');
    controlPath = '${base.path}/control.sock';
    // `cache` در Configِ geph5 **مسیر فایل دیتابیس** است نه پوشه
    // (database.rs::resolve_db_path همان را مستقیم به SQLite می‌دهد)؛
    // پوشه دادن باعث می‌شد SQLite با «unable to open database» (کد 14)
    // بمیرد و موتور فوراً بسته شود.
    //
    // فایل باید **پایدار** بماند (به‌ازای هر حساب یکی، مثل cacheFile در
    // MooshVpn): geph5 توکن اتصال/نتیجهٔ PoW امروز را داخل همان دیتابیس
    // نگه می‌دارد؛ ساختن دیتابیس تازه در هر پینگ یعنی مذاکرهٔ کامل با
    // بروکر برای هر تست (کند) و سوزاندن سهمیهٔ محدودِ روزانه.
    final cache = await _persistentCache(secret);
    // اطمینان از قابل اجرا بودن باینری (روی بعضی دستگاهها extract بدون
    // بیت اجرا میشود)
    try {
      await Process.run('chmod', ['755', exe]);
    } catch (_) {}

    final port = dryRun ? 0 : await _freePort();
    if (!dryRun) socksPort = port;
    final conf = _config(
      secret: secret,
      dryRun: dryRun,
      socks: dryRun ? null : '127.0.0.1:$port',
      control: controlPath,
      cache: cache,
      exitConstraint: exitConstraint ?? 'auto',
    );
    final cf = File('${base.path}/config.json');
    await cf.writeAsString(jsonEncode(conf));

    Process p;
    try {
      p = await Process.start(
        exe,
        ['--config', cf.path],
        workingDirectory: base.path,
        environment: <String, String>{
          'RUST_LOG': 'geph=info',
          'NO_COLOR': '1',
          'TERM': 'dumb',
          'HOME': base.path,
          'TMPDIR': Directory.systemTemp.path,
        },
      );
    } catch (e) {
      lastError = 'اجرای Geph ناموفق: $e';
      return false;
    }
    _proc = p;
    p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(_note,
        onError: (_) {});
    p.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(_note,
        onError: (_) {});

    final done = Completer<bool>();
    unawaited(p.exitCode.then((code) {
      if (identical(_proc, p)) {
        _proc = null;
        _runningKey = '';
        socksPort = 0;
      }
      if (!done.isCompleted) {
        lastError = 'Geph بسته شد (کد $code) • ${_tail}';
        done.complete(false);
      }
    }));

    // صبر تا سوکت کنترل آماده شود
    final deadline = DateTime.now().add(Duration(seconds: bootstrapSec));
    var controlUp = false;
    while (DateTime.now().isBefore(deadline)) {
      if (await _reachable()) {
        controlUp = true;
        break;
      }
      if (_proc == null) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (!controlUp) {
      if (done.isCompleted) return done.future;
      lastError = 'Geph تا $bootstrapSec ثانیه بالا نیامد • ${_tail}';
      await stop();
      return false;
    }
    _runningKey = key;
    if (dryRun) {
      if (!done.isCompleted) done.complete(true);
      return true;
    }
    // سوکت کنترل بالا آمده ولی تونل هنوز Connecting است؛ منتظر Connected
    // بمان وگرنه delay() بلافاصله -1 (Timeout) می‌دهد.
    while (DateTime.now().isBefore(deadline)) {
      if (_proc == null) break;
      if (await connected()) {
        if (!done.isCompleted) done.complete(true);
        return true;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (done.isCompleted) return false;
    await stop();
    lastError = 'Geph تا $bootstrapSec ثانیه متصل نشد • ${_tail}';
    return false;
  }

  static String get _tail =>
      _log.length > 4 ? _log.sublist(_log.length - 4).join(' | ') : _log.join(' | ');

  // ------------------------------------------------------------ سوکت کنترل

  static Future<bool> _reachable() async {
    try {
      final s = await Socket.connect(
          InternetAddress(controlPath, type: InternetAddressType.unix), 0,
          timeout: const Duration(milliseconds: 400));
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// JSON-RPC 2.0 خطی روی Unix socket؛ هر درخواست یک اتصال.
  static Future<dynamic> _rpc(String method,
      {List<dynamic> params = const <dynamic>[], int timeoutMs = 10000}) async {
    final s = await Socket.connect(
        InternetAddress(controlPath, type: InternetAddressType.unix), 0,
        timeout: Duration(milliseconds: timeoutMs));
    try {
      s.add(utf8.encode(jsonEncode(<String, dynamic>{
            'jsonrpc': '2.0',
            'method': method,
            'params': params,
            'id': 1,
          }) + '\n'));
      await s.flush();
      final line = await utf8
          .decoder
          .bind(s)
          .first
          .timeout(Duration(milliseconds: timeoutMs));
      final j = jsonDecode(line) as Map<String, dynamic>;
      final err = j['error'];
      if (err != null) {
        throw GephError('${err is Map ? err['message'] ?? err : err}');
      }
      var r = j['result'];
      // برخی بیلدها نتیجه را {"Ok": ...} برمیگردانند
      if (r is Map && r.length == 1 && r.containsKey('Ok')) r = r['Ok'];
      if (r is Map && r.length == 1 && r.containsKey('Err')) {
        throw GephError('${r['Err']}');
      }
      return r;
    } finally {
      s.destroy();
    }
  }

  /// وضعیت تونل.
  static Future<bool> connected() async {
    try {
      final r = await _rpc('conn_info', timeoutMs: 4000);
      if (r is! Map) return false;
      final sessions = r['sessions'];
      return r['state'] == 'Connected' && sessions is List && sessions.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// خروجی‌های شبکه از خودِ موتور (`net_status`): نقشهٔ hostname ←
  /// [pubkey, descriptor, metadata]. descriptor: country/city/load.
  /// خالی یعنی موتور هنوز broker را نگرفته (در dryRun هم کار می‌کند
  /// چون broker_rpc به broker وصل می‌شود).
  static Future<List<Map<String, dynamic>>> exits() async {
    try {
      final r = await _rpc('net_status', timeoutMs: 30000);
      if (r is! Map) return const <Map<String, dynamic>>[];
      final raw = r['exits'];
      if (raw is! Map) return const <Map<String, dynamic>>[];
      final out = <Map<String, dynamic>>[];
      raw.forEach((host, v) {
        if (v is List && v.length >= 2 && v[1] is Map) {
          final d = (v[1] as Map).cast<String, dynamic>();
          out.add(<String, dynamic>{
            'host': '$host',
            'country': '${d['country'] ?? ''}'.toUpperCase(),
            'city': '${d['city'] ?? ''}',
            'load': (d['load'] as num?)?.toDouble() ?? 1.0,
          });
        }
      });
      out.sort(
          (a, b) => (a['load'] as double).compareTo(b['load'] as double));
      return out;
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  /// پینگ واقعی از داخل تونل SOCKS5.
  static Future<int> delay({int timeoutSec = 12}) async {
    if (socksPort <= 0) return -1;
    final sw = Stopwatch()..start();
    Socket? s;
    try {
      s = await Socket.connect(InternetAddress.loopbackIPv4, socksPort,
          timeout: Duration(seconds: timeoutSec));
      s.add(const <int>[0x05, 0x01, 0x00]);
      final hs = await _take(s, 2, timeoutSec);
      if (hs.length < 2 || hs[0] != 0x05 || hs[1] != 0x00) return -1;
      final host = utf8.encode('cp.cloudflare.com');
      s.add(<int>[
        0x05, 0x01, 0x00, 0x03, host.length, ...host, 0x00, 0x50,
      ]);
      final rp = await _take(s, 4, timeoutSec);
      if (rp.length < 4 || rp[1] != 0x00) return -1;
      // خواندن آدرس برگشتی SOCKS
      if (rp[3] == 0x01) {
        await _take(s, 6, timeoutSec);
      } else if (rp[3] == 0x04) {
        await _take(s, 18, timeoutSec);
      } else if (rp[3] == 0x03) {
        final lb = await _take(s, 1, timeoutSec);
        if (lb.isEmpty) return -1;
        await _take(s, lb.first + 2, timeoutSec);
      } else {
        return -1;
      }
      s.add(utf8.encode(
          'GET /generate_204 HTTP/1.1\r\nHost: cp.cloudflare.com\r\n'
          'Connection: close\r\n\r\n'));
      final resp = await _take(s, 16, timeoutSec);
      if (!utf8.decode(resp, allowMalformed: true).contains('204') &&
          !utf8.decode(resp, allowMalformed: true).contains('200')) {
        return -1;
      }
      return sw.elapsedMilliseconds > 0 ? sw.elapsedMilliseconds : 1;
    } catch (_) {
      return -1;
    } finally {
      s?.destroy();
    }
  }

  static Future<List<int>> _take(Socket s, int n, int timeoutSec) async {
    final buf = <int>[];
    final deadline = DateTime.now().add(Duration(seconds: timeoutSec));
    final sub = s.listen((d) => buf.addAll(d), onError: (_) {});
    while (buf.length < n && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await sub.cancel();
    return buf.take(n).toList();
  }

  // ------------------------------------------------------------ حساب رایگان

  /// ساخت حساب رایگان: موتور مسئلهٔ Proof-of-Work را حل میکند و کد حساب
  /// (Secret) برمیگرداند. زمانبر است (چند دقیقه).
  static Future<String> registerFree(
      {void Function(double)? onProgress, bool Function()? cancelled}) async {
    final ok = await start(secret: '', dryRun: true, bootstrapSec: 40);
    if (!ok) throw GephError(lastError);
    try {
      final idx = await _rpc('start_registration', timeoutMs: 30000);
      final deadline = DateTime.now().add(const Duration(minutes: 15));
      while (DateTime.now().isBefore(deadline)) {
        if (cancelled?.call() == true) throw const GephError('لغو شد');
        final r = await _rpc('poll_registration',
            params: <dynamic>[idx], timeoutMs: 10000);
        if (r is Map) {
          final p = (r['progress'] as num?)?.toDouble() ?? 0.0;
          onProgress?.call(p.clamp(0.0, 1.0));
          final sec = r['secret'];
          if (sec is String && sec.trim().isNotEmpty) return sec.trim();
        }
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      }
      throw const GephError('ساخت حساب رایگان تمام نشد — دوباره تلاش کنید');
    } finally {
      await stop();
    }
  }

  // ------------------------------------------------------------ کانفیگ

  /// مسیر پایدار دیتابیس Geph برای هر حساب: هش FNV-1a از secret تا نام فایل
  /// بین اجراها ثابت بماند و خودِ secret هم در نام فایل لو نرود. فایل‌های
  /// کهنه‌تر از ۳ روز پاک می‌شوند تا انباشته نشوند.
  static Future<String> _persistentCache(String secret) async {
    var h = 0x811c9dc5;
    for (final c in secret.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    final dir = Directory.systemTemp.path;
    final file = '$dir/privpn_geph_${h.toRadixString(16)}.db';
    try {
      final cutoff = DateTime.now().subtract(const Duration(days: 3));
      await for (final e in Directory(dir).list()) {
        if (e is! File) continue;
        final name = e.uri.pathSegments.isEmpty ? '' : e.uri.pathSegments.last;
        if (!name.startsWith('privpn_geph_') || !name.endsWith('.db')) continue;
        final st = await e.stat();
        if (st.modified.isBefore(cutoff)) {
          try {
            await e.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return file;
  }

  static Map<String, dynamic> _config({
    required String secret,
    required bool dryRun,
    required String? socks,
    required String control,
    required String cache,
    Object exitConstraint = 'auto',
  }) {
    return <String, dynamic>{
      'socks5_listen': socks,
      'http_proxy_listen': null,
      'pac_listen': null,
      'control_listen': null,
      'control_listen_unix': control,
      'exit_constraint': exitConstraint,
      'allow_direct': !dryRun,
      'cache': cache,
      'broker': <String, dynamic>{
        'priority_race': <String, dynamic>{
          '1500': <String, dynamic>{
            'aws_lambda': <String, dynamic>{
              'function_name': 'geph-lambda-bouncer',
              'region': 'us-east-1',
              'obfs_key':
                  '855MJGAMB58MCPJBB97NADJ36D64WM2T:C4TN2M1H68VNMRVCCH57GDV2C5VN6V3RB8QMWP235D0P4RT2ACV7GVTRCHX3EC37',
            },
          },
          '1000': _fronted('https://gcore.com/', 'broker-gcore.geph.io'),
          '0': _fronted(
              'https://fonts.bunny.net/', 'geph-broker-d5ff98b7.b-cdn.net'),
          '500': _fronted('https://www.cdn77.com/', '1826209743.rsc.cdn77.org'),
        },
      },
      'tunneled_broker': <String, dynamic>{
        'direct': 'https://broker.geph.io',
      },
      'broker_keys': <String, dynamic>{
        'master':
            '88c1d2d4197bed815b01a22cadfc6c35aa246dddb553682037a118aebfaa3954',
        'mizaru_free':
            '0558216cbab7a9c46f298f4c26e171add9af87d0694988b8a8fe52ee932aa754',
        'mizaru_plus':
            'cf6f58868c6d9459b3a63bc2bd86165631b3e916bad7f62b578cd9614e0bcb3b',
        'mizaru_bw':
            '3082010a0282010100d0ae53a794ea37bf2e100cb3a872177ec6c11e8375fdcbf92960ce0293465674eb1426a1841b7622a58979a5ff3f8aa2301a621545e9b90bb39d1a6bfda19d6ca1aae74a3192ddfd2b9558eb652c3c2c22f42bdde272852fb67d93cae5846213512c474bf799844aee019bf718f6fa64223be06364459fc8dec66796b141d450d730c4fffe1cac7df8f05591560afa44bcf274f6c0e2303b39c21ab09d19b459ee594512b8341f3d407c026e2509f42c6d89f82f6a3a36fd5c05ad423cd99ad39089403eb9122ea60ef6648afff65438e8e26ce41fa55b9b18741965c77a627bae947bd38fc345e9adab42d6c458f6e194e4232cfd3f04924d5a5e932fe769610203010001',
      },
      'port_forward': <dynamic>[],
      'spoof_dns': false,
      'passthrough_china': false,
      'allow_lan': true,
      'dry_run': dryRun,
      'credentials': <String, dynamic>{'secret': secret},
      'sess_metadata': <String, dynamic>{
        'filter': <String, dynamic>{'nsfw': false, 'ads': false},
      },
      'task_limit': null,
    };
  }

  static Map<String, dynamic> _fronted(String front, String host) =>
      <String, dynamic>{
        'fronted': <String, dynamic>{'front': front, 'host': host},
      };
}
