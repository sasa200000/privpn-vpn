import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'store.dart';
import 'xray_config.dart';

final RegExp _linkRe = RegExp(
  r'''(?<![A-Za-z0-9])(?:vless|vmess|trojan|ss|hysteria2|hy2|hysteria|hy|tuic|wireguard|wg|awg|amneziawg|proton|tor|geph)://[^\s"'<>]+''',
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

Future<List<String>> linksFromUrl(String url) async {
  final c = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    final req = await c.getUrl(Uri.parse(url));
    req.headers.set('User-Agent', 'PRIVPN');
    final res = await req.close().timeout(const Duration(seconds: 20));
    final body = await res.transform(utf8.decoder).join();
    return linksFromContent(body);
  } catch (_) {
    return const [];
  } finally {
    c.close(force: true);
  }
}

String _hostOf(Map<String, dynamic>? o) {
  if (o == null) return '';
  if (_s(o['server']).isNotEmpty) return _s(o['server']);
  final peers = _l(o['peers']);
  if (peers.isNotEmpty) return _s(_m(peers.first)['address']);
  final st = _m(o['settings']);
  final vn = _l(st['vnext']);
  if (vn.isNotEmpty) return _s(_m(vn.first)['address']);
  final sv = _l(st['servers']);
  if (sv.isNotEmpty) return _s(_m(sv.first)['address']);
  return '';
}

Future<int> addLinks(List<String> links, {bool select = true, String country = '', String code = ''}) async {
  var n = 0;
  String? firstId;
  for (final l in links) {
    final link = l.trim();
    final info = parseLink(link);
    if (info.outbound == null) continue;
    if (Store.customConfigs.any((e) => '${e['link']}' == link)) continue;
    final host = _hostOf(info.outbound);
    final label = info.name.isNotEmpty ? info.name : '${info.protocol} ${host.isEmpty ? '' : host}'.trim();
    final id = 'custom-${DateTime.now().microsecondsSinceEpoch}-$n';
    await Store.addCustom({
      'id': id,
      'name': label,
      'quotaGb': 0,
      'expires': '',
      'link': link,
      'protocol': info.protocol,
      'transport': info.transport,
      'country': country,
      'code': code,
    });
    firstId ??= id;
    n++;
  }
  if (n > 0) {
    if (select && firstId != null) {
      await Store.setServerId(firstId);
      Store.applySelection();
    }
    unawaited(Api.fillGeo());
    unawaited(Api.refreshConfigs());
  }
  return n;
}

Future<List<String>> pickConfigFiles() async {
  final r = await FilePicker.platform.pickFiles(allowMultiple: true, type: FileType.any, withData: true);
  if (r == null) return const [];
  final out = <String>[];
  for (final f in r.files) {
    try {
      final bytes = f.bytes ?? (f.path == null ? null : await File(f.path!).readAsBytes());
      if (bytes == null) continue;
      out.addAll(linksFromContent(utf8.decode(bytes, allowMalformed: true), name: f.name));
    } catch (_) {}
  }
  return out;
}

class _F {
  final String key;
  final String label;
  final String def;
  final List<String>? options;
  final bool optional;
  const _F(this.key, this.label, {this.def = '', this.options, this.optional = false});
}

const Map<String, String> _protoNames = {
  'hysteria2': 'Hysteria2',
  'hysteria': 'Hysteria (v1)',
  'tuic': 'TUIC v5',
  'wireguard': 'WireGuard',
  'vless': 'VLESS',
  'trojan': 'Trojan',
  'vmess': 'VMess',
  'ss': 'Shadowsocks',
};

