import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'store.dart';
import 'sim_env.dart';

/// حالت «تونل‌سازی جداگانه» (Per-app VPN)
enum TunnelMode { all, except, only }

class TunApp {
  const TunApp({required this.id, required this.name, this.path, this.kind = 'app', this.system = false, this.icon, this.custom = false});

  /// اندروید: نام بسته (com.xxx) — دسکتاپ: مسیر فایل اجرایی
  final String id;
  final String name;
  final String? path;

  /// chromium / firefox / app
  final String kind;
  final bool system;
  final Uint8List? icon;
  final bool custom;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'path': path, 'kind': kind};
}

class AppTunnel {
  static const MethodChannel _ch = MethodChannel('privpn/apps');
  static const String httpProxy = 'http://127.0.0.1:10809';
  static const String socksProxy = 'socks5://127.0.0.1:10808';

  static String lastError = '';
  static List<TunApp>? _androidCache;

  // ---------------------------------------------------------------- تنظیمات
  static TunnelMode get mode {
    switch (Store.getStr('tun_mode')) {
      case 'except':
        return TunnelMode.except;
      case 'only':
        return TunnelMode.only;
      default:
        return TunnelMode.all;
    }
  }

  static Future<void> setMode(TunnelMode m) => Store.setStr('tun_mode', m == TunnelMode.except ? 'except' : (m == TunnelMode.only ? 'only' : 'all'));

  static Set<String> get selected {
    try {
      final raw = Store.getStr('tun_apps');
      if (raw.isEmpty) return <String>{};
      return (jsonDecode(raw) as List).map((e) => '$e').toSet();
    } catch (_) {
      return <String>{};
    }
  }

  static Future<void> setSelected(Set<String> s) => Store.setStr('tun_apps', jsonEncode(s.toList()));

