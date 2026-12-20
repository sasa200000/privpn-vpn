import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../proxy_bridge.dart';
import '../store.dart';
import '../tor_engine.dart';
import 'proton_srp.dart';

/// Proton VPN API client — login (SRP-6a), session refresh, certificate
/// registration and WireGuard config generation.
///
/// Base URL and headers are LIVE-verified against vpn-api.proton.me
/// (see skill `third-party-api-integration`, references/proton-api.md).
class ProtonApi {
  // Multiple Proton gateway hosts serve the same API. If one is blocked on a
  // network (common in Iran), the next is tried. The working host is cached
  // for the rest of the session.
  static const _bases = [
    'https://vpn-api.proton.me',
    'https://api.protonvpn.ch',
    'https://account.protonvpn.com/api',
    'https://account.proton.me/api',
    'https://api.proton.me',
  ];
  static int _baseIdx = 0;

  // ------------------------------------------------------------ مسیر (route)
  // در شبکه‌های فیلترشده (ایران) دامنه‌های Proton بسته‌اند. چون خودِ اپ از
  // تونل VPN مستثناست (`addDisallowedApplication` در پلاگین v2ray)، «وصل شدن
  // به VPN» هم کمکی نمی‌کند؛ درخواست باید صریحاً از یک مسیرِ باز رد شود:
  //  ۱) مسیری که آخرین بار جواب داده (سریع‌ترین)
  //  ۲) مستقیم، اگر هنوز امتحان نشده باشد
  //  ۳) پروکسی بالادستی کاربر (HTTP یا SOCKS5 از راه پل محلی)
  //  ۴) موتور Tor با پل‌های WebTunnel (خودکار بالا می‌آید)
  static const String _rDirect = '';
  static const String _rUser = 'user';
  static const String _rTor = 'tor';
  static String? _pinned; // مسیرِ کارکردهٔ آخر؛ null یعنی هنوز معلوم نیست
  static bool _directDead = false; // مستقیم جواب نداد → دوباره امتحان نشود
  static int _torFailAt = 0; // شکستِ آخرین بالا آوردن Tor (cooldown)

  /// مرحلهٔ کاری که درخواست‌ها دارند انجام می‌دهند؛ صفحهٔ ورود نمایشش می‌دهد.
  static final ValueNotifier<String> stage = ValueNotifier<String>('');

  // Impersonates the official Linux client. Version-gated: stale values get
  // HTTP 422 Code 5003. Follows python-proton-vpn-api-core stable (7.0.0).
  static const _appVersion = 'linux-vpn@7.0.0';
  static const _userAgent = 'ProtonVPN/7.0.0 (Linux; ubuntu/26.04)';
  static const _kSession = 'proton_session';
  static const _kKey = 'proton_keypair';
  static const _kCertAt = 'proton_cert_at';

  /// Allowed numbers of configs the user can ask for.
  static const configCounts = [6, 10, 15, 20];
  static const _kCount = 'proton_config_count';

  /// How many configs `fetchConfigs` creates (best servers, distinct countries).
  /// Persisted through [Store] so the choice survives app restarts.
  static int get configCount {
    final n = int.tryParse(Store.getStr(_kCount));
    return (n != null && configCounts.contains(n)) ? n : configCounts.first;
  }

  /// Persist a user choice, clamping to the allowed values.
  static Future<void> setConfigCount(int n) =>
      Store.setStr(_kCount, '${configCounts.contains(n) ? n : configCounts.first}');

  // ---------------------------------------------------------------- session

