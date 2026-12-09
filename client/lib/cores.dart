import 'package:flutter/foundation.dart';
import 'api.dart';
import 'store.dart';

class CoreDef {
  final String id, name, kind, version, note, template;
  final List<String> schemes;
  final bool builtin;
  final bool enabled;

  /// موتور ویژه (پریمیوم): بدون اشتراک فعال استفاده نمی‌شود
  final bool premium;
  const CoreDef({
    required this.id,
    required this.name,
    required this.kind,
    required this.schemes,
    this.version = 'latest',
    this.note = '',
    this.template = '',
    this.builtin = false,
    this.enabled = true,
    this.premium = false,
  });

  String get engine {
    switch (kind) {
      case 'xray':
      case 'v2ray':
        return 'xray';
      case 'amneziawg':
        return 'amneziawg';
      default:
        return 'singbox';
    }
  }

  static CoreDef fromRow(Map e) => CoreDef(
        id: '${e['id']}',
        name: '${e['name'] ?? e['id']}',
        kind: '${e['kind'] ?? 'custom'}',
        schemes: '${e['schemes'] ?? ''}'.split(',').map((x) => x.trim().toLowerCase()).where((x) => x.isNotEmpty).toList(),
        version: '${e['version'] ?? ''}',
        note: '${e['note'] ?? ''}',
        template: '${e['template'] ?? ''}',
        enabled: e['enabled'] != false,
        premium: e['premium'] == true,
      );
}

class Cores {
  static const List<CoreDef> builtin = [
    CoreDef(id: 'xray', name: 'Xray', kind: 'xray', schemes: ['vless', 'vmess', 'trojan', 'ss'], note: 'VLESS / VMess / Trojan / Shadowsocks (Reality، xhttp، gRPC، WS ...)', builtin: true),
    CoreDef(id: 'v2ray', name: 'V2Ray', kind: 'v2ray', schemes: ['vmess', 'vless', 'trojan', 'ss'], note: 'سازگار با کانفیگ‌های قدیمی', builtin: true),
    CoreDef(id: 'singbox', name: 'sing-box', kind: 'singbox', schemes: ['hysteria2', 'hy2', 'hysteria', 'hy', 'tuic', 'wireguard', 'wg', 'warp', 'proton'], note: 'Hysteria2 / TUIC / WireGuard / WARP / Proton — ویژه', builtin: true, premium: true),
    CoreDef(id: 'wireguard', name: 'WireGuard', kind: 'wireguard', schemes: ['wireguard', 'wg'], note: 'WireGuard — ویژه', builtin: true, premium: true),
    CoreDef(id: 'amneziawg', name: 'AmneziaWG', kind: 'amneziawg', schemes: ['awg', 'amneziawg'], note: 'WireGuard مقاوم در برابر فیلترینگ', builtin: true),
    CoreDef(id: 'hysteria2', name: 'Hysteria2', kind: 'hysteria', schemes: ['hysteria2', 'hy2', 'hysteria', 'hy'], note: 'Hysteria و Hysteria2 روی QUIC — ویژه', builtin: true, premium: true),
    CoreDef(id: 'tuic', name: 'TUIC', kind: 'tuic', schemes: ['tuic'], note: 'TUIC v5 روی QUIC — ویژه', builtin: true, premium: true),
    CoreDef(id: 'warp', name: 'Cloudflare WARP', kind: 'singbox', schemes: ['warp'], note: 'Cloudflare WARP روی WireGuard — ویژه', builtin: true, premium: true),
    CoreDef(id: 'proton', name: 'ProtonVPN', kind: 'singbox', schemes: ['proton'], note: 'ProtonVPN روی WireGuard (با کانفیگ اکانت Proton) — ویژه', builtin: true, premium: true),
  ];

  static final ValueNotifier<List<CoreDef>?> remote = ValueNotifier(null);
  static final ValueNotifier<int> rev = ValueNotifier(0);
  static bool _loaded = false;

  static List<CoreDef> get all => [for (final c in (remote.value ?? builtin)) if (c.enabled) c];

  static String schemeOf(String link) {
    final i = link.indexOf('://');
    return i < 0 ? '' : link.substring(0, i).trim().toLowerCase();
  }

  static CoreDef? forLink(String link) {
    final sc = schemeOf(link);
    for (final c in all) {
      if (c.schemes.contains(sc)) return c;
    }
    if (sc == 'hysteria' || sc == 'hy') {
      for (final c in all) {
        if (c.schemes.contains('hysteria2')) return c;
      }
    }
    return null;
  }

  static bool allows(String link) => forLink(link) != null;

  /// دلیل عدم اجازه‌ی اتصال با این لینک؛ null یعنی مشکلی نیست.
  /// 'core_disabled' = هسته/پروتکل غیرفعال است · 'premium_required' = موتور ویژه بدون اشتراک پریمیوم
  static String? blockReason(String link) {
    final c = forLink(link);
    if (c == null) return 'core_disabled';
    if (c.premium && !Store.isPremium) return 'premium_required';
    return null;
  }

  /// موتورهای ویژه (پریمیوم) برای نمایش در صفحهٔ Premium
  static List<CoreDef> get premiumOnes => [for (final c in all) if (c.premium) c];

  static String templateFor(String link) => forLink(link)?.template ?? '';

  static Future<void> refresh() async {
    try {
      final rows = await Api.fetchCores();
      if (rows == null) return;
      remote.value = rows.isEmpty ? null : [for (final r in rows) CoreDef.fromRow(r)];
      _loaded = true;
      rev.value++;
    } catch (_) {}
  }

  static bool get loaded => _loaded;
}