  static List<TunApp> get customApps {
    try {
      final raw = Store.getStr('tun_custom');
      if (raw.isEmpty) return [];
      return (jsonDecode(raw) as List)
          .whereType<Map>()
          .map((m) => TunApp(id: '${m['id']}', name: '${m['name']}', path: '${m['path']}', kind: '${m['kind'] ?? 'app'}', custom: true))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> setCustomApps(List<TunApp> l) => Store.setStr('tun_custom', jsonEncode(l.map((e) => e.toJson()).toList()));

  static String labelFor(TunnelMode m, int count) {
    switch (m) {
      case TunnelMode.all:
        return 'همهٔ برنامه‌ها';
      case TunnelMode.except:
        return count == 0 ? 'همه به‌جز انتخاب‌شده' : 'همه به‌جز $count برنامه';
      case TunnelMode.only:
        return count == 0 ? 'فقط انتخاب‌شده' : 'فقط $count برنامه';
    }
  }

  static String get modeLabel => labelFor(mode, selected.length);

  // ---------------------------------------------------------------- اندروید
  /// فهرست بسته‌هایی که باید از VPN مستثنا شوند (blockedApps پلاگین)
  static Future<List<String>> androidBlocked() async {
    if (!Platform.isAndroid) return const <String>[];
    final sel = selected;
    switch (mode) {
      case TunnelMode.all:
        return const <String>[];
      case TunnelMode.except:
        return sel.toList();
      case TunnelMode.only:
        // پلاگین فقط «مستثناکردن» را می‌شناسد؛ پس همه‌ی برنامه‌های نصب‌شده به‌جز انتخاب‌شده‌ها مستثنا می‌شوند.
        // اگر هیچ برنامه‌ای انتخاب نشده باشد همه رد می‌شوند (همان هشدار صفحه).
        try {
          final all = (await _ch.invokeListMethod<String>('packages')) ?? <String>[];
          return all.where((p) => !sel.contains(p)).toList();
        } catch (e) {
          lastError = 'لیست برنامه‌ها خوانده نشد: $e';
          return const <String>[];
        }
    }
  }

  static Future<List<TunApp>> _androidList() async {
    if (_androidCache != null) return _androidCache!;
    final raw = await _ch.invokeListMethod<dynamic>('list', {'icons': true}) ?? [];
    final out = <TunApp>[];
    for (final e in raw) {
      if (e is! Map) continue;
      Uint8List? ic;
      final b = e['icon'];
      if (b is String && b.isNotEmpty) {
        try {
          ic = base64Decode(b);
        } catch (_) {}
      }
      out.add(TunApp(id: '${e['pkg']}', name: '${e['name']}', system: e['system'] == true, icon: ic));
    }
    _androidCache = out;
    return out;
  }

  // ---------------------------------------------------------------- دسکتاپ
  static String _env(String k) => Platform.environment[k] ?? '';

  static List<List<String>> _candidates(String os) {
    // [نام, نوع, مسیرهای ممکن...]
    if (os == 'windows') {
      final pf = _env('ProgramFiles'), pf86 = _env('ProgramFiles(x86)'), la = _env('LOCALAPPDATA'), ap = _env('APPDATA');
      return [
        ['Google Chrome', 'chromium', '$pf\\Google\\Chrome\\Application\\chrome.exe', '$pf86\\Google\\Chrome\\Application\\chrome.exe', '$la\\Google\\Chrome\\Application\\chrome.exe'],
        ['Microsoft Edge', 'chromium', '$pf86\\Microsoft\\Edge\\Application\\msedge.exe', '$pf\\Microsoft\\Edge\\Application\\msedge.exe'],
        ['Mozilla Firefox', 'firefox', '$pf\\Mozilla Firefox\\firefox.exe', '$pf86\\Mozilla Firefox\\firefox.exe'],
        ['Brave', 'chromium', '$pf\\BraveSoftware\\Brave-Browser\\Application\\brave.exe', '$la\\BraveSoftware\\Brave-Browser\\Application\\brave.exe'],
        ['Opera', 'chromium', '$la\\Programs\\Opera\\opera.exe', '$pf\\Opera\\opera.exe'],
        ['Vivaldi', 'chromium', '$la\\Vivaldi\\Application\\vivaldi.exe'],
        ['Telegram', 'app', '$ap\\Telegram Desktop\\Telegram.exe'],
      ];
    }
    if (os == 'mac') {
      return [
        ['Google Chrome', 'chromium', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'],
        ['Microsoft Edge', 'chromium', '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge'],
        ['Firefox', 'firefox', '/Applications/Firefox.app/Contents/MacOS/firefox'],
        ['Brave', 'chromium', '/Applications/Brave Browser.app/Contents/MacOS/Brave Browser'],
        ['Opera', 'chromium', '/Applications/Opera.app/Contents/MacOS/Opera'],
        ['Vivaldi', 'chromium', '/Applications/Vivaldi.app/Contents/MacOS/Vivaldi'],
        ['Telegram', 'app', '/Applications/Telegram.app/Contents/MacOS/Telegram'],
      ];
    }
    return [
      ['Google Chrome', 'chromium', 'google-chrome', 'google-chrome-stable'],
      ['Chromium', 'chromium', 'chromium', 'chromium-browser'],
      ['Microsoft Edge', 'chromium', 'microsoft-edge', 'microsoft-edge-stable'],
      ['Firefox', 'firefox', 'firefox'],
      ['Brave', 'chromium', 'brave-browser', 'brave'],
      ['Opera', 'chromium', 'opera'],
      ['Vivaldi', 'chromium', 'vivaldi'],
      ['Telegram', 'app', 'telegram-desktop', 'Telegram'],
    ];
  }

  static Future<String?> _which(String exe) async {
    try {
      final r = await Process.run('which', [exe]);
      final s = '${r.stdout}'.trim();
      if (r.exitCode == 0 && s.isNotEmpty) return s.split('\n').first.trim();
    } catch (_) {}
    return null;
  }

  static String kindOfPath(String path) {
    final n = path.toLowerCase().split(RegExp(r'[\\/]')).last;
    if (n.contains('firefox')) return 'firefox';
    for (final k in ['chrome', 'chromium', 'msedge', 'edge', 'brave', 'opera', 'vivaldi', 'yandex']) {
      if (n.contains(k)) return 'chromium';
    }
    return 'app';
  }

  static Future<List<TunApp>> _desktopList() async {
    final os = Platform.isWindows ? 'windows' : (Platform.isMacOS ? 'mac' : 'linux');
    final out = <TunApp>[];
    for (final c in _candidates(os)) {
      String? found;
      for (final p in c.skip(2)) {
        if (os == 'linux') {
          found = await _which(p);
        } else if (p.isNotEmpty && File(p).existsSync()) {
          found = p;
        }
        if (found != null) break;
      }
      if (found != null) out.add(TunApp(id: found, name: c[0], path: found, kind: c[1]));
    }
    for (final a in customApps) {
      if (!out.any((e) => e.id == a.id)) out.add(a);
    }
    return out;
  }

  /// فهرست نمونه برای شبیه‌ساز (بدون دست‌زدن به سیستم واقعی)
  static List<TunApp> simCatalog(String os) {
    final names = ['Google Chrome', 'Mozilla Firefox', 'Microsoft Edge', 'Brave', 'Opera', 'Telegram', 'Discord', 'Spotify', 'Steam', 'VS Code'];
    final kinds = ['chromium', 'firefox', 'chromium', 'chromium', 'chromium', 'app', 'app', 'app', 'app', 'app'];
    return [
      for (var i = 0; i < names.length; i++)
        TunApp(id: 'sim-$os-${names[i]}', name: names[i], path: '/sim/${names[i]}', kind: kinds[i]),
    ];
  }

  static Future<List<TunApp>> _simList() async {
    if (!SimEnv.isAndroid) return simCatalog(SimEnv.isWindows ? 'windows' : (SimEnv.isMac ? 'mac' : 'linux'));
    const apps = [
      ['Chrome', 'com.android.chrome'],
      ['Telegram', 'org.telegram.messenger'],
      ['Instagram', 'com.instagram.android'],
      ['WhatsApp', 'com.whatsapp'],
      ['YouTube', 'com.google.android.youtube'],
      ['Firefox', 'org.mozilla.firefox'],
      ['Spotify', 'com.spotify.music'],
      ['X', 'com.twitter.android'],
    ];
    return [for (final a in apps) TunApp(id: a[1], name: a[0], path: null, kind: 'app')];
  }

  static Future<List<TunApp>> installed() async {
    if (SimEnv.active) return _simList();
    if (Platform.isAndroid) return _androidList();
    return _desktopList();
  }

  /// اجرای یک برنامه‌ی دسکتاپ با (یا بدون) پروکسی تونل. null = موفق، وگرنه متن خطا.
  static Future<String?> launch(TunApp a, {required bool viaTunnel}) async {
    final path = a.path;
    if (path == null || path.isEmpty) return 'مسیر برنامه مشخص نیست';
    try {
      final env = <String, String>{};
      const keys = ['HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'http_proxy', 'https_proxy', 'all_proxy'];
      if (viaTunnel) {
        for (final k in keys) {
          env[k] = k.toLowerCase().startsWith('all') ? socksProxy : httpProxy;
        }
      } else {
        for (final k in keys) {
          env[k] = '';
        }
        env['NO_PROXY'] = '*';
        env['no_proxy'] = '*';
      }
      final tmp = Directory.systemTemp.path;
      final sep = Platform.pathSeparator;
      final tag = '${viaTunnel ? 'tun' : 'direct'}_${a.id.hashCode.abs()}';
      var args = <String>[];
      if (a.kind == 'chromium') {
        // با پروفایل جداگانه تا اگر مرورگر از قبل باز است، پرچم پروکسی نادیده گرفته نشود
        args = [
          viaTunnel ? '--proxy-server=socks5://127.0.0.1:10808' : '--no-proxy-server',
          '--user-data-dir=$tmp${sep}privpn_$tag',
          '--no-first-run',
          '--no-default-browser-check',
        ];
      } else if (a.kind == 'firefox') {
        final dir = Directory('$tmp${sep}privpn_ff_$tag');
        await dir.create(recursive: true);
        final js = viaTunnel
            ? 'user_pref("network.proxy.type", 1);\n'
                'user_pref("network.proxy.socks", "127.0.0.1");\n'
                'user_pref("network.proxy.socks_port", 10808);\n'
                'user_pref("network.proxy.socks_version", 5);\n'
                'user_pref("network.proxy.socks_remote_dns", true);\n'
                'user_pref("network.proxy.allow_hijacking_localhost", true);\n'
            : 'user_pref("network.proxy.type", 0);\n';
        await File('${dir.path}${sep}user.js').writeAsString(js);
        args = ['-no-remote', '-profile', dir.path];
      }
      await Process.start(path, args, environment: env, mode: ProcessStartMode.detached);
      return null;
    } catch (e) {
      return 'اجرا نشد: $e';
    }
  }
}
