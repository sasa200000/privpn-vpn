// بررسی سلامت کانفیگ‌های تولیدشده توسط همان کد اپ (بدون نیاز به Flutter).
// اجرا: dart run tool/ping_config_check.dart
// بعد:  sing-box check -c out/pingcfg/<name>.json
//       sing-box run  -c out/pingcfg/<name>.json   ← باید پورت باز شود
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../lib/singbox_config.dart';

/// کلید ۳۲ بایتی معتبر (base64) — کلیدهای واقعی هم همین شکل‌اند.
String key(Random r) {
  final b = List<int>.generate(32, (_) => r.nextInt(256));
  return base64.encode(b);
}

void main() {
  final r = Random.secure();
  final k = key(r);
  final links = <String, String>{
    'wireguard_windscribe': 'wireguard://$k@atl-156-wg.whiskergalaxy.com:443'
        '?publickey=${Uri.encodeQueryComponent(key(r))}'
        '&presharedkey=${Uri.encodeQueryComponent(key(r))}'
        '&address=${Uri.encodeQueryComponent('10.255.255.6/32')}'
        '#${Uri.encodeComponent('Windscribe · US-C · Atlanta')}',
    'proton': 'proton://$k@185.159.157.1:51820'
        '?publickey=${Uri.encodeQueryComponent(key(r))}'
        '&address=${Uri.encodeQueryComponent('10.2.0.2/32')}'
        '#${Uri.encodeComponent('Proton · US')}',
    'warp': 'warp://$k@engage.cloudflareclient.com:2408#WARP',
    'hy2': 'hy2://cGFzc3dvcmQxMjM@192.0.2.10:443?sni=example.com&insecure=1#Hysteria2-Test',
  };

  final dir = Directory('out/pingcfg')..createSync(recursive: true);
  links.forEach((name, link) {
    final sb = parseSingboxLink(link);
    if (sb == null) {
      print('$name: PARSE FAILED');
      return;
    }
    final conf = buildSingboxConfig(sb,
        httpPort: 18080, socksPort: 18080, android: false);
    if (conf == null) {
      print('$name: BUILD FAILED');
      return;
    }
    final f = File('${dir.path}/$name.json');
    f.writeAsStringSync(jsonEncode(conf));
    print('$name: OK type=${sb.protocol} endpoint=${sb.endpoint} '
        'block=${conf.containsKey('endpoints') ? 'endpoints' : 'outbounds'}');
  });

  // نسخهٔ اندرویدی (با بلوک DNS) هم ساخته شود تا با همان قالب بررسی شود.
  final sb = parseSingboxLink(links['warp']!);
  if (sb != null) {
    final conf = buildSingboxConfig(sb,
        httpPort: 18080, socksPort: 18080, android: true);
    if (conf != null) {
      File('${dir.path}/warp_android.json').writeAsStringSync(jsonEncode(conf));
      print('warp_android: OK');
    }
  }
}
