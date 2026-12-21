import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'tor_bridges.dart';
import 'vpn_android.dart';

/// موتور Tor + WebTunnel (پورت‌شده از Blackdey).
///
/// دقیقاً همان الگوی `libsingbox.so` را دارد: `libtor.so` (یک اجرایی Android)
/// به‌عنوان پروسه بالا می‌آید، روی یک پورت SOCKS5 محلی می‌نشیند و پل‌های
/// WebTunnel از `assets/tor/bridges-webtunnel.txt` خوانده می‌شوند. زنجیره‌ی
/// اتصال (Xray VPN ← SOCKS محلی) همین‌طوری کار می‌کند چون `chainConfig`
/// outbound از نوع socks دارد.
class TorEngine {
  static Process? _proc;
  static int socksPort = 0;
  static String lastError = '';
  static final List<String> _log = <String>[];

  static bool get running => _proc != null;
  static List<String> get log => List.unmodifiable(_log);

  static String? _lib(String name) {
    final d = AndroidVpn.nativeLibDir;
    if (d == null || d.isEmpty) return null;
    final f = File('$d/$name');
    return f.existsSync() ? f.path : null;
  }

  static String _tail() => _log.length > 3 ? _log.sublist(_log.length - 3).join(' | ') : _log.join(' | ');

  static void _note(String line) {
    if (line.trim().isEmpty) return;
    _log.add(line.trim());
    if (_log.length > 40) _log.removeAt(0);
  }

