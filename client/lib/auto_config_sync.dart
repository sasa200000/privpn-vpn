import 'dart:async';

import 'api.dart';
import 'store.dart';

/// گرفتن خودکار لیست سرورها بدون توکن و بدون دخالت کاربر.
///
/// جریان:
///  ۱) لیست از Api.fetchPublicConfigs میآید که هم ورکر کلودفلر و هم Supabase
///     را میخواند و با هم ادغام میکند (پس لیست کهنهٔ ورکر کانفیگ تازهٔ ادمین
///     را پنهان نمیکند).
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

  /// خواندن لیست (ورکر → Supabase، هر دو با هم ادغام می‌شوند). خطاها یا لیست
  /// خالی چیزی را پاک نمیکنند.
  static Future<void> run() async {
    if (_running) return;
    _running = true;
    try {
      List<Map<String, dynamic>> rows = const <Map<String, dynamic>>[];
      // منبع واحد: خودِ Api لیست Cloudflare و Supabase را با هم ادغام میکند.
      // (قبلاً اینجا فقط CF خوانده میشد و چون دکمهٔ انتشار حذف شده بود،
      //  کانفیگ‌های تازهٔ ادمین هرگز به اپ نمی‌رسید.)
      try {
        rows = await Api.fetchPublicConfigs();
      } catch (_) {
        // هر دو منبع در دسترس نیستند؛ کانفیگ‌های قبلی دست‌نخورده می‌مانند
      }
      if (rows.isEmpty) return;

      final clean = rows
          .where((r) => '${r['id']}'.isNotEmpty && '${r['link']}'.trim().isNotEmpty)
          .map((r) => <String, dynamic>{
                'id': '${r['id']}',
                'name': '${r['name'] ?? ''}',
                // Api._cfg کلید «quotaGb» میدهد؛ حالت خام ورکر «quota_gb» دارد
                'quotaGb': r['quotaGb'] ?? r['quota_gb'] ?? 0,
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