const Map<String, List<_F>> _forms = {
  'hysteria2': [
    _F('server', 'آدرس سرور'),
    _F('port', 'پورت', def: '443'),
    _F('password', 'رمز (auth)'),
    _F('sni', 'SNI', optional: true),
    _F('mport', 'بازه پورت (مثلا 20000-30000)', optional: true),
    _F('obfs', 'رمز obfs (salamander)', optional: true),
    _F('up', 'آپلود Mbps', optional: true),
    _F('down', 'دانلود Mbps', optional: true),
    _F('insecure', 'اجازه‌ی گواهی نامعتبر', def: '0', options: ['0', '1']),
  ],
  'hysteria': [
    _F('server', 'آدرس سرور'),
    _F('port', 'پورت', def: '443'),
    _F('auth', 'رمز (auth)'),
    _F('peer', 'SNI', optional: true),
    _F('upmbps', 'آپلود Mbps', def: '50'),
    _F('downmbps', 'دانلود Mbps', def: '150'),
    _F('obfsParam', 'رمز obfs', optional: true),
    _F('insecure', 'اجازه‌ی گواهی نامعتبر', def: '0', options: ['0', '1']),
  ],
  'tuic': [
    _F('server', 'آدرس سرور'),
    _F('port', 'پورت', def: '443'),
    _F('uuid', 'UUID'),
    _F('password', 'رمز'),
    _F('sni', 'SNI', optional: true),
    _F('congestion_control', 'کنترل ازدحام', def: 'bbr', options: ['bbr', 'cubic', 'new_reno']),
    _F('insecure', 'اجازه‌ی گواهی نامعتبر', def: '0', options: ['0', '1']),
  ],
  'wireguard': [
    _F('server', 'آدرس سرور'),
    _F('port', 'پورت', def: '51820'),
    _F('privatekey', 'کلید خصوصی'),
    _F('publickey', 'کلید عمومی سرور'),
    _F('address', 'آدرس (مثلا 10.0.0.2/32)', def: '10.0.0.2/32'),
    _F('mtu', 'MTU', def: '1420'),
    _F('presharedkey', 'کلید اشتراکی (PSK)', optional: true),
    _F('reserved', 'Reserved (مثلا 1,2,3)', optional: true),
  ],
  'vless': [
    _F('server', 'آدرس سرور'),
    _F('port', 'پورت', def: '443'),
    _F('uuid', 'UUID'),
    _F('type', 'انتقال', def: 'tcp', options: ['tcp', 'ws', 'grpc', 'xhttp', 'httpupgrade']),
    _F('security', 'امنیت', def: 'tls', options: ['tls', 'reality', 'none']),
    _F('sni', 'SNI', optional: true),
    _F('host', 'Host', optional: true),
    _F('path', 'Path / serviceName', optional: true),
    _F('flow', 'Flow (مثلا xtls-rprx-vision)', optional: true),
    _F('pbk', 'Reality publicKey', optional: true),
    _F('sid', 'Reality shortId', optional: true),
    _F('fp', 'Fingerprint', def: 'chrome', options: ['chrome', 'firefox', 'safari', 'ios', 'android', 'edge', 'random']),
  ],
  'trojan': [
    _F('server', 'آدرس سرور'),
    _F('port', 'پورت', def: '443'),
    _F('password', 'رمز'),
    _F('type', 'انتقال', def: 'tcp', options: ['tcp', 'ws', 'grpc']),
    _F('sni', 'SNI', optional: true),
    _F('host', 'Host', optional: true),
    _F('path', 'Path / serviceName', optional: true),
  ],
  'vmess': [
    _F('server', 'آدرس سرور'),
    _F('port', 'پورت', def: '443'),
    _F('uuid', 'UUID'),
    _F('type', 'انتقال', def: 'ws', options: ['tcp', 'ws', 'grpc', 'httpupgrade']),
    _F('security', 'امنیت', def: 'tls', options: ['tls', 'none']),
    _F('sni', 'SNI', optional: true),
    _F('host', 'Host', optional: true),
    _F('path', 'Path', optional: true),
  ],
  'ss': [
    _F('server', 'آدرس سرور'),
    _F('port', 'پورت', def: '8388'),
    _F('method', 'روش رمز', def: 'chacha20-ietf-poly1305', options: ['chacha20-ietf-poly1305', 'aes-256-gcm', 'aes-128-gcm', '2022-blake3-aes-256-gcm', '2022-blake3-chacha20-poly1305']),
    _F('password', 'رمز'),
  ],
};