  static Future<int> _freePort() async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final p = s.port;
    await s.close();
    return p;
  }

  static String _group = 'main';
  static Future<void> setGroup(String group) async {
    if (_group == group && _proc != null) return;
    if (_proc != null) await stop();
    _group = group;
  }

  /// پل‌های WebTunnel: لیست بهروزشده (کش/منبع) + تقسیم بر گروه کانفیگ.
  static Future<List<String>> _bridges({int take = 8, bool retry = false}) async {
    final all = await TorBridges.load();
    if (all.isEmpty) {
      lastError = 'لیست پل‌های WebTunnel خالی است';
      return const <String>[];
    }
    final chosen = retry
        ? TorBridges.forGroup('$_group-retry', take: take)
        : TorBridges.forGroup(_group, take: take);
    if (chosen.isEmpty) {
      lastError = 'لیست پل‌های WebTunnel خالی است';
      return const <String>[];
    }
    // خطوط پل با آی‌پی placeholder نوشته می‌شوند (IPv6 از رنج RFC 3849 یا
    // IPv4 ساختگی) و Tor آن را ترجیح می‌دهد و به آدرس ناموجود وصل می‌شود؛
    // تنها آدرس واقعی، دامنهٔ url= است که webtunnel باید resolve کند.
    // برای همین آی‌پی پل را با 1.1.1.1 جایگزین می‌کنیم تا Tor فقط از
    // url= استفاده کند (در torrc هم `ClientUseIPv4 1` / `ClientUseIPv6 0`
    // هست؛ `ClientUseIPv4Only` در Tor 0.4.9 اصلاً وجود ندارد).
    return [
      for (final b in chosen)
        b.replaceFirst(
          RegExp(r'webtunnel\s+(\[[^\]]+\]|\S+):\d+'),
          'webtunnel 1.1.1.1:443',
        ),
    ];
  }

  /// بالا آوردن Tor. اگر از قبل بالا باشد فوراً true برمی‌گرداند.
  /// چند پینگ همزمان (مثلاً ۶ کانفیگ Tor) باید فقط یک پروسه بسازند.
  static Completer<bool>? _starting;
  static Future<bool> start({void Function(String)? onLog, int bootstrapSec = 90}) async {
    if (_proc != null) return true;
    final pending = _starting;
    if (pending != null) return pending.future;
    final c = Completer<bool>();
    _starting = c;
    try {
      var ok = await _startNow(onLog: onLog, bootstrapSec: bootstrapSec);
      if (!ok) {
        // یک بار دیگر با گروه/پل‌های دیگر تلاش کن: اگر پل‌های این گروه
        // مرده باشند، bootstrap تا سقف صبر می‌کند و همهٔ کانفیگ‌ها Timeout
        // می‌شوند، در حالی که گروه‌های دیگر ممکن است سالم باشند.
        _note('Tor: تلاش دوباره با پل‌های دیگر');
        ok = await _startNow(
            onLog: onLog, bootstrapSec: bootstrapSec, retryBridges: true);
      }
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
      {void Function(String)? onLog,
      int bootstrapSec = 90,
      bool retryBridges = false}) async {
    lastError = '';
    _log.clear();

    final tor = _lib('libtor.so');
    final pt = _lib('libwebtunnel.so');
    if (tor == null) {
      lastError = 'libtor.so پیدا نشد (${AndroidVpn.libDiag})';
      return false;
    }
    if (pt == null) {
      lastError = 'libwebtunnel.so پیدا نشد (${AndroidVpn.libDiag})';
      return false;
    }

    try {
      final base = Directory('${Directory.systemTemp.path}/privpn_tor');
      if (!base.existsSync()) base.createSync(recursive: true);
      final dd = Directory('${base.path}/data');
      if (!dd.existsSync()) dd.createSync(recursive: true);

      final bridges = await _bridges(retry: retryBridges);
      if (bridges.isEmpty) {
        lastError = 'لیست پل‌های WebTunnel خالی است';
        return false;
      }

      final port = await _freePort();
      final rc = StringBuffer()
        ..writeln('DataDirectory ${dd.path}')
        ..writeln('SocksPort 127.0.0.1:$port')
        ..writeln('Log notice stdout')
        ..writeln('ClientTransportPlugin webtunnel exec $pt')
        // پل‌های WebTunnel با placeholder آی‌پی (RFC 3849) نوشته می‌شوند و
        // واقعی‌شان فقط در url= است. آی‌پی پل قبلاً با 1.1.1.1 جایگزین شده
        // تا Tor به آدرس ناموجود وصل نشود؛ اینجا فقط IPv4 را نگه می‌داریم.
        // `ClientUseIPv4Only` در Tor 0.4.9 وجود ندارد و کل تور را با خطای
        // «Unknown option» می‌کشت (روی دستگاه: بسته شد کد 1) — گزینه‌های
        // معتبر `ClientUseIPv4` و `ClientUseIPv6` هستند.
        ..writeln('ClientUseIPv4 1')
        ..writeln('ClientUseIPv6 0')
        ..writeln('UseBridges 1');
      for (final b in bridges) {
        rc.writeln('Bridge $b');
      }
      rc.writeln('AvoidDiskWrites 1');
      final rcFile = File('${base.path}/torrc');
      await rcFile.writeAsString(rc.toString());

      // DataDirectory ثابت است؛ اگر پروسهٔ Torِ باقی‌مانده از اجرای قبل
      // (کرش/بستن اپ، یا stopِ ناتمام) هنوز زنده باشد، تور جدید ۵ ثانیه
      // صبر می‌کند و با «another Tor process is running with the same data
      // directory» می‌میرد — دقیقاً همان خطایی که در لاگ دستگاه دیده شد.
      await _killLeftovers(<String>[tor, pt]);

      final p = await Process.start(tor, ['-f', rcFile.path],
          workingDirectory: base.path, environment: {'HOME': base.path, 'TMPDIR': base.path});
      _proc = p;
      socksPort = port;

      final done = Completer<bool>();
      void onDone(bool ok, [String? why]) {
        if (done.isCompleted) return;
        if (!ok) lastError = why ?? _tail();
        done.complete(ok);
      }

      p.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        _note(line);
        if (line.contains('Bootstrapped 100%')) onDone(true);
        if (line.contains('Fatal')) onDone(false, 'Tor fatal: $line');
      }, onError: (_) {});
      p.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(_note, onError: (_) {});
      unawaited(p.exitCode.then((code) {
        if (identical(_proc, p)) {
          _proc = null;
          socksPort = 0;
        }
        onDone(false, 'Tor بسته شد (کد $code) • ${_tail()}');
      }));

      bool ok;
      try {
        ok = await done.future.timeout(Duration(seconds: bootstrapSec));
      } on TimeoutException {
        onDone(false, 'تا $bootstrapSec ثانیه بالا نیامد • ${_tail()}');
        ok = false;
      }
      if (!ok) {
        await stop();
        return false;
      }
      onLog?.call('Tor: متصل شد (WebTunnel) • SOCKS 127.0.0.1:$port');
      return true;
    } catch (e) {
      lastError = '$e';
      await stop();
      return false;
    }
  }

  static Future<void> stop() async {
    final p = _proc;
    _proc = null;
    socksPort = 0;
    if (p == null) return;
    try {
      p.kill();
    } catch (_) {}
    try {
      await p.exitCode.timeout(const Duration(seconds: 3));
    } catch (_) {
      try {
        p.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }
  }

  /// کشتن پروسه‌های باقی‌ماندهٔ Tor/PT همین برنامه.
  ///
  /// فقط وقتی صدا زده می‌شود که پروسهٔ خودِ ما اصلاً بالا نیست (`_proc ==
  /// null`)؛ هر پروسه‌ای که نام باینری‌های خودمان را در cmdline داشته باشد
  /// یتیم شده و باید برود، وگرنه DataDirectory قفل می‌ماند.
  ///
  /// تشخیص با **نام فایل** (نه مسیر کامل) است: بعد از هر بروزرسانی اپ، مسیر
  /// کتابخانه‌ها عوض می‌شود (`/data/app/~~…/lib/arm64`) و پروسهٔ باقی‌ماندهٔ
  /// نسخهٔ قبلی دیگر با مسیر جدید پیدا نمی‌شود — دقیقاً اتفاقی که باعث بود
  /// بعد از آپدیت همچنان «another Tor process … same data directory» بیاید.
  /// خواندن `/proc/<pid>/cmdline` فقط برای UID خودِ برنامه ممکن است، پس
  /// ناخواسته به پروسهٔ هیچ اپ دیگری دست نمی‌زنیم.
  static Future<void> _killLeftovers(List<String> binaries) async {
    final names = <String>{for (final b in binaries) b.split('/').last};
    if (names.isEmpty) return;
    try {
      final entries = Directory('/proc').listSync(followLinks: false);
      for (final e in entries) {
        final name = e.path.split('/').last;
        if (name == 'self' || int.tryParse(name) == null) continue;
        String cmd;
        try {
          cmd = await File('${e.path}/cmdline').readAsString();
        } catch (_) {
          continue; // پروسهٔ دیگری در /proc خوانا نیست
        }
        if (!names.any((n) => cmd.contains(n))) continue;
        try {
          Process.killPid(int.parse(name), ProcessSignal.sigkill);
        } catch (_) {}
      }
    } catch (_) {
      // /proc در بعضی دستگاه‌ها محدود است؛ در این حالت همان رفتار قبلی
    }
  }

  /// پینگ واقعی: اگر Tor بالا نیست بالا می‌آید، بعد یک درخواست HTTP کامل از
  /// داخل تونل (SOCKS5 → CONNECT → generate_204) زده می‌شود. -1 یعنی شکست.
  /// bootstrap پیش‌فرض ۱۱۰ ثانیه است: پل‌های WebTunnel در شبکه‌ی فیلترشده معمولاً
  /// بیش از ۳۰ ثانیه لازم دارند و با ۳۰/۶۰ ثانیه پینگ همیشه -1 می‌شد.
  static int _lastFailAt = 0;

  static Future<int> delay({int bootstrapSec = 110, int timeoutSec = 12}) async {
    // پس از یک شکستِ تازه، ۴۵ ثانیه دوباره bootstrap نکن: ۶ کانفیگ Tor در پس‌زمینه
    // نباید هر کدام یک بالا آمدنِ کاملِ شکست‌خورده را از نو تحمل کنند (۱۰ دقیقه Timeout).
    if (_proc == null &&
        DateTime.now().millisecondsSinceEpoch - _lastFailAt < 45000) {
      return -1;
    }
    if (!await start(bootstrapSec: bootstrapSec)) {
      _lastFailAt = DateTime.now().millisecondsSinceEpoch;
      return -1;
    }
    _lastFailAt = 0;
    final port = socksPort;
    if (port == 0) return -1;
    return _socksHttpDelay('127.0.0.1', port, timeoutSec: timeoutSec);
  }

  // ------------------------------------------------------------------ پروکسی
  /// خواندن تدریجی سوکت (سوکت تک‌اشتراک است؛ فقط یک بار listen می‌شود).
  static Future<int> _socksHttpDelay(String host, int port, {int timeoutSec = 12, String target = 'cp.cloudflare.com'}) async {
    final sw = Stopwatch()..start();
    Socket? s;
    _Buf? r;
    try {
      s = await Socket.connect(host, port, timeout: Duration(seconds: timeoutSec));
      r = _Buf(s, timeoutSec);

      s.add(const [0x05, 0x01, 0x00]); // SOCKS5 · 1 method · no-auth
      final hs = await r.take(2);
      if (hs.length < 2 || hs[0] != 0x05 || hs[1] != 0x00) return -1;

      final hb = utf8.encode(target);
      s.add([0x05, 0x01, 0x00, 0x03, hb.length, ...hb, 0x00, 0x50]);
      final rp = await r.take(4);
      if (rp.length < 4 || rp[1] != 0x00) return -1;
      // ATYP: 0x01=IPv4(4) · 0x04=IPv6(16) · 0x03=domain(1+len+2). هر سه باید
      // خوانده شوند وگرنه بایت‌های مانده جای پاسخ HTTP را می‌گیرند و پینگ -1 می‌شود.
      if (rp[3] == 0x01) {
        await r.take(6);
      } else if (rp[3] == 0x04) {
        await r.take(18);
      } else if (rp[3] == 0x03) {
        final lb = await r.take(1);
        if (lb.isEmpty) return -1;
        await r.take(lb.first + 2);
      } else {
        return -1;
      }

      s.add(ascii.encode('GET /generate_204 HTTP/1.1\r\nHost: $target\r\n'
          'Connection: close\r\nUser-Agent: privpn\r\n\r\n'));
      final head = await r.takeUntil('\r\n\r\n');
      final line = head.split('\r\n').first;
      if (!line.contains(' 204') && !line.contains(' 200')) return -1;
      final ms = sw.elapsedMilliseconds;
      return ms < 1 ? 1 : ms;
    } catch (_) {
      return -1;
    } finally {
      r?.close();
      try {
        s?.destroy();
      } catch (_) {}
    }
  }
}

