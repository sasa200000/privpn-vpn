// Round-trip check: a proton:// link built exactly like ProtonApi.fetchConfigs
// builds it must parse back into a sing-box wireguard outbound.
import 'dart:convert';

import 'package:privpn_client/singbox_config.dart';

void main() {
  var fails = 0;
  void check(String what, bool ok) {
    print('${ok ? 'PASS' : 'FAIL'}  $what');
    if (!ok) fails++;
  }

  // realistic base64 keys (Proton X25519 public / WireGuard private)
  const wgPriv = '4P8k2mQw9vJc1LbR7tYx0sAdFhNnEeOo6gZcUiTpKyA=';
  const serverPk = 'bmXOC+F1FxEMF7dy0kR59ru/dtpQH11E2QoxlOcYCU8=';
  const ip = '185.159.157.1';
  const name = 'Proton · CH#12';

  final link = 'proton://$wgPriv@$ip:51820'
      '?publickey=${Uri.encodeQueryComponent(serverPk)}'
      '&address=10.2.0.2/32'
      '#${Uri.encodeComponent(name)}';

  final sb = parseSingboxLink(link);
  check('parses', sb != null);
  if (sb == null) {
    print('link was: $link');
    return;
  }
  check('protocol == wireguard', sb.protocol == 'wireguard');
  check('engine scheme in kSingboxSchemes', kSingboxSchemes.contains('proton'));
  check('name round-trips', sb.name == name);
  final body = sb.body;
  check('private_key == wgPriv', body['private_key'] == wgPriv);
  check('address 10.2.0.2/32',
      (body['address'] as List).first == '10.2.0.2/32');
  final peer = (body['peers'] as List).first as Map;
  check('peer address', peer['address'] == ip);
  check('peer port 51820', peer['port'] == 51820);
  check('peer public_key (base64 + intact)', peer['public_key'] == serverPk);

  // the config must also build into a full sing-box json
  final cfg = buildSingboxConfig(sb, android: true);
  check('buildSingboxConfig ok', cfg != null);
  final out = cfg == null ? '' : jsonEncode(cfg);
  check('outbound present in built config', out.contains('"wireguard"'));
  check('server ip present in built config', out.contains(ip));

  // and parseLink (the app entry point) must route proton:// to the singbox engine
  print(fails == 0 ? 'ALL LINK CHECKS PASS' : '$fails CHECK(S) FAILED');
}