String? _buildManual(String proto, Map<String, String> v, String name) {
  final host = (v['server'] ?? '').trim();
  final port = int.tryParse((v['port'] ?? '').trim()) ?? 0;
  if (host.isEmpty || port <= 0 || port > 65535) return null;
  String g(String k) => (v[k] ?? '').trim();
  final insecure = g('insecure') == '1' ? '1' : '';
  switch (proto) {
    case 'hysteria2':
      if (g('password').isEmpty) return null;
      return _mk('hysteria2', g('password'), host, port, {
        'sni': g('sni'),
        'insecure': insecure,
        'mport': g('mport'),
        'obfs': g('obfs').isEmpty ? '' : 'salamander',
        'obfs-password': g('obfs'),
        'up': g('up'),
        'down': g('down'),
      }, name);
    case 'hysteria':
      return _mk('hysteria', '', host, port, {
        'auth': g('auth'),
        'peer': g('peer'),
        'insecure': insecure,
        'upmbps': g('upmbps'),
        'downmbps': g('downmbps'),
        'obfsParam': g('obfsParam'),
      }, name);
    case 'tuic':
      if (g('uuid').isEmpty) return null;
      return _mk('tuic', '${g('uuid')}:${g('password')}', host, port, {
        'sni': g('sni'),
        'insecure': insecure,
        'alpn': 'h3',
        'congestion_control': g('congestion_control'),
      }, name);
    case 'wireguard':
      if (g('privatekey').isEmpty || g('publickey').isEmpty) return null;
      return _mk('wireguard', g('privatekey'), host, port, {
        'publickey': g('publickey'),
        'address': g('address'),
        'mtu': g('mtu'),
        'presharedkey': g('presharedkey'),
        'reserved': g('reserved'),
      }, name);
    case 'vless':
      if (g('uuid').isEmpty) return null;
      return _mk('vless', g('uuid'), host, port, {
        'type': g('type'),
        'security': g('security'),
        'sni': g('sni'),
        'host': g('host'),
        'path': g('type') == 'grpc' ? '' : g('path'),
        'serviceName': g('type') == 'grpc' ? g('path') : '',
        'flow': g('flow'),
        'pbk': g('pbk'),
        'sid': g('sid'),
        'fp': g('fp'),
        'encryption': 'none',
      }, name);
    case 'trojan':
      if (g('password').isEmpty) return null;
      return _mk('trojan', g('password'), host, port, {
        'type': g('type'),
        'security': 'tls',
        'sni': g('sni'),
        'host': g('host'),
        'path': g('type') == 'grpc' ? '' : g('path'),
        'serviceName': g('type') == 'grpc' ? g('path') : '',
      }, name);
    case 'vmess':
      if (g('uuid').isEmpty) return null;
      return 'vmess://${base64.encode(utf8.encode(jsonEncode({
            'v': '2',
            'ps': name,
            'add': host,
            'port': port,
            'id': g('uuid'),
            'aid': 0,
            'scy': 'auto',
            'net': g('type'),
            'type': 'none',
            'host': g('host'),
            'path': g('path'),
            'tls': g('security') == 'tls' ? 'tls' : '',
            'sni': g('sni'),
          })))}';
    case 'ss':
      if (g('password').isEmpty || g('method').isEmpty) return null;
      return 'ss://${_b64e('${g('method')}:${g('password')}')}@$host:$port${name.isEmpty ? '' : '#${Uri.encodeComponent(name)}'}';
  }
  return null;
}

class ManualConfigDialog extends StatefulWidget {
  const ManualConfigDialog({super.key});

  @override
  State<ManualConfigDialog> createState() => _ManualConfigDialogState();
}