/// بافر خواندن سوکت (یک listen، چند take).
class _Buf {
  _Buf(this._s, this.timeoutSec) {
    _sub = _s.listen((d) {
      _b.addAll(d);
      final w = _w;
      if (w != null && !w.isCompleted) w.complete();
    }, onError: (Object _) {
      _done = true;
      final w = _w;
      if (w != null && !w.isCompleted) w.complete();
    }, onDone: () {
      _done = true;
      final w = _w;
      if (w != null && !w.isCompleted) w.complete();
    });
  }

  final Socket _s;
  final int timeoutSec;
  StreamSubscription<List<int>>? _sub;
  final List<int> _b = <int>[];
  Completer<void>? _w;
  bool _done = false;

  Future<void> _pump() async {
    if (_b.isNotEmpty || _done) return;
    final w = Completer<void>();
    _w = w;
    try {
      await w.future.timeout(Duration(seconds: timeoutSec));
    } on TimeoutException {
      throw TimeoutException('socks read timeout');
    }
  }

  Future<List<int>> take(int n) async {
    while (_b.length < n) {
      if (_done) return _b;
      await _pump();
    }
    final r = _b.sublist(0, n);
    _b.removeRange(0, n);
    return r;
  }

  Future<String> takeUntil(String marker) async {
    final m = ascii.encode(marker);
    while (true) {
      for (var i = 0; i + m.length <= _b.length; i++) {
        var hit = true;
        for (var j = 0; j < m.length; j++) {
          if (_b[i + j] != m[j]) {
            hit = false;
            break;
          }
        }
        if (hit) {
          final r = String.fromCharCodes(_b.sublist(0, i + m.length));
          _b.removeRange(0, i + m.length);
          return r;
        }
      }
      if (_done) return String.fromCharCodes(_b);
      await _pump();
    }
  }

  void close() {
    _sub?.cancel();
  }
}
