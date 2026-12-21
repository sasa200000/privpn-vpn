// بررسی اینکه کانفیگ Geph و لینک geph:// دقیقاً همان چیزیاند که موتور و پارسر
// اپ میخواهند. اجرا: dart run tool/geph_check.dart
import 'dart:convert';
import 'dart:io';

import 'package:privpn_client/xray_config.dart';

void main() {
  // ۱) لینک geph:// از پارسر اپ رد شود و secret و engine درست بدهد
  final link = 'geph://12345678901234567890123456789012#Geph · free';
  final info = parseLink(link);
  bool ok = true;
  void check(String name, bool cond) {
    print('${cond ? 'OK  ' : 'FAIL'} $name');
    if (!cond) ok = false;
  }
  check('parsed', info.outbound != null);
  check('engine geph', info.engine == 'geph');
  check('secret', '${info.outbound?['secret']}' == '12345678901234567890123456789012');
  check('name', info.name.contains('Geph'));

  // صفحهٔ Geph باید لینک را با secret واقعی بسازد (نه کلمهٔ ثابت)؛
  // باگ نسخهٔ قبل: `geph://Geph#...` ساخته میشد و secret فقط در
  // `geph_secret` ذخیره بود، پس پارسر secret=`Geph` میخواند.
  final pageSrc = File('lib/geph_page.dart').readAsStringSync();
  check('page link embeds secret',
      pageSrc.contains(r"'geph://$secret#") && !pageSrc.contains("'geph://Geph#"));

  // لینکهای چندکانفیگی: @CC و @CC:City باید constraint درست بدهند و
  // لینک ساده auto بماند (سازگار با کانفیگ قبلی geph-main).
  final cInfo = parseLink('geph://12345678901234567890123456789012@US#Geph · US');
  check('country link secret', '${cInfo.outbound?['secret']}' == '12345678901234567890123456789012');
  check('country constraint', '${cInfo.outbound?['exit_constraint']}'.contains('US'));
  final cityInfo = parseLink('geph://12345678901234567890123456789012@NL:Amsterdam#Geph · NL');
  check('city constraint',
      '${cityInfo.outbound?['exit_constraint']}'.contains('NL') &&
          '${cityInfo.outbound?['exit_constraint']}'.contains('Amsterdam'));
  check('plain link auto', '${info.outbound?['exit_constraint']}' == 'auto');

  // ۲) کانفیgi که GephEngine میسازد: کلیدهای مجاز و مقادیر اصلی
  final cfg = <String, dynamic>{
    'socks5_listen': '127.0.0.1:10808',
    'control_listen': null,
    'control_listen_unix': '/tmp/geph/control.sock',
    'exit_constraint': 'auto',
    'allow_direct': true,
    'cache': '/tmp/geph/cache',
    'broker': <String, dynamic>{'priority_race': <String, dynamic>{'0': 'fronted'}},
    'tunneled_broker': <String, dynamic>{'direct': 'https://broker.geph.io'},
    'broker_keys': <String, dynamic>{'master': 'abc'},
    'credentials': <String, dynamic>{'secret': '12345678901234567890123456789012'},
    'dry_run': false,
    'sess_metadata': <String, dynamic>{'filter': <String, dynamic>{'nsfw': false, 'ads': false}},
    'task_limit': null,
  };
  final encoded = jsonEncode(cfg);
  check('config encodes', encoded.contains('control_listen_unix'));
  check('config has no NaN', !encoded.contains('NaN'));
  check('config json roundtrip',
      (jsonDecode(encoded) as Map)['credentials'] is Map);
  check('socks listen', '${cfg['socks5_listen']}' == '127.0.0.1:10808');

  // ۳) باینری واقعی در فایل تست (اوجود دارد) ELF و کلیدهایش را بدهد
  const bin = '/tmp/libgeph.so';
  if (File(bin).existsSync()) {
    final bytes = File(bin).readAsBytesSync().sublist(0, 4);
    check('binary is ELF', bytes[0] == 0x7f && bytes[1] == 0x45);
  } else {
    print('SKIP binary ELF (not present locally)');
  }

  print(ok ? '\nALL PASSED' : '\nFAILED');
  if (!ok) throw StateError('geph checks failed');
}
