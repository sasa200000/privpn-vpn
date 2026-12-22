import 'dart:convert';

const Set<String> kSingboxSchemes = {'hysteria2', 'hy2', 'hysteria', 'hy', 'tuic', 'wireguard', 'wg', 'warp', 'proton'};
const Set<String> kAmneziaSchemes = {'awg', 'amneziawg'};

String singboxEngineOf(String scheme) {
  final s = scheme.toLowerCase();
  if (kSingboxSchemes.contains(s)) return 'singbox';
  if (kAmneziaSchemes.contains(s)) return 'amneziawg';
  return 'xray';
}

String _d(String s) {
  try {
    return Uri.decodeComponent(s);
  } catch (_) {
    return s;
  }
}

class SingboxLink {
  final String protocol;
  final String transport;
  final String name;
  final bool endpoint;
  final Map<String, dynamic> body;
  final bool amnezia;
  const SingboxLink(this.protocol, this.transport, this.name, this.endpoint, this.body, {this.amnezia = false});

  String get host {
    if (endpoint) {
      final peers = body['peers'];
      if (peers is List && peers.isNotEmpty && peers.first is Map) return '${(peers.first as Map)['address']}';
      return '';
    }
    return '${body['server'] ?? ''}';
  }

  SingboxLink withServerIp(String ip) {
    final b = Map<String, dynamic>.from(body);
    if (endpoint) {
      final peers = [
        for (final p in (b['peers'] as List)) Map<String, dynamic>.from(p as Map),
      ];
      if (peers.isNotEmpty) peers.first['address'] = ip;
      b['peers'] = peers;
    } else {
      b['server'] = ip;
    }
    return SingboxLink(protocol, transport, name, endpoint, b, amnezia: amnezia);
  }
}

final RegExp _re = RegExp(r'^([A-Za-z0-9]+)://(?:([^?#]*)@)?(\[[^\]]+\]|[^:/?#@]+):(\d+(?:[,\-]\d+)*)/?\??([^#]*)#?(.*)$');

List<String> _alpn(String? v, List<String> def) {
  if (v == null || v.isEmpty) return def;
  return v.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
}

bool _truthy(String? v) => v == '1' || (v ?? '').toLowerCase() == 'true';

int _mbps(String? v, int def) {
  if (v == null) return def;
  final m = RegExp(r'\d+').firstMatch(v);
  final n = m == null ? 0 : int.parse(m.group(0)!);
  return n > 0 ? n : def;
}

String _pick(Map<String, String> q, List<String> keys) {
  for (final k in keys) {
    final v = q[k];
    if (v != null && v.isNotEmpty) return v;
  }
  return '';
}

List<String> _portRanges(String spec) {
  final out = <String>[];
  for (final part in spec.split(',')) {
    final t = part.trim();
    if (t.isEmpty) continue;
    out.add(t.contains('-') ? t.replaceFirst('-', ':') : '$t:$t');
  }
  return out;
}

Map<String, dynamic> _tls(Map<String, String> q, String host, List<String> alpn, {bool pinned = false, bool quic = false}) {
  final sni = _pick(q, ['sni', 'peer', 'servername']);
  // روی QUIC فقط h3 معتبر است؛ لینک‌هایی مثل alpn=h2,http/1.1,h3 باعث شکست دست‌دهی می‌شدند.
  var useAlpn = _alpn(q['alpn'], alpn);
  if (quic) useAlpn = useAlpn.contains('h3') || alpn.contains('h3') ? ['h3'] : useAlpn;
  return {
    'enabled': true,
    'server_name': sni.isNotEmpty ? sni : host,
    'insecure': _truthy(q['insecure']) || _truthy(q['allowInsecure']) || _truthy(q['allow_insecure']) || pinned,
    'alpn': useAlpn,
  };
}

