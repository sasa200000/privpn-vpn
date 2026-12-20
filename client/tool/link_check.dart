// بررسی اینکه لینک‌هایی که موتورهای Proton و Windscribe می‌سازند واقعاً
// از پارسرِ خودِ اپ رد می‌شوند و خروجی sing-box درست می‌دهند.
//
//   dart run tool/link_check.dart
import 'package:privpn_client/singbox_config.dart';

int failures = 0;

void check(String label, bool ok, String detail) {
  print('${ok ? "OK  " : "FAIL"} $label — $detail');
  if (!ok) failures++;
}

void main() {
  // ۱) لینک Windscribe دقیقاً همان‌طور که fetchConfigs می‌سازد
  const priv = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
  const peer = 'pASG4FD9LwOfJukT/wYbUF10gD6v8DVuv5hrNbiOnHQ=';
  const psk = 'ePresharedKeyBase64ValueWith43CharsPaddingGoesHere=';
  final wsLink = 'wireguard://$priv@atl-156-wg.whiskergalaxy.com:443'
      '?publickey=${Uri.encodeQueryComponent(peer)}'
      '&presharedkey=${Uri.encodeQueryComponent(psk)}'
      '&address=${Uri.encodeQueryComponent('10.4.0.5/32')}'
      '#${Uri.encodeComponent('Windscribe · US · Atlanta Ranch')}';

  final ws = parseSingboxLink(wsLink);
  check('windscribe parses', ws != null, ws == null ? 'null' : ws.protocol);
  if (ws != null) {
    check('windscribe protocol', ws.protocol == 'wireguard', ws.protocol);
    check('windscribe transport', ws.transport == 'udp', ws.transport);
    check('windscribe private key', ws.body['private_key'] == priv,
        '${ws.body['private_key']}');
    check('windscribe address', '${ws.body['address']}' == '[10.4.0.5/32]',
        '${ws.body['address']}');
    final peers = ws.body['peers'];
    final p0 = (peers is List && peers.isNotEmpty && peers.first is Map)
        ? peers.first as Map
        : null;
    check('windscribe peer host',
        p0 != null && p0['address'] == 'atl-156-wg.whiskergalaxy.com',
        '${p0?['address']}');
    check('windscribe peer port', p0 != null && p0['port'] == 443,
        '${p0?['port']}');
    check('windscribe peer pubkey', p0 != null && p0['public_key'] == peer,
        '${p0?['public_key']}');
    check('windscribe psk', p0 != null && p0['pre_shared_key'] == psk,
        '${p0?['pre_shared_key']}');
    check('windscribe allowed ips',
        '${p0?['allowed_ips']}' == '[0.0.0.0/0, ::/0]', '${p0?['allowed_ips']}');
    check('windscribe name', ws.name.contains('Atlanta'), ws.name);
    check('windscribe engine', singboxEngineOf(ws.protocol) == 'singbox',
        singboxEngineOf(ws.protocol));
  }

  // ۲) لینک Proton (همان قالبی که proton_api می‌سازد)
  final protonLink = 'proton://$priv@185.107.56.11:51820'
      '?publickey=${Uri.encodeQueryComponent(peer)}'
      '&address=10.2.0.2/32'
      '#${Uri.encodeComponent('Proton · NL-PRO#1')}';
  final pr = parseSingboxLink(protonLink);
  check('proton parses', pr != null, pr == null ? 'null' : pr.protocol);
  if (pr != null) {
    final p0 = (pr.body['peers'] is List && (pr.body['peers'] as List).isNotEmpty)
        ? (pr.body['peers'] as List).first as Map
        : null;
    check('proton port', p0 != null && p0['port'] == 51820, '${p0?['port']}');
    check('proton address', '${pr.body['address']}' == '[10.2.0.2/32]',
        '${pr.body['address']}');
    check('proton engine', singboxEngineOf(pr.protocol) == 'singbox',
        singboxEngineOf(pr.protocol));
  }

  // ۳) پارسر لینک‌های نامعتبر را رد می‌کند؟
  check('rejects garbage', parseSingboxLink('not-a-link') == null, 'null');

  print(failures == 0 ? '\nALL PASSED' : '\n$failures FAILED');
  if (failures > 0) throw StateError('$failures checks failed');
}
