import 'dart:convert';

// beta51: تبدیل فایل/متن کانفیگ (Hysteria yaml/json، WireGuard conf، JSON سینگ‌باکس/ایکس‌ری، base64، چند لینک)
// به لینک‌های استاندارد؛ همان منطق اپ کاربر.

final RegExp _linkRe = RegExp(
  r'''(?<![A-Za-z0-9])(?:vless|vmess|trojan|ss|hysteria2|hy2|hysteria|hy|tuic|wireguard|wg|awg|amneziawg)://[^\s"'<>]+''',
  caseSensitive: false,
);

String _s(dynamic v) => v == null ? '' : '$v'.trim();

Map<String, dynamic> _m(dynamic v) => v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};

List<dynamic> _l(dynamic v) => v is List ? v : const [];

String _mk(String scheme, String user, String host, int port, Map<String, String> q, String name) {
  final clean = <String, String>{for (final e in q.entries) if (e.value.isNotEmpty) e.key: e.value};
  return Uri(
    scheme: scheme,
    userInfo: user.isEmpty ? null : user,
    host: host,
    port: port,
    queryParameters: clean.isEmpty ? null : clean,
    fragment: name.isEmpty ? null : name,
  ).toString();
}

String _b64e(String s) => base64.encode(utf8.encode(s)).replaceAll('=', '');

List<String> extractLinks(String text) {
  final seen = <String>{};
  final out = <String>[];
  for (final m in _linkRe.allMatches(text)) {
    var l = m.group(0)!.trim();
    while (l.endsWith(',') || l.endsWith(';') || l.endsWith(')') || l.endsWith('\\')) {
      l = l.substring(0, l.length - 1);
    }
    if (seen.add(l)) out.add(l);
  }
  return out;
}

Map<String, dynamic> _miniYaml(String text) {
  final root = <String, dynamic>{};
  final stack = <MapEntry<int, Map<String, dynamic>>>[MapEntry(-1, root)];
  for (var raw in const LineSplitter().convert(text)) {
    final hash = raw.indexOf(' #');
    if (hash >= 0) raw = raw.substring(0, hash);
    if (raw.trim().isEmpty || raw.trimLeft().startsWith('#')) continue;
    final indent = raw.length - raw.trimLeft().length;
    final line = raw.trim();
    final c = line.indexOf(':');
    if (c <= 0) continue;
    final key = line.substring(0, c).trim();
    var val = line.substring(c + 1).trim();
    while (stack.length > 1 && stack.last.key >= indent) {
      stack.removeLast();
    }
    final parent = stack.last.value;
    if (val.isEmpty) {
      final child = <String, dynamic>{};
      parent[key] = child;
      stack.add(MapEntry(indent, child));
    } else {
      if ((val.startsWith('"') && val.endsWith('"') && val.length >= 2) || (val.startsWith("'") && val.endsWith("'") && val.length >= 2)) {
        val = val.substring(1, val.length - 1);
      }
      parent[key] = val;
    }
  }
  return root;
}

bool _isTrue(dynamic v) => v == true || '$v'.toLowerCase() == 'true' || '$v' == '1';

String? _hostPort(String server, void Function(String host, String ports) cb) {
  var t = server.trim();
  if (t.isEmpty) return null;
  String host;
  String ports;
  if (t.startsWith('[')) {
    final e = t.indexOf(']');
    if (e < 0) return null;
    host = t.substring(1, e);
    ports = t.substring(e + 1).replaceFirst(':', '');
  } else {
    final c = t.lastIndexOf(':');
    if (c < 0) return null;
    host = t.substring(0, c);
    ports = t.substring(c + 1);
  }
  if (host.isEmpty || ports.isEmpty) return null;
  cb(host, ports);
  return host;
}