SingboxLink? parseSingboxLink(String link) {
  final l = link.trim();
  final m = _re.firstMatch(l);
  if (m == null) return null;
  final scheme = m.group(1)!.toLowerCase();
  final user = _d(m.group(2) ?? '');
  final host = m.group(3)!.replaceAll('[', '').replaceAll(']', '');
  final portSpec = m.group(4)!;
  final port = int.tryParse(RegExp(r'^\d+').firstMatch(portSpec)?.group(0) ?? '') ?? 0;
  if (port <= 0 || port > 65535 || host.isEmpty) return null;
  Map<String, String> q = {};
  try {
    final raw = m.group(5)!;
    if (raw.isNotEmpty) q = Uri.splitQueryString(raw);
  } catch (_) {}
  final name = _d(m.group(6) ?? '');
  final mport = _pick(q, ['mport', 'ports']);
  final ranges = _portRanges(mport.isNotEmpty ? mport : (RegExp(r'[,\-]').hasMatch(portSpec) ? portSpec : ''));

  if (scheme == 'hysteria2' || scheme == 'hy2') {
    if (user.isEmpty) return null;
    final up = _mbps(_pick(q, ['up', 'upmbps', 'up_mbps']), 0);
    final down = _mbps(_pick(q, ['down', 'downmbps', 'down_mbps']), 0);
    final obfs = _pick(q, ['obfs']);
    return SingboxLink('hysteria2', 'quic', name, false, {
      'type': 'hysteria2',
      'tag': 'proxy',
      'server': host,
      'server_port': port,
      if (ranges.isNotEmpty) 'server_ports': ranges,
      if (ranges.isNotEmpty) 'hop_interval': '30s',
      'password': user,
      if (up > 0) 'up_mbps': up,
      if (down > 0) 'down_mbps': down,
      if (obfs.isNotEmpty) 'obfs': {'type': obfs, 'password': _pick(q, ['obfs-password', 'obfs_password'])},
      'tls': _tls(q, host, ['h3'], pinned: _pick(q, ['pinSHA256', 'pinsha256']).isNotEmpty, quic: true),
    });
  }

  if (scheme == 'hysteria' || scheme == 'hy') {
    final auth = _pick(q, ['auth', 'auth_str', 'authstr']).isNotEmpty ? _pick(q, ['auth', 'auth_str', 'authstr']) : user;
    final obfs = _pick(q, ['obfsParam', 'obfs-password', 'obfs']);
    return SingboxLink('hysteria', 'quic', name, false, {
      'type': 'hysteria',
      'tag': 'proxy',
      'server': host,
      'server_port': port,
      if (ranges.isNotEmpty) 'server_ports': ranges,
      'up_mbps': _mbps(_pick(q, ['upmbps', 'up', 'up_mbps']), 50),
      'down_mbps': _mbps(_pick(q, ['downmbps', 'down', 'down_mbps']), 150),
      if (auth.isNotEmpty) 'auth_str': auth,
      if (obfs.isNotEmpty) 'obfs': obfs,
      'tls': _tls(q, host, ['hysteria']),
    });
  }

  if (scheme == 'tuic') {
    final c = user.indexOf(':');
    final uuid = c < 0 ? user : user.substring(0, c);
    final pass = c < 0 ? _pick(q, ['password', 'token']) : user.substring(c + 1);
    if (uuid.isEmpty) return null;
    final zero = _truthy(q['zero_rtt']) || _truthy(q['zero_rtt_handshake']);
    return SingboxLink('tuic', 'quic', name, false, {
      'type': 'tuic',
      'tag': 'proxy',
      'server': host,
      'server_port': port,
      'uuid': uuid,
      'password': pass,
      'congestion_control': _pick(q, ['congestion_control', 'congestion']).isNotEmpty ? _pick(q, ['congestion_control', 'congestion']) : 'bbr',
      'udp_relay_mode': _pick(q, ['udp_relay_mode', 'udp-relay-mode']).isNotEmpty ? _pick(q, ['udp_relay_mode', 'udp-relay-mode']) : 'native',
      if (zero) 'zero_rtt_handshake': true,
      'heartbeat': '10s',
      'tls': _tls(q, host, ['h3'], quic: true),
    });
  }

  if (scheme == 'wireguard' || scheme == 'wg' || scheme == 'awg' || scheme == 'amneziawg' || scheme == 'warp' || scheme == 'proton') {
    final isWarp = scheme == 'warp';
    // کلید خصوصی/عمومی ممکن است base64Url باشد (- و _ به‌جای + و /)؛
    // sing-box فقط استاندارد را قبول می‌کند. هر دو را نرمال کن.
    String stdB64(String s) => s.replaceAll(' ', '+').replaceAll('-', '+').replaceAll('_', '/');
    final priv = stdB64(user);
    var pub = stdB64(_pick(q, ['publickey', 'public_key', 'peer_public_key', 'pbk']));
    // WARP: کلید عمومی پیر پیش‌فرض کلودفلر و پورت 2408 اگر در لینک نیامده باشد
    if (pub.isEmpty && isWarp) pub = 'bmXOC+F1FxEMF7dy0kR59ru/dtpQH11E2QoxlOcYCU8=';
    if (priv.isEmpty || pub.isEmpty) return null;
    final warpPort = isWarp && port == 0 ? 2408 : port;
    final addr = [q['address'] ?? q['ip'] ?? (isWarp ? '172.16.0.2/32' : '10.0.0.2/32'), if ((q['address6'] ?? '').isNotEmpty) q['address6']!]
        .join(',')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .map((e) => e.contains('/') ? e : (e.contains(':') ? '$e/128' : '$e/32'))
        .toList();
    // پشتهٔ endpoint در sing-box (gvisor) برای bind شدن به یک آدرس محلی IPv6
    // هم نیاز دارد؛ وقتی فقط IPv4 داریم و allowed_ips شامل ::/0 است، اتصال
    // با خطای `ep.Bind(...) = bad local address | missing IPv6 local` رد
    // می‌شود و همهٔ کانفیگ‌های WireGuard/Proton/WARP پینگ‌شان -1 می‌شود
    // (روی همین شبکه با کانفیگ واقعی WARP بازتولید و با افزودن یک ULA
    // اصلاح شد). آدرس ULA فقط به‌عنوان آدرس محلی استفاده می‌شود و
    // ترافیک را عوض نمی‌کند.
    if (!addr.any((e) => e.contains(':'))) addr.add('fd00:59:9e::1/128');
    final reserved = (q['reserved'] ?? '').split(',').map((e) => int.tryParse(e.trim())).whereType<int>().toList();
    final amn = <String, dynamic>{};
    for (final k in ['jc', 'jmin', 'jmax', 's1', 's2', 'h1', 'h2', 'h3', 'h4']) {
      final v = q[k] ?? q[k.toUpperCase()];
      if (v != null && v.isNotEmpty) amn[k] = int.tryParse(v) ?? v;
    }
    final isAmnezia = scheme == 'awg' || scheme == 'amneziawg' || amn.isNotEmpty;
    final psk = stdB64(_pick(q, ['presharedkey', 'pre_shared_key', 'psk']));
    final keep = int.tryParse(_pick(q, ['keepalive', 'persistent_keepalive'])) ?? 0;
    return SingboxLink(isAmnezia ? 'amneziawg' : 'wireguard', 'udp', name, true, {
      'type': 'wireguard',
      'tag': 'proxy',
      'address': addr,
      'private_key': priv,
      'mtu': int.tryParse(q['mtu'] ?? '') ?? 1420,
      'peers': [
        {
          'address': host,
          'port': warpPort,
          'public_key': pub,
          if (psk.isNotEmpty) 'pre_shared_key': psk,
          'allowed_ips': ['0.0.0.0/0', '::/0'],
          if (keep > 0) 'persistent_keepalive_interval': keep,
          if (reserved.length == 3) 'reserved': reserved,
        }
      ],
      if (isAmnezia && amn.isNotEmpty) '_amnezia': amn,
    }, amnezia: isAmnezia);
  }
  return null;
}

