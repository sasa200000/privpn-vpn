import 'dart:async';

import 'api.dart';
import 'cf_config.dart';
import 'store.dart';

/// همگامی خودکار لیست سرورها با کانال Cloudflare.
///
/// اپ ادمین لیست کانفیگها را در فضای KV حساب کاربر منتشر میکند (همان فضایی
/// که ورکر `privpn-configs` میخواند). در اپ کاربر، این سرویس هنگام بالا آمدن
/// و هر ۵ دقیقه:
///  ۱) لیست را از ورکر عمومی میخواند و در `Store.serverConfigs` میریزد
///  ۲) اگر لیست خالی باشد و توکن+فضای ذخیره روی دستگاه موجود است، آخرین
///     لیست محلی (مثلاً کانفیگهایی که خود کاربر از طریق اپ ادمین ساخته) را
///     خودش منتشر میکند تا ور-worker خالی نماند.
///  ۳) اگر لیست خالی است و هیچ منبع محلی هم وجود ندارد، فقط صبر میکند و
///     کانفیگهای محلی/دستی را پاک نمیکند.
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

  /// خواندن (و در صورت امکان انتشار) لیست. کاری را که قبلاً کاربر با زدن
  /// دکمهها انجام میداد، خودش انجام میدهد.
  static Future<void> run() async {
    if (_running) return;
    _running = true;
    try {
      final url = Store.cfConfigUrl;
      if (url.isEmpty) return; // هنوز پشتیبان ساخته نشده

      List<Map<String, dynamic>> rows;
      try {
        rows = await CfConfig.fetchList(url, timeout: 10);
      } catch (_) {
        return; // شبکه بسته است؛ لیست محلی دستنخورده میماند
      }

      if (rows.isEmpty) {
        // لیست خالی: اگر توکن و فضای ذخیره ذخیره شده و لیست محلی دستمان هست،
        // خودمان منتشرش میکنیم (همان کاری که دکمه «انتشار» میکرد).
        final token = Store.cfToken;
        final ns = Store.cfNs;
        final acc = Store.cfAccount;
        final local = Store.serverConfigs;
        if (token.isNotEmpty && ns.isNotEmpty && acc.isNotEmpty && local.isNotEmpty) {
          final out = [
            for (final c in local)
              {
                'id': '${c['id']}',
                'name': '${c['name'] ?? ''}',
                'quota_gb': c['quotaGb'] ?? 0,
                'expires': '${c['expires'] ?? ''}',
                'link': '${c['link'] ?? ''}',
                'protocol': '${c['protocol'] ?? ''}',
                'transport': '${c['transport'] ?? ''}',
                'country': '${c['country'] ?? ''}',
                'code': '${c['code'] ?? ''}',
              },
          ];
          await CfConfig.publish(token, acc, ns, out);
          rows = out;
        } else {
          return; // نه لیست هست و نه منبعی که بخواهد منتشر شود
        }
      }

      // نوشتن لیست در Store (همان کاری که Api.sync میکرد) — بیصدا.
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
      // مقایسه با دفعهٔ قبل تا کش پینگ بیهوده پاک نشود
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
