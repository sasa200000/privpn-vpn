// ساختِ دقیقِ همان کانفیگی که اپ برای پینگ/اتصال می‌سازد و چک کردنِ آن با
// خودِ sing-box (نسخه‌ای که CI داخل APK می‌گذارد). بدون این تست، فهمیدنِ
// «چرا پینگ Proton Timeout می‌شود» فقط حدس است.
//
//   dart run tool/singbox_config_check.dart
//   sing-box check -c /tmp/privpn_sb_proton.json
import 'dart:convert';
import 'dart:io';

import 'package:privpn_client/singbox_config.dart';

void main() {
  const priv = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
  const peer = 'pASG4FD9LwOfJukT/wYbUF10gD6v8DVuv5hrNbiOnHQ=';

  final cases = <String, String>{
    'proton': 'proton://$priv@185.107.56.11:51820'
        '?publickey=${Uri.encodeQueryComponent(peer)}'
        '&address=10.2.0.2/32'
        '#${Uri.encodeComponent('Proton · NL-PRO#1')}',
    'wireguard': 'wireguard://$priv@185.107.56.11:443'
        '?publickey=${Uri.encodeQueryComponent(peer)}'
        '&address=10.4.0.5/32'
        '#${Uri.encodeComponent('WS · US')}',
    'hy2': 'hysteria2://password@203.0.113.10:443?insecure=1#'
        '${Uri.encodeComponent('hy2 test')}',
  };

  for (final e in cases.entries) {
    final l = parseSingboxLink(e.value);
    if (l == null) {
      print('FAIL ${e.key}: link did not parse');
      continue;
    }
    final conf = buildSingboxConfig(l,
        httpPort: 18080,
        socksPort: 18081,
        android: true,
        template: '');
    if (conf == null) {
      print('FAIL ${e.key}: config is null');
      continue;
    }
    final f = File('/tmp/privpn_sb_${e.key}.json');
    f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(conf));
    print('WROTE ${e.key} -> ${f.path}  '
        '(endpoint=${l.endpoint}, outbounds=${(conf['outbounds'] as List?)?.length}, '
        'endpoints=${(conf['endpoints'] as List?)?.length}, '
        'final=${(conf['route'] as Map)['final']}, '
        'dns=${conf.containsKey('dns')})');
  }
}
