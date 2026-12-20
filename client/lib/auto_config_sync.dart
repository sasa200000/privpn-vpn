import 'dart:async';

import 'api.dart';
import 'cf_config.dart';
import 'store.dart';

/// گرفتن خودکار لیست سرورها بدون توکن و بدون دخالت کاربر.
///
/// جریان:
///  ۱) اگر آدرس ورکر کلودفلر ذخیره است، لیست را از همان ورکر عمومی میخواند.
///  ۲) اگر لیست خالی است یا آدرسی ذخیره نشده، از Supabase (پشتیبان دوم)
///     میخواند.
///  ۳) بعد از لاگین موفق پروتون/وینداسکراب هم دوباره چک میکند تا کانفیگهای
///     مربوط به اکانت تازه واردشده فوراً ظاهر شوند.
///
/// توکن و پنل کلودفلر حذف شد؛ همه چیز با لاگین و منبع عمومی کار میکند.
class AutoConfigSync {
  AutoConfigSync._();

  static bool _running = false;
  static bool _started = false;

  /// فراخوانی یک بار در ابتدای اپ (بعد از Store.init).
  static void start() {
    if (_started) return;
    _started = true;
    unawaited(run());
    Timer.periodic(const Duration(minutes: 5), (_) => unawaited(run()));
  }

  /// خواندن لیست (ورکر → Supabase). خطاها یا لیست خالیbra
  /// چیزی را پاک نمیکنند.
  static Future<void> run() async {
    if (_running) return;
    _running = true;
    try {
      List<Map<String, dynamic>> rows = const <Map<String, dynamic>>[];
      final url = Store.cfConfigUrl;
      if (url.isNotEmpty) {
        try {
          rows = await CfConfig.fetchList(url, timeout: 10);
        } catch (_) {
          // شبکه بسته یا ورکر inactive → منبع بعدی
        }
      }
      if (rows.isEmpty) {
        // Supabase (منبع دوم) — دقیقاً همان خواندنی که Api.sync انجام میدهد
        try {
          rows = await Api.fetchPublicConfigs();
        } catch (_) {}
      }
      if (rows.isEmpty) return;

      final clean = rows
          .where((r) => '${r['id']}'.isNotEmpty && '${r['link']}'.trim().isNotEmpty)
          .map((r) => <String, dynamic>{
                'id': '${r['id']}',
                'name': '${r['name'] ?? ''}',
                'quotaGb': r['quota_gb'] ?? 0,
                'expires': '${r['expires'] ?? ''}',
                'link': '${r['link']}',
                'protocol': '${r['protocol'] ?? ''}',
                'transport': '${r['transport'] ?? ''}',
                'country': '${r['country'] ?? ''}',
                'code': '${r['code'] ?? ''}',
              })
          .where((e) => !'${e['id']}'.startsWith('default-'))
          .toList();
      if (clean.isEmpty) return;
      final sig = clean.map((e) => '${e['id']}:${e['link']}').join('|');
      if (sig == _lastSig) return;
      _lastSig = sig;
      await Store.setConfigs(clean);
      unawaited(Api.pollConfigs());
    } catch (_) {
      // همگامی پیشزمینه نباید اپ را مختل کند
    } finally {
      _running = false;
    }
  }

  static String _lastSig = '';
}