String? _hy2FromNative(Map<String, dynamic> j, String name) {
  String? out;
  final server = _s(j['server']);
  final auth = _s(j['auth']).isNotEmpty ? _s(j['auth']) : _s(j['password']);
  if (server.isEmpty || auth.isEmpty) return null;
  _hostPort(server, (host, ports) {
    final first = int.tryParse(RegExp(r'^\d+').firstMatch(ports)?.group(0) ?? '') ?? 443;
    final tls = _m(j['tls']);
    final obfs = _m(j['obfs']);
    final bw = _m(j['bandwidth']);
    final hop = RegExp(r'[,\-]').hasMatch(ports);
    out = _mk('hysteria2', auth, host, first, {
      'sni': _s(tls['sni']).isNotEmpty ? _s(tls['sni']) : _s(tls['server_name']),
      'insecure': _isTrue(tls['insecure']) ? '1' : '',
      'obfs': _s(obfs['type']),
      'obfs-password': _s(_m(obfs['salamander'])['password']).isNotEmpty ? _s(_m(obfs['salamander'])['password']) : _s(obfs['password']),
      'mport': hop ? ports : '',
      'up': _s(bw['up']),
      'down': _s(bw['down']),
    }, name);
  });
  return out;
}

String? _hy1FromNative(Map<String, dynamic> j, String name) {
  String? out;
  final server = _s(j['server']);
  if (server.isEmpty) return null;
  _hostPort(server, (host, ports) {
    final first = int.tryParse(RegExp(r'^\d+').firstMatch(ports)?.group(0) ?? '') ?? 443;
    out = _mk('hysteria', '', host, first, {
      'auth': _s(j['auth_str']).isNotEmpty ? _s(j['auth_str']) : _s(j['auth']),
      'peer': _s(j['server_name']).isNotEmpty ? _s(j['server_name']) : _s(j['sni']),
      'insecure': _isTrue(j['insecure']) ? '1' : '',
      'upmbps': _s(j['up_mbps']).isNotEmpty ? _s(j['up_mbps']) : _s(j['up']),
      'downmbps': _s(j['down_mbps']).isNotEmpty ? _s(j['down_mbps']) : _s(j['down']),
      'obfsParam': _s(j['obfs']),
      'alpn': _s(j['alpn']),
    }, name);
  });
  return out;
}

String? wireguardConfToLink(String conf, {String name = ''}) {
  final iface = <String, String>{};
  final peer = <String, String>{};
  Map<String, String>? cur;
  for (final raw in const LineSplitter().convert(conf)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) continue;
    final low = line.toLowerCase();
    if (low == '[interface]') {
      cur = iface;
      continue;
    }
    if (low == '[peer]') {
      cur = peer;
      continue;
    }
    final e = line.indexOf('=');
    if (e <= 0 || cur == null) continue;
    cur[line.substring(0, e).trim().toLowerCase()] = line.substring(e + 1).trim();
  }
  final priv = iface['privatekey'] ?? '';
  final pub = peer['publickey'] ?? '';
  final ep = peer['endpoint'] ?? '';
  if (priv.isEmpty || pub.isEmpty || ep.isEmpty) return null;
  String? out;
  _hostPort(ep, (host, ports) {
    final port = int.tryParse(RegExp(r'^\d+').firstMatch(ports)?.group(0) ?? '') ?? 51820;
    final amn = iface.containsKey('jc');
    out = _mk(amn ? 'awg' : 'wireguard', priv, host, port, {
      'publickey': pub,
      'address': (iface['address'] ?? '').replaceAll(' ', ''),
      'mtu': iface['mtu'] ?? '',
      'presharedkey': peer['presharedkey'] ?? '',
      'keepalive': peer['persistentkeepalive'] ?? '',
      'reserved': (iface['reserved'] ?? peer['reserved'] ?? '').replaceAll(' ', ''),
      if (amn) ...{
        for (final k in ['jc', 'jmin', 'jmax', 's1', 's2', 'h1', 'h2', 'h3', 'h4']) k: iface[k] ?? '',
      },
    }, name);
  });
  return out;
}