class _ManualConfigDialogState extends State<ManualConfigDialog> {
  String _proto = 'hysteria2';
  final Map<String, TextEditingController> _c = {};
  final Map<String, String> _sel = {};
  final _name = TextEditingController();
  String? _err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    for (final c in _c.values) {
      c.dispose();
    }
    _c.clear();
    _sel.clear();
    for (final f in _forms[_proto]!) {
      if (f.options != null) {
        _sel[f.key] = f.def;
      } else {
        _c[f.key] = TextEditingController(text: f.def);
      }
    }
    _err = null;
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final vals = <String, String>{for (final e in _c.entries) e.key: e.value.text, ..._sel};
    final name = _name.text.trim();
    final link = _buildManual(_proto, vals, name);
    if (link == null) {
      setState(() => _err = 'فیلدهای ضروری را کامل کن');
      return;
    }
    if (parseLink(link).outbound == null) {
      setState(() => _err = 'مقادیر نامعتبر است');
      return;
    }
    Navigator.pop(context, link);
  }

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final fields = _forms[_proto]!;
    return AlertDialog(
      backgroundColor: p.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text('ورود دستی کانفیگ', style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                value: _proto,
                dropdownColor: p.card,
                decoration: const InputDecoration(labelText: 'پروتکل', isDense: true),
                items: [for (final e in _protoNames.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => setState(() {
                  _proto = v ?? 'hysteria2';
                  _load();
                }),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _name,
                style: TextStyle(color: p.text, fontSize: 13),
                decoration: const InputDecoration(labelText: 'نام (اختیاری)', isDense: true),
              ),
              for (final f in fields) ...[
                const SizedBox(height: 10),
                if (f.options != null)
                  DropdownButtonFormField<String>(
                    value: _sel[f.key],
                    dropdownColor: p.card,
                    decoration: InputDecoration(labelText: f.label, isDense: true),
                    items: [for (final o in f.options!) DropdownMenuItem(value: o, child: Text(o == '0' ? 'خیر' : (o == '1' ? 'بله' : o)))],
                    onChanged: (v) => setState(() => _sel[f.key] = v ?? f.def),
                  )
                else
                  TextField(
                    controller: _c[f.key],
                    textDirection: TextDirection.ltr,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: TextStyle(color: p.text, fontSize: 13),
                    keyboardType: f.key == 'port' ? TextInputType.number : TextInputType.text,
                    decoration: InputDecoration(labelText: f.optional ? '${f.label} (اختیاری)' : f.label, isDense: true),
                  ),
              ],
              if (_err != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_err!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('انصراف')),
        ElevatedButton(onPressed: _submit, child: const Text('افزودن')),
      ],
    );
  }
}

Future<void> importFromFileFlow(BuildContext context, {VoidCallback? onDone}) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String m) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(m), behavior: SnackBarBehavior.floating));
  }

  List<String> links;
  try {
    links = await pickConfigFiles();
  } catch (_) {
    say('انتخاب فایل ممکن نشد');
    return;
  }
  if (links.isEmpty) {
    say('در فایل کانفیگ معتبری پیدا نشد');
    return;
  }
  final n = await addLinks(links);
  say(n > 0 ? '$n کانفیگ از فایل اضافه شد' : 'کانفیگ‌ها قبلا اضافه شده‌اند یا معتبر نیستند');
  onDone?.call();
}

Future<void> importManualFlow(BuildContext context, {VoidCallback? onDone}) async {
  final messenger = ScaffoldMessenger.of(context);
  final link = await showDialog<String>(context: context, builder: (_) => const ManualConfigDialog());
  if (link == null) return;
  final n = await addLinks([link]);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(content: Text(n > 0 ? 'کانفیگ اضافه و انتخاب شد' : 'این کانفیگ قبلا اضافه شده'), behavior: SnackBarBehavior.floating));
  onDone?.call();
}

Future<String?> clipboardText() async {
  final d = await Clipboard.getData('text/plain');
  return d?.text;
}
