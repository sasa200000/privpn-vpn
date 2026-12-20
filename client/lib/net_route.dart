import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'proxy_bridge.dart';
import 'store.dart';
import 'tor_engine.dart';

/// مسیرِ دور زدن برای درخواست‌های HTTP که دامنه‌هایشان در شبکهٔ فیلترشده
/// (ایران) بسته است — مثلاً API پروتون و Windscribe.
///
/// نکتهٔ مهم: پلاگین v2ray با `addDisallowedApplication(getPackageName())`
/// خودِ اپ را از تونل VPN مستثنا می‌کند (تا حلقهٔ Xray بسته شود)، پس
/// «اول وصل شو، بعد درخواست بزن» هیچ‌وقت جواب نمی‌دهد. درخواست باید
/// صریحاً از یکی از این مسیرها رد شود:
///
///  ۱) مسیری که آخرین بار جواب داده (سریع‌ترین)
///  ۲) مستقیم، اگر هنوز امتحان نشده باشد
///  ۳) پروکسی بالادستی کاربر (HTTP، یا SOCKS5 از راه پل محلی)
///  ۴) موتور Tor با پل‌های WebTunnel (خودکار بالا می‌آید)
class NetRoute {
  NetRoute._();

  static const String direct = '';
  static const String user = 'user';
  static const String tor = 'tor';

  /// مسیرِ کارکردهٔ آخر؛ null یعنی هنوز معلوم نیست.
  static String? pinned;
  static bool directDead = false; // مستقیم جواب نداد → دوباره امتحان نشود
  static int torFailAt = 0; // شکستِ آخرین بالا آوردن Tor (cooldown 60s)

  /// مرحلهٔ کاری در حین درخواست؛ صفحهٔ ورود نمایشش می‌دهد.
  static final ValueNotifier<String> stage = ValueNotifier<String>('');

  static String get torError => TorEngine.lastError;

  static void markDead(String route) {
    if (route == direct) directDead = true;
  }

  static void pin(String route) => pinned = route;

  /// ترتیب مسیرهایی که باید امتحان شوند.
  /// [upstreamRaw] متن خام پروکسی بالادستی کاربر ('' یعنی ندارد).
  static List<String> order({required String upstreamRaw}) {
    final out = <String>[];
    final p = pinned;
    if (p != null) out.add(p);
    if (!directDead && !out.contains(direct)) out.add(direct);
    if (upstreamRaw.trim().isNotEmpty && !out.contains(user)) out.add(user);
    return out;
  }

  /// رشتهٔ مناسب برای `HttpClient.findProxy` هر مسیر. dart:io فقط
  /// `PROXY host:port` را می‌فهمد (کلمهٔ `SOCKS5 ...` خطای Invalid proxy
  /// می‌دهد — تست شده)؛ پورت Tor و پروکسی SOCKS5 کاربر پس از پلِ محلی
  /// به همین شکل درمی‌آیند.
  static Future<String> findProxy(String route, {required String upstreamRaw}) async {
    if (route == tor) {
      await ProxyBridge.ensure('tor',
          portOf: () => TorEngine.socksPort, preferred: 10810);
      return ProxyBridge.findProxy('tor');
    }
    if (route == user) {
      final raw = upstreamRaw.trim();
      if (raw.isEmpty) return '';
      final isSocks =
          RegExp(r'^(?:socks4a?|socks5h?)://', caseSensitive: false).hasMatch(raw);
      var s = raw.replaceFirst(RegExp(r'^[a-z0-9+.-]+://', caseSensitive: false), '');
      final at = s.lastIndexOf('@');
      if (at >= 0) s = s.substring(at + 1); // dart:io پروکسیِ دارای رمز نمی‌شناسد
      s = s.replaceFirst(RegExp(r'[/?#].*$'), '').trim();
      final i = s.lastIndexOf(':');
      if (i <= 0) return '';
      final host = s.substring(0, i);
      final port = int.tryParse(s.substring(i + 1)) ?? 0;
      if (port <= 0) return '';
      if (isSocks) {
        await ProxyBridge.ensure('user',
            portOf: () => port,
            host: host.isEmpty ? '127.0.0.1' : host,
            preferred: 10811);
        return ProxyBridge.findProxy('user');
      }
      return 'PROXY $s';
    }
    return '';
  }

  /// بالا آوردن Tor (پل‌های WebTunnel) و پین کردن مسیر آن برای درخواست‌های بعدی.
  /// فقط روی اندروید (libtor.so)؛ بعد از یک شکست ۶۰ ثانیه دوباره تلاش نمی‌شود.
  static Future<bool> startTor({int bootstrapSec = 110}) async {
    if (!Platform.isAndroid) return false;
    if (!(TorEngine.running && TorEngine.socksPort > 0)) {
      if (DateTime.now().millisecondsSinceEpoch - torFailAt < 60000) return false;
      stage.value =
          'مسیر مستقیم بسته است — در حال بالا آوردن Tor (پل‌های WebTunnel)…';
      if (!await TorEngine.start(bootstrapSec: bootstrapSec)) {
        torFailAt = DateTime.now().millisecondsSinceEpoch;
        stage.value = '';
        return false;
      }
    }
    stage.value = 'دریافت از راه Tor…';
    torFailAt = 0;
    pinned = tor;
    directDead = true;
    return true;
  }

  static String upstreamRaw() =>
      Store.upstreamProxyEnabled ? Store.upstreamProxy.trim() : '';
}