String? _singOutboundToLink(Map<String, dynamic> o, {Map<String, dynamic>? wgEndpoint}) {
  final type = _s(o['type']).toLowerCase();
  final tag = _s(o['tag']);
  final name = tag == 'proxy' ? '' : tag;
  final host = _s(o['server']);
  final port = int.tryParse(_s(o['server_port'])) ?? 0;
  final tls = _m(o['tls']);
  final sni = _s(tls['server_name']);
  final insecure = _isTrue(tls['insecure']) ? '1' : '';
  final alpn = _l(tls['alpn']).map((e) => '$e').join(',');
  if (type == 'hysteria2' && host.isNotEmpty && port > 0) {
    final obfs = _m(o['obfs']);
    final ports = _l(o['server_ports']).map((e) => '$e'.replaceFirst(':', '-')).join(',');
    return _mk('hysteria2', _s(o['password']), host, port, {
      'sni': sni,
      'insecure': insecure,
      'alpn': alpn,
      'obfs': _s(obfs['type']),
      'obfs-password': _s(obfs['password']),
      'mport': ports,
      'up': _s(o['up_mbps']),
      'down': _s(o['down_mbps']),
    }, name);
  }
  if (type == 'hysteria' && host.isNotEmpty && port > 0) {
    return _mk('hysteria', '', host, port, {
      'auth': _s(o['auth_str']),
      'peer': sni,
      'insecure': insecure,
      'alpn': alpn,
      'upmbps': _s(o['up_mbps']),
      'downmbps': _s(o['down_mbps']),
      'obfsParam': _s(o['obfs']),
    }, name);
  }
  if (type == 'tuic' && host.isNotEmpty && port > 0) {
    return _mk('tuic', '${_s(o['uuid'])}:${_s(o['password'])}', host, port, {
      'sni': sni,
      'insecure': insecure,
      'alpn': alpn,
      'congestion_control': _s(o['congestion_control']),
      'udp_relay_mode': _s(o['udp_relay_mode']),
    }, name);
  }
  if (type == 'wireguard') {
    final peers = _l(o['peers']);
    if (peers.isNotEmpty) {
      final p = _m(peers.first);
      final addr = _l(o['address']).map((e) => '$e').join(',');
      final res = _l(p['reserved']).map((e) => '$e').join(',');
      final ph = _s(p['address']);
      final pp = int.tryParse(_s(p['port'])) ?? 0;
      if (ph.isEmpty || pp <= 0) return null;
      return _mk('wireguard', _s(o['private_key']), ph, pp, {
        'publickey': _s(p['public_key']),
        'address': addr,
        'mtu': _s(o['mtu']),
        'presharedkey': _s(p['pre_shared_key']),
        'reserved': res,
      }, name);
    }
    if (host.isNotEmpty && port > 0) {
      return _mk('wireguard', _s(o['private_key']), host, port, {
        'publickey': _s(o['peer_public_key']),
        'address': _l(o['local_address']).map((e) => '$e').join(','),
        'mtu': _s(o['mtu']),
        'presharedkey': _s(o['pre_shared_key']),
        'reserved': _l(o['reserved']).map((e) => '$e').join(','),
      }, name);
    }
  }
  if ((type == 'vless' || type == 'trojan' || type == 'vmess' || type == 'shadowsocks') && host.isNotEmpty && port > 0) {
    final tr = _m(o['transport']);
    final reality = _m(tls['reality']);
    final net = _s(tr['type']).isEmpty ? 'tcp' : _s(tr['type']);
    final hdr = _s(_m(tr['headers'])['Host']).isNotEmpty ? _s(_m(tr['headers'])['Host']) : _s(tr['host']);
    final security = _isTrue(reality['enabled']) ? 'reality' : (_isTrue(tls['enabled']) ? 'tls' : 'none');
    final q = <String, String>{
      'type': net,
      'security': security,
      'sni': sni,
      'fp': _s(_m(tls['utls'])['fingerprint']),
      'alpn': alpn,
      'insecure': insecure,
      'path': _s(tr['path']),
      'host': hdr,
      'serviceName': _s(tr['service_name']),
      'pbk': _s(reality['public_key']),
      'sid': _s(reality['short_id']),
      'flow': _s(o['flow']),
    };
    if (type == 'vless') return _mk('vless', _s(o['uuid']), host, port, {...q, 'encryption': 'none'}, name);
    if (type == 'trojan') return _mk('trojan', _s(o['password']), host, port, q, name);
    if (type == 'shadowsocks') {
      return 'ss://${_b64e('${_s(o['method'])}:${_s(o['password'])}')}@$host:$port${name.isEmpty ? '' : '#${Uri.encodeComponent(name)}'}';
    }
    if (type == 'vmess') {
      final j = {
        'v': '2',
        'ps': name,
        'add': host,
        'port': port,
        'id': _s(o['uuid']),
        'aid': int.tryParse(_s(o['alter_id'])) ?? 0,
        'scy': _s(o['security']).isEmpty ? 'auto' : _s(o['security']),
        'net': net,
        'type': 'none',
        'host': hdr,
        'path': _s(tr['path']),
        'tls': security == 'tls' ? 'tls' : '',
        'sni': sni,
      };
      return 'vmess://${base64.encode(utf8.encode(jsonEncode(j)))}';
    }
  }
  return null;
}