  static ProtonSession? get session {
    final raw = Store.getStr(_kSession);
    if (raw.isEmpty) return null;
    try {
      return ProtonSession.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static String? get username => session?.username;

  static Future<void> logout() async {
    // The WireGuard key is registered per account. Drop it on logout so a
    // different account can't reuse a key (and timestamp) registered for the
    // previous one.
    await Store.setStr(_kSession, '');
    await Store.setStr(_kKey, '');
    await Store.setStr(_kCertAt, '');
    await forgetLogin();
  }

  // ---------------------------------------------------------- ورود خودکار
  // بعد از ثبت‌نام در سایت Proton لازم نباشد هر بار دوباره رمز زد: اطلاعات
  // ورود فقط روی همین دستگاه ذخیره می‌شود و برنامه خودش وارد می‌شود.
  static const _kAutoUser = 'proton_auto_user';
  static const _kAutoPass = 'proton_auto_pass';
  static const _kAutoOn = 'proton_auto_on';

  /// ورود خودکار روشن باشد؟ (پیش‌فرض روشن؛ کاربر می‌تواند خاموش کند)
  static bool get autoLoginOn => Store.getBool(_kAutoOn, true);
  static Future<void> setAutoLoginOn(bool v) => Store.setBool(_kAutoOn, v);

  static String get savedUser => Store.getStr(_kAutoUser).trim();
  static bool get hasSavedLogin =>
      savedUser.isNotEmpty && Store.getStr(_kAutoPass).isNotEmpty;

  static Future<void> saveLogin(String user, String pass) async {
    await Store.setStr(_kAutoUser, user.trim());
    await Store.setStr(_kAutoPass, pass);
    await Store.setBool(_kAutoOn, true);
  }

  static Future<void> forgetLogin() async {
    await Store.setStr(_kAutoUser, '');
    await Store.setStr(_kAutoPass, '');
  }

  /// ورود بی‌صدا (هنگام باز شدن برنامه). تعداد کانفیگ‌های ساخته‌شده را
  /// برمی‌گرداند؛ null یعنی کاری انجام نشد (غیرفعال، اطلاعات ناقص، نشست سالم
  /// یا حسابی که کد دوم می‌خواهد — آن را باید دستی وارد کرد).
  static Future<int?> autoLogin() async {
    if (!autoLoginOn || !hasSavedLogin) return null;
    if (session != null) {
      // نشستِ سالم فقط نیاز به تازه‌سازی دارد؛ اگر تازه‌سازی شکست خورد
      // (مثلاً نشست باطل شده) از همان اطلاعات ذخیره‌شده دوباره وارد می‌شویم.
      final s = session!;
      final stale =
          DateTime.now().millisecondsSinceEpoch > s.expiresAt - 7 * 24 * 3600 * 1000;
      if (!stale) return null;
      try {
        await _validSession();
        return null;
      } catch (_) {
        // ادامه: ورود کامل با اطلاعات ذخیره‌شده
      }
    }
    try {
      await login(savedUser, Store.getStr(_kAutoPass));
    } on ProtonNeed2fa {
      return null;
    } catch (_) {
      return null;
    }
    try {
      return await fetchConfigs();
    } catch (_) {
      return null;
    }
  }

  static Future<void> _saveSession(ProtonSession s) async {
    final old = session;
    // A different account must not reuse the previous account's WG key.
    if (old != null && old.uid != s.uid) {
      await Store.setStr(_kKey, '');
      await Store.setStr(_kCertAt, '');
    }
    await Store.setStr(_kSession, jsonEncode(s.toJson()));
  }

  // ---------------------------------------------------------------- errors

  static String _msg(int code, String? err) {
    switch (code) {
      case 8002:
        return 'نام کاربری یا رمز عبور نادرست است';
      case 8003:
      case 10013:
        return 'ورود دو مرحله‌ای لازم است — کد TOTP را وارد کنید';
      case 5003:
        return 'نسخهٔ اپ مورد تأیید Proton نیست';
      case 2028:
        return 'محدودیت تعداد گواهی — کمی بعد دوباره تلاش کنید';
      case 429:
        return 'درخواست‌ها زیاد است — کمی صبر کنید';
      case 9001:
        return 'کپچای Proton لازم است';
      default:
        return (err != null && err.isNotEmpty) ? err : 'خطای Proton (کد $code)';
    }
  }

  // ---------------------------------------------------------------- http

  // ---------------------------------------------------------------- مسیرها

  /// ترتیب مسیرهایی که برای هر درخواست باید امتحان شوند.
  static List<String> _routeOrder() {
    final out = <String>[];
    final p = _pinned;
    if (p != null) out.add(p);
    if (!_directDead && !out.contains(_rDirect)) out.add(_rDirect);
    if (_upstreamRaw().isNotEmpty && !out.contains(_rUser)) out.add(_rUser);
    return out;
  }

  static String _upstreamRaw() =>
      Store.upstreamProxyEnabled ? Store.upstreamProxy.trim() : '';

  /// رشتهٔ مناسب برای `HttpClient.findProxy` هر مسیر. dart:io فقط
  /// `PROXY host:port` را می‌فهمد (کلمهٔ `SOCKS5 ...` خطای Invalid proxy
  /// می‌دهد)؛ پورت Tor و پروکسی SOCKS5 کاربر پس از پلِ محلی به همین شکل
  /// درمی‌آیند.
  static Future<String> _findProxy(String route) async {
    if (route == _rTor) {
      await ProxyBridge.ensure('tor',
          portOf: () => TorEngine.socksPort, preferred: 10810);
      return ProxyBridge.findProxy('tor');
    }
    if (route == _rUser) {
      final raw = _upstreamRaw();
      if (raw.isEmpty) return '';
      final isSocks =
          RegExp(r'^(?:socks4a?|socks5h?)://', caseSensitive: false).hasMatch(raw);
      var s = raw.replaceFirst(RegExp(r'^[a-z0-9+.-]+://', caseSensitive: false), '');
      final at = s.lastIndexOf('@');
      if (at >= 0) s = s.substring(at + 1); // dart:io پروکسیِ دارای رمز نمی‌شناسد
      s = s.replaceFirst(RegExp(r'[/?#].*$'), '').trim();
      final i = s.lastIndexOf(':');
      if (i <= 0) return '';
      final host = s.substring(0, i);
      final port = int.tryParse(s.substring(i + 1)) ?? 0;
      if (port <= 0) return '';
      if (isSocks) {
        await ProxyBridge.ensure('user',
            portOf: () => port,
            host: host.isEmpty ? '127.0.0.1' : host,
            preferred: 10811);
        return ProxyBridge.findProxy('user');
      }
      return 'PROXY $s';
    }
    return '';
  }

  /// بالا آوردن Tor (پل‌های WebTunnel) و پین کردن مسیر آن برای درخواست‌های بعدی.
  /// فقط روی اندروید (libtor.so)؛ بعد از یک شکست ۶۰ ثانیه دوباره تلاش نمی‌شود.
  static Future<bool> startTorRoute({int bootstrapSec = 110}) async {
    if (!Platform.isAndroid) return false;
    if (!(TorEngine.running && TorEngine.socksPort > 0)) {
      if (DateTime.now().millisecondsSinceEpoch - _torFailAt < 60000) return false;
      stage.value =
          'مسیر مستقیم بسته است — در حال بالا آوردن Tor (پل‌های WebTunnel)…';
      if (!await TorEngine.start(bootstrapSec: bootstrapSec)) {
        _torFailAt = DateTime.now().millisecondsSinceEpoch;
        stage.value = '';
        return false;
      }
    }
    stage.value = 'دریافت از راه Tor…';
    _torFailAt = 0;
    _pinned = _rTor;
    _directDead = true;
    return true;
  }

  /// متن خطای موتور Tor (برای نمایش به کاربر وقتی بالا نمی‌آید).
  static String get torError => TorEngine.lastError;

  static Future<Map<String, dynamic>> _req(
    String method,
    String path, {
    Map<String, dynamic>? body,
    ProtonSession? s,
    String? hvToken,
  }) async {
    final sw = Stopwatch()..start();
    ProtonException? connError;
    var routes = _routeOrder();
    var torTried = false;

    while (true) {
      for (final route in routes) {
        final proxy = await _findProxy(route);
        if (route == _rTor && proxy.isEmpty) continue;
        for (var attempt = 0; attempt < _bases.length; attempt++) {
          // بودجهٔ مسیرهای معمولی ۴۵ ثانیه؛ Tor بودجهٔ جدا (bootstrap) دارد.
          if (route != _rTor && sw.elapsed > const Duration(seconds: 45)) break;
          final idx = (_baseIdx + attempt) % _bases.length;
          final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
          if (proxy.isNotEmpty) c.findProxy = (_) => proxy;
          try {
            final rq =
                await c.openUrl(method, Uri.parse('${_bases[idx]}$path'));
            rq.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
            rq.headers.set('x-pm-appversion', _appVersion);
            rq.headers.set('x-pm-apiversion', '4');
            rq.headers.set(HttpHeaders.userAgentHeader, _userAgent);
            if (s != null) {
              rq.headers.set(
                  HttpHeaders.authorizationHeader, 'Bearer ${s.accessToken}');
              rq.headers.set('x-pm-uid', s.uid);
            }
            if (hvToken != null) {
              rq.headers.set('x-pm-human-verification-token', hvToken);
              rq.headers.set('x-pm-human-verification-token-type', 'captcha');
            }
            if (body != null) rq.add(utf8.encode(jsonEncode(body)));
            final resp = await rq.close().timeout(const Duration(seconds: 45));
            final text = await resp.transform(utf8.decoder).join();

            Map<String, dynamic> j;
            try {
              j = jsonDecode(text) as Map<String, dynamic>;
            } catch (_) {
              throw ProtonException(
                  resp.statusCode, 'پاسخ نامعتبر از سرور Proton');
            }
            final code = (j['Code'] as num?)?.toInt() ?? resp.statusCode;

            // هر پاسخِ قابل‌خواندن یعنی این مسیر و میزبان باز است؛ نگهش می‌داریم.
            _baseIdx = idx;
            _pinned = route;
            stage.value = '';

            // Human verification (captcha): HTTP 422, body Code 9001.
            if (code == 9001) {
              final d = j['Details'];
              final details =
                  d is Map<String, dynamic> ? d : const <String, dynamic>{};
              final token = details['HumanVerificationToken'] as String?;
              final url = details['WebUrl'] as String? ??
                  (token != null
                      ? 'https://verify.proton.me/?methods=captcha&token=$token'
                      : null);
              throw ProtonException(9001, _msg(9001, null),
                  verifyUrl: url, verifyToken: token);
            }
            if (code != 1000 && code != 1001) {
              throw ProtonException(code, _msg(code, j['Error'] as String?));
            }
            return j;
          } on ProtonException {
            rethrow;
          } on TimeoutException {
            connError = const ProtonException(
                -2, 'پاسخی از Proton نرسید — اتصال یا پراکسی خود را بررسی کنید');
          } on SocketException catch (e) {
            if (route == _rDirect) _directDead = true;
            connError = ProtonException(-1,
                'اتصال به Proton برقرار نشد (${e.message}) — دامنه‌های Proton در شبکهٔ شما مسدود است');
          } on HandshakeException {
            if (route == _rDirect) _directDead = true;
            connError =
                const ProtonException(-1, 'اتصال امن به Proton برقرار نشد');
          } on HttpException catch (e) {
            // پاسخ ناقص یا خطای پروکسی محلی (مثلاً 502 پل) → مسیر بعدی
            connError = ProtonException(
                -1, 'اتصال به Proton برقرار نشد (${e.message})');
          } finally {
            c.close(force: true);
          }
        }
      }

      // همهٔ مسیرهای موجود جواب ندادند → Tor (ضد فیلتر) را خودکار امتحان کن.
      if (!torTried) {
        torTried = true;
        if (await startTorRoute()) {
          routes = const <String>[_rTor];
          continue;
        }
      }
      stage.value = '';
      throw connError ??
          const ProtonException(-1, 'اتصال به Proton برقرار نشد');
    }
  }

  // ---------------------------------------------------------------- login

  /// SRP-6a login. [totp] is the 2FA code, submitted in a separate
  /// `/core/v4/auth/2fa` call after the SRP auth (the official flow).
  /// Throws [ProtonNeed2fa] when the account requires a code so the UI can
  /// ask for it. [hvToken] replays a solved captcha challenge.
  static Future<ProtonSession> login(
    String username,
    String password, {
    String? totp,
    String? hvToken,
  }) async {
    final u = username.trim();
    final info = await _req(
      'POST',
      '/core/v4/auth/info',
      body: {'Username': u, 'Intent': 'Proton'},
      hvToken: hvToken,
    );

    final version = (info['Version'] as num?)?.toInt() ?? 4;
    final modulus = ProtonSrp.stripModulus(info['Modulus'] as String);
    final salt = base64.decode(info['Salt'] as String);
    final bEphemeral = base64.decode(info['ServerEphemeral'] as String);
    final srpSession = info['SRPSession'] as String;

    final p = ProtonSrp.proofs(
      modulus: modulus,
      salt: salt,
      password: password,
      serverEphemeral: bEphemeral,
      version: version,
    );

    // The official flow never puts TwoFactorCode in the initial auth body.
    final authBody = <String, dynamic>{
      'Username': u,
      'ClientEphemeral': base64.encode(p.clientEphemeral),
      'ClientProof': base64.encode(p.clientProof),
      'SRPSession': srpSession,
    };

    Map<String, dynamic> r;
    try {
      r = await _req('POST', '/core/v4/auth', body: authBody, hvToken: hvToken);
    } on ProtonException catch (e) {
      if (e.code == 8003 || e.code == 10013) throw const ProtonNeed2fa();
      rethrow;
    }

    // The server must prove it knows the password-derived verifier too.
    final expected = base64.encode(p.expectedServerProof);
    final got = r['ServerProof'] as String?;
    if (got != expected) {
      throw const ProtonException(0, 'تأیید هویت سرور ناموفق بود — اتصال قطع شد');
    }

    // Build the session from the SRP response so we can use its token for
    // the potential 2FA step.
    final expiresIn = (r['ExpiresIn'] as num?)?.toInt() ?? 2592000;
    var s = ProtonSession(
      uid: r['UID'] as String,
      accessToken: r['AccessToken'] as String,
      refreshToken: r['RefreshToken'] as String,
      username: u,
      expiresAt: DateTime.now().millisecondsSinceEpoch + expiresIn * 1000,
    );

    // Does this account still need 2FA to grant the VPN scope?
    final twoFa = r['2FA'];
    final twoFaOn = twoFa is Map && ((twoFa['Enabled'] as num?)?.toInt() ?? 0) == 1;
    final scopes = r['Scopes'];
    final hasVpnScope = (scopes is List && scopes.contains('vpn')) ||
        ('${r['Scope'] ?? ''}').contains('vpn');
    if (twoFaOn && !hasVpnScope && (totp == null || totp.trim().isEmpty)) {
      throw const ProtonNeed2fa();
    }
    if (twoFaOn && !hasVpnScope) {
      // Submit the code in its own request, authenticated with the SRP token.
      await _req(
        'POST',
        '/core/v4/auth/2fa',
        body: {'TwoFactorCode': totp!.trim()},
        s: s,
        hvToken: hvToken,
      );
    }

    await _saveSession(s);
    return s;
  }

  /// Session that is valid for at least the next 7 days (refreshing if needed).
  static Future<ProtonSession> _validSession() async {
    var s = session;
    if (s == null) {
      throw const ProtonException(401, 'اول وارد حساب Proton شوید');
    }
    final sevenDays = 7 * 24 * 3600 * 1000;
    if (DateTime.now().millisecondsSinceEpoch > s.expiresAt - sevenDays) {
      final r = await _req(
        'POST',
        '/core/v4/auth/refresh',
        body: {
          'ResponseType': 'token',
          'GrantType': 'refresh_token',
          'RefreshToken': s.refreshToken,
          'RedirectURI': 'http://protonmail.ch',
        },
        s: s,
      );
      final access = r['AccessToken'] as String?;
      if (access == null) {
        throw const ProtonException(401, 'نشست منقضی شده — دوباره وارد شوید');
      }
      final expiresIn = (r['ExpiresIn'] as num?)?.toInt() ?? 2592000;
      s = ProtonSession(
        uid: s.uid,
        accessToken: access,
        refreshToken: (r['RefreshToken'] as String?) ?? s.refreshToken,
        username: s.username,
        expiresAt: DateTime.now().millisecondsSinceEpoch + expiresIn * 1000,
      );
      await _saveSession(s);
    }
    return s;
  }

  // ---------------------------------------------------------------- keys

  static String _wrap64(String s) {
    final b = StringBuffer();
    for (var i = 0; i < s.length; i += 64) {
      b.writeln(s.substring(i, i + 64 > s.length ? s.length : i + 64));
    }
    return b.toString().trimRight();
  }

  /// Ed25519 keypair generated ONCE and persisted: the certificate registers
  /// it with Proton and the WireGuard private key is derived from the same
  /// seed — regenerating would invalidate every saved config.
  static Future<ProtonKeys> _keys() async {
    final raw = Store.getStr(_kKey);
    if (raw.isNotEmpty) {
      try {
        return ProtonKeys.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {
        // fall through and regenerate
      }
    }
    final kp = await Ed25519().newKeyPair();
    final seed = await kp.extractPrivateKeyBytes();
    final pub = (await kp.extractPublicKey()).bytes;

    // libsodium crypto_sign_ed25519_sk_to_curve25519: clamp(SHA512(seed)[0..32])
    final h = sha512.convert(seed).bytes;
    h[0] &= 0xf8;
    h[31] &= 0x7f;
    h[31] |= 0x40;
    final wgPriv = base64.encode(h.sublist(0, 32));

    // SPKI DER for Ed25519: 302A300506032B6570032100 ‖ pubkey
    final der = <int>[0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00, ...pub];
    final pem = '-----BEGIN PUBLIC KEY-----\n${_wrap64(base64.encode(der))}\n-----END PUBLIC KEY-----\n';

    final keys = ProtonKeys(seed: seed, wgPriv: wgPriv, pem: pem);
    await Store.setStr(_kKey, jsonEncode(keys.toJson()));
    return keys;
  }

  /// Register the key with Proton (`POST /vpn/v1/certificate`), at most once
  /// per 6 days (Duration is 10080 min = 7 days). 2028 = rate limit; the
  /// previous registration is usually still valid, so treat it as soft-success.
  static Future<void> _certificate(ProtonSession s, ProtonKeys keys) async {
    final registeredAt = int.tryParse(Store.getStr(_kCertAt)) ?? 0;
    final stale = DateTime.now().millisecondsSinceEpoch - registeredAt > 6 * 24 * 3600 * 1000;
    if (!stale) return;
    final dev = Store.deviceId;
    try {
      await _req(
        'POST',
        '/vpn/v1/certificate',
        body: {
          'ClientPublicKey': keys.pem,
          'ClientPublicKeyMode': 'EC',
          'Mode': 'persistent',
          'DeviceName': 'privpn-${dev.length > 8 ? dev.substring(0, 8) : dev}',
          'Duration': '10080 min',
          'Features': {
            // Official API keys (python-proton-vpn-api-core / go-vpn-lib).
            // The old snake_case guesses were silently ignored by the server.
            'NetShieldLevel': 0,
            'RandomNAT': false,
            'SplitTCP': false,
            'PortForwarding': false,
          },
        },
        s: s,
      );
      await Store.setStr(_kCertAt, '${DateTime.now().millisecondsSinceEpoch}');
    } on ProtonException catch (e) {
      if (e.code == 2028) return;
      rethrow;
    }
  }

  // ---------------------------------------------------------------- configs

  /// Fetch the server list and save up to [configCount] `proton://` custom
  /// configs (replacing previous ones). Returns how many were saved.
  static Future<int> fetchConfigs() async {
    final count = configCount;
    final s = await _validSession();
    final keys = await _keys();
    await _certificate(s, keys);

    final vpn = await _req('GET', '/vpn/v2', s: s);
    final vpnInfo = vpn['VPN'];
    final maxTier = (vpnInfo is Map ? (vpnInfo['MaxTier'] as num?)?.toInt() : null) ?? 0;

    final lg = await _req('GET', '/vpn/v1/logicals', s: s);
    final raw = lg['LogicalServers'];
    if (raw is! List || raw.isEmpty) {
      throw const ProtonException(0, 'لیست سرورها خالی بود — دوباره تلاش کنید');
    }

    // eligible: online logical, within plan tier, with an online IPv4 entry server
    final entries = <({Map<String, dynamic> ls, Map<String, dynamic> phys})>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final ls = Map<String, dynamic>.from(item);
      if (((ls['Status'] as num?)?.toInt() ?? 0) != 1) continue;
      if (((ls['Tier'] as num?)?.toInt() ?? 0) > maxTier) continue;
      final physRaw = ls['Servers'];
      if (physRaw is! List) continue;
      Map<String, dynamic>? best;
      for (final p0 in physRaw) {
        if (p0 is! Map) continue;
        final p = Map<String, dynamic>.from(p0);
        if (((p['Status'] as num?)?.toInt() ?? 0) != 1) continue;
        final ip = p['EntryIP'] as String?;
        if (ip == null || ip.isEmpty) continue;
        if (best == null) {
          best = p;
        } else {
          final bestIp = best['EntryIP'].toString();
          // prefer IPv4 (the singbox link parser handles bare v4 best)
          if (!bestIp.contains('.') && ip.contains('.')) best = p;
        }
      }
      if (best != null) entries.add((ls: ls, phys: best));
    }
    if (entries.isEmpty) {
      throw const ProtonException(0, 'سرور رایگان مناسبی پیدا نشد');
    }

    // Lowest Score wins (official clients: get_fastest_in_country /
    // getBestScoreServer), ties broken by lower Load.
    entries.sort((a, b) {
      final sa = (a.ls['Score'] as num?)?.toDouble() ?? 0;
      final sb = (b.ls['Score'] as num?)?.toDouble() ?? 0;
      if (sa != sb) return sa.compareTo(sb);
      return (((a.ls['Load'] as num?)?.toInt() ?? 0)
          .compareTo((b.ls['Load'] as num?)?.toInt() ?? 0));
    });

    // best per distinct exit country first, then fill with the rest
    final picked = <({Map<String, dynamic> ls, Map<String, dynamic> phys})>[];
    final countries = <String>{};
    for (final e in entries) {
      if (picked.length >= count) break;
      final c = e.ls['ExitCountry'] as String? ?? '';
      if (countries.add(c)) picked.add(e);
    }
    for (final e in entries) {
      if (picked.length >= count) break;
      if (!picked.contains(e)) picked.add(e);
    }

    // replace previous proton configs
    for (final c in List.of(Store.customConfigs)) {
      final id = '${c['id']}';
      if (id.startsWith('proton-')) await Store.removeCustom(id);
    }

    var n = 0;
    for (final e in picked) {
      final ip = e.phys['EntryIP'] as String;
      final pk = e.phys['X25519PublicKey'] as String?;
      if (pk == null || pk.isEmpty) continue;
      final name = 'Proton · ${e.ls['Name'] ?? ip}';
      final link = 'proton://${keys.wgPriv}@$ip:51820'
          '?publickey=${Uri.encodeQueryComponent(pk)}'
          '&address=10.2.0.2/32'
          '#${Uri.encodeComponent(name)}';
      await Store.addCustom({
        'id': 'proton-${e.ls['ID'] ?? 'srv$n'}',
        'name': name,
        'link': link,
        'protocol': 'wireguard',
        'transport': 'udp',
        'country': e.ls['ExitCountry'] as String? ?? '',
        'code': e.ls['ExitCountry'] as String? ?? '',
        'tier': ((e.ls['Tier'] as num?)?.toInt() ?? 0) >= 2 ? 'plus' : 'free',
      });
      n++;
    }
    if (n == 0) {
      throw const ProtonException(0, 'هیچ سروری کلید WireGuard معتبر نداشت');
    }
    return n;
  }
}

// ------------------------------------------------------------------ models

class ProtonException implements Exception {
  final int code;
  final String message;

  /// Set for captcha (9001): open in a browser, solve, then retry login with
  /// [verifyToken] as `hvToken`.
  final String? verifyUrl;
  final String? verifyToken;
  const ProtonException(this.code, this.message, {this.verifyUrl, this.verifyToken});
  @override
  String toString() => message;
}

class ProtonNeed2fa implements Exception {
  const ProtonNeed2fa();
}

class ProtonSession {
  final String uid;
  final String accessToken;
  final String refreshToken;
  final String username;
  final int expiresAt; // epoch ms
  const ProtonSession({
    required this.uid,
    required this.accessToken,
    required this.refreshToken,
    required this.username,
    required this.expiresAt,
  });
  Map<String, dynamic> toJson() => {
        'uid': uid,
        'access': accessToken,
        'refresh': refreshToken,
        'username': username,
        'expiresAt': expiresAt,
      };
  factory ProtonSession.fromJson(Map<String, dynamic> j) => ProtonSession(
        uid: j['uid'] as String,
        accessToken: j['access'] as String,
        refreshToken: j['refresh'] as String,
        username: j['username'] as String? ?? '',
        expiresAt: (j['expiresAt'] as num?)?.toInt() ?? 0,
      );
}

class ProtonKeys {
  final List<int> seed;
  final String wgPriv; // base64 X25519 private key (wireguard format)
  final String pem; // Ed25519 SPKI PEM (certificate input)
  const ProtonKeys({required this.seed, required this.wgPriv, required this.pem});
  Map<String, dynamic> toJson() => {
        'seed': base64.encode(seed),
        'wgPriv': wgPriv,
        'pem': pem,
      };
  factory ProtonKeys.fromJson(Map<String, dynamic> j) => ProtonKeys(
        seed: base64.decode(j['seed'] as String),
        wgPriv: j['wgPriv'] as String,
        pem: j['pem'] as String,
      );
}