Map<String, dynamic>? buildSingboxConfig(SingboxLink l, {int httpPort = 10809, int socksPort = 10808, String template = '', bool android = false}) {
  final body = Map<String, dynamic>.from(l.body)..remove('_amnezia');
  if (template.trim().isNotEmpty) {
    try {
      final t = template
          .replaceAll('{{PORT}}', '$httpPort')
          .replaceAll('{{SOCKS_PORT}}', '$socksPort')
          .replaceAll('"{{OUTBOUND}}"', jsonEncode(body));
      return (jsonDecode(t) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }
  return {
    'log': {'level': 'error', 'timestamp': true},
    'inbounds': [
      {'type': 'mixed', 'tag': 'mixed-in', 'listen': '127.0.0.1', 'listen_port': httpPort},
      if (socksPort != httpPort) {'type': 'socks', 'tag': 'socks-in', 'listen': '127.0.0.1', 'listen_port': socksPort},
    ],
    // اندروید resolv.conf ندارد؛ بدون این بلوک sing-box به [::1]:53 می‌زند و
    // (connection refused) همهٔ پینگ‌ها و اتصال‌ها Timeout می‌شوند — با لاگ
    // دستگاه: «dns: lookup failed for cp.cloudflare.com … [::1]:53».
    // فرمت اجباری sing-box ≥۱.۱۲ (رشتهٔ ساده حذف شده) و `detour` لازم است
    // تا کوئری از داخل خودِ تونل رد شود (همان حالت «safe» مسیر Xray).
    if (android)
      'dns': {
        'servers': [
          {'type': 'udp', 'tag': 'dns-tunnel', 'server': '1.1.1.1', 'detour': 'proxy'},
          {'type': 'udp', 'tag': 'dns-direct', 'server': '1.1.1.1'},
          {'type': 'udp', 'tag': 'dns-direct2', 'server': '8.8.8.8'},
        ],
        'final': 'dns-tunnel',
      },
    if (!l.endpoint) 'outbounds': [body, {'type': 'direct', 'tag': 'direct'}] else 'outbounds': [{'type': 'direct', 'tag': 'direct'}],
    if (l.endpoint) 'endpoints': [body],
    'route': {
      'final': 'proxy',
      if (android) 'default_domain_resolver': 'dns-direct',
      if (!android) 'auto_detect_interface': true,
    },
  };
}