String? _xrayOutboundToLink(Map<String, dynamic> o) {
  final proto = _s(o['protocol']).toLowerCase();
  final tag = _s(o['tag']);
  final name = tag == 'proxy' || tag == 'direct' || tag == 'block' ? '' : tag;
  final st = _m(o['streamSettings']);
  final settings = _m(o['settings']);
  final net = _s(st['network']).isEmpty ? 'tcp' : _s(st['network']);
  final sec = _s(st['security']).isEmpty ? 'none' : _s(st['security']);
  final tls = _m(st['tlsSettings']);
  final rl = _m(st['realitySettings']);
  final ws = _m(st['wsSettings']);
  final grpc = _m(st['grpcSettings']);
  final xh = _m(st['xhttpSettings']);
  final hu = _m(st['httpupgradeSettings']);
  final q = <String, String>{
    'type': net,
    'security': sec,
    'sni': _s(sec == 'reality' ? rl['serverName'] : tls['serverName']),
    'fp': _s(sec == 'reality' ? rl['fingerprint'] : tls['fingerprint']),
    'alpn': _l(tls['alpn']).map((e) => '$e').join(','),
    'insecure': _isTrue(tls['allowInsecure']) ? '1' : '',
    'pbk': _s(rl['publicKey']),
    'sid': _s(rl['shortId']),
    'path': _s(ws['path']).isNotEmpty ? _s(ws['path']) : (_s(xh['path']).isNotEmpty ? _s(xh['path']) : _s(hu['path'])),
    'host': _s(_m(ws['headers'])['Host']).isNotEmpty ? _s(_m(ws['headers'])['Host']) : (_s(xh['host']).isNotEmpty ? _s(xh['host']) : _s(hu['host'])),
    'serviceName': _s(grpc['serviceName']),
    'mode': _s(xh['mode']),
  };
  if (proto == 'vless' || proto == 'vmess') {
    final vn = _l(settings['vnext']);
    if (vn.isEmpty) return null;
    final v = _m(vn.first);
    final u = _l(v['users']).isEmpty ? <String, dynamic>{} : _m(_l(v['users']).first);
    final host = _s(v['address']);
    final port = int.tryParse(_s(v['port'])) ?? 0;
    if (host.isEmpty || port <= 0) return null;
    if (proto == 'vless') {
      return _mk('vless', _s(u['id']), host, port, {...q, 'flow': _s(u['flow']), 'encryption': _s(u['encryption']).isEmpty ? 'none' : _s(u['encryption'])}, name);
    }
    final j = {
      'v': '2',
      'ps': name,
      'add': host,
      'port': port,
      'id': _s(u['id']),
      'aid': int.tryParse(_s(u['alterId'])) ?? 0,
      'scy': _s(u['security']).isEmpty ? 'auto' : _s(u['security']),
      'net': net,
      'type': 'none',
      'host': q['host'],
      'path': q['path'],
      'tls': sec == 'tls' ? 'tls' : '',
      'sni': q['sni'],
    };
    return 'vmess://${base64.encode(utf8.encode(jsonEncode(j)))}';
  }
  if (proto == 'trojan' || proto == 'shadowsocks') {
    final sv = _l(settings['servers']);
    if (sv.isEmpty) return null;
    final v = _m(sv.first);
    final host = _s(v['address']);
    final port = int.tryParse(_s(v['port'])) ?? 0;
    if (host.isEmpty || port <= 0) return null;
    if (proto == 'trojan') return _mk('trojan', _s(v['password']), host, port, q, name);
    return 'ss://${_b64e('${_s(v['method'])}:${_s(v['password'])}')}@$host:$port${name.isEmpty ? '' : '#${Uri.encodeComponent(name)}'}';
  }
  return null;
}

List<String> _jsonToLinks(dynamic j, String name) {
  final out = <String>[];
  void one(dynamic o) {
    final m = _m(o);
    if (m.isEmpty) return;
    String? l;
    if (m.containsKey('type') && !m.containsKey('protocol')) {
      l = _singOutboundToLink(m);
    } else if (m.containsKey('protocol')) {
      l = _xrayOutboundToLink(m);
    }
    if (l != null) out.add(l);
  }

  if (j is List) {
    for (final e in j) {
      if (e is String) {
        out.addAll(extractLinks(e));
      } else {
        one(e);
      }
    }
    return out;
  }
  final m = _m(j);
  if (m.containsKey('outbounds') || m.containsKey('endpoints')) {
    for (final o in _l(m['outbounds'])) {
      one(o);
    }
    for (final o in _l(m['endpoints'])) {
      one(o);
    }
    if (out.isNotEmpty) return out;
  }
  if (m.containsKey('server') && (m.containsKey('auth') || m.containsKey('password') || m.containsKey('auth_str'))) {
    final l = m.containsKey('auth_str') || m.containsKey('up_mbps') ? _hy1FromNative(m, name) : _hy2FromNative(m, name);
    if (l != null) out.add(l);
    return out;
  }
  if (m.containsKey('type') || m.containsKey('protocol')) one(m);
  return out;
}

List<String> linksFromContent(String content, {String name = ''}) {
  final t = content.replaceFirst('﻿', '').trim();
  if (t.isEmpty) return const [];
  final baseName = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
  if (t.startsWith('{') || t.startsWith('[')) {
    try {
      final r = _jsonToLinks(jsonDecode(t), baseName);
      if (r.isNotEmpty) return r;
    } catch (_) {}
  }
  final direct = extractLinks(t);
  if (direct.isNotEmpty) return direct;
  if (t.toLowerCase().contains('[interface]')) {
    final w = wireguardConfToLink(t, name: baseName);
    return w == null ? const [] : [w];
  }
  if (RegExp(r'^\s*server\s*:', multiLine: true).hasMatch(t)) {
    final y = _miniYaml(t);
    final l = _s(y['auth_str']).isNotEmpty || y.containsKey('up_mbps') ? _hy1FromNative(y, baseName) : _hy2FromNative(y, baseName);
    return l == null ? const [] : [l];
  }
  try {
    final compact = t.replaceAll(RegExp(r'\s+'), '').replaceAll('-', '+').replaceAll('_', '/');
    if (RegExp(r'^[A-Za-z0-9+/=]{16,}$').hasMatch(compact)) {
      final dec = utf8.decode(base64.decode(base64.normalize(compact)), allowMalformed: true);
      return extractLinks(dec);
    }
  } catch (_) {}
  return const [];
}

