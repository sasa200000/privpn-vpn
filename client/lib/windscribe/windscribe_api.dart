import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../net_route.dart';
import '../store.dart';

/// Windscribe API client — login (session token), server list and automatic
/// WireGuard configs, the same idea as the Proton engine.
///
/// Endpoints were taken from Windscribe's own open sources
/// (`wsnet` request factory, the official browser extension) and verified
/// live from this machine:
///
///  - `POST /Session` with `platform=android`, `app_version`,
///    `client_auth_hash = md5(SECRET + time)` and `session_type_id=4`.
///    The **User-Agent must be `Windscribe/<app_version> (android)`** —
///    without it the API answers `1337 Unexpected client version`.
///    With it, a wrong password correctly answers `702`.
///  - `GET /serverlist/mob-v2/<isPremium>/<client_auth_hash>` (assets CDN)
///    gives every location, country code and per-group `wg_pubkey` +
///    `wg_endpoint` + `nodes[].ip3`.
///  - `POST /WgConfigs/init`  (`wg_pubkey`, `force_init=1`) → PresharedKey
///  - `POST /WgConfigs/connect` (`wg_pubkey`, `hostname`) → interface Address
///
/// The saved links are plain `wireguard://` URIs, so the existing sing-box
/// parser handles them without any new code.
class WindscribeException implements Exception {
  const WindscribeException(this.code, this.message);
  final int code;
  final String message;
  @override
  String toString() => message;
}

/// نشستِ وارد شده (توکن Bearer).
class WindscribeSession {
  const WindscribeSession({
    required this.token,
    required this.username,
    required this.premium,
    required this.userId,
  });

  final String token;
  final String username;
  final bool premium;
  final String userId;

  bool get valid => token.isNotEmpty;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'token': token,
        'username': username,
        'premium': premium,
        'userId': userId,
      };

  factory WindscribeSession.fromJson(Map<String, dynamic> j) =>
      WindscribeSession(
        token: '${j['token'] ?? ''}',
        username: '${j['username'] ?? ''}',
        premium: j['premium'] == true || j['premium'] == 1,
        userId: '${j['userId'] ?? ''}',
      );
}

/// نیاز به کد دو مرحله‌ای (TOTP).
class WindscribeNeed2fa implements Exception {
  const WindscribeNeed2fa();
  @override
  String toString() => 'کد دو مرحله‌ای لازم است';
}

/// سرور کپچا می‌خواهد؛ کاربر باید جواب را وارد کند و بعد با همان
/// [solution]/[trailX]/[trailY] دوباره وارد شد.
///
/// دو شکل دارد (همان تفکیکِ wsnet و MooshVpn):
///  - متنی/ASCII: `captcha_type=ascii` می‌دهد و پاسخ را کاربر تایپ می‌کند
///    (این مسیر رسمی و ساده‌تر است).
///  - تصویری/اسلایدر: پاسخ AuthToken/login فیلد `background`/`slider`
///    (base64) و `top` دارد و باید تکه تا جای خالی کشیده شود.
class WindscribeNeedCaptcha implements Exception {
  const WindscribeNeedCaptcha({
    required this.secureToken,
    required this.secureTokenSig,
    this.asciiArt,
    this.backgroundB64 = '',
    this.sliderB64 = '',
    this.top = 0,
  });
  final String secureToken;
  final String secureTokenSig;

  /// متن کپچای ASCII (بعد از decode از base64)؛ null یعنی کپچا تصویری است.
  final String? asciiArt;
  final String backgroundB64;
  final String sliderB64;
  final int top;

  bool get isAscii => asciiArt != null && asciiArt!.trim().isNotEmpty;

  @override
  String toString() => 'کپچای امنیتی لازم است';
}

class WindscribeApi {
  WindscribeApi._();

  // ------------------------------------------------------------- اتصال

  /// میزبان‌های API (دومی آینهٔ قدیمی است و هنوز جواب می‌دهد).
  static const _hosts = [
    'https://api.windscribe.com',
    'https://api.staticnetcontent.com',
  ];

  /// CDN لیست سرور (بدون نیاز به نشست).
  static const _assets = 'https://assets.staticnetcontent.com';

  /// همان `CLIENT_AUTH_SECRET` رسمی (در هر ساخت افزونه هم هست).
  static const _secret = '952b4412f002315aa50751032fcaab03';

  /// نسخه‌های شناخته‌شدهٔ کلاینت اندروید؛ سرور با UA برابر با همین بررسی
  /// می‌کند. نسخهٔ کارکرد ذخیره می‌شود تا دفعات بعد یک‌راسته باشد.
  static const _appVersions = ['4.5.2424', '4.4.2412', '4.3.2360'];

  static const _kSession = 'ws_session';
  static const _kCount = 'ws_count';
  static const _kKey = 'ws_key';
  static const _kAppVer = 'ws_appver';
  static const _kAutoUser = 'ws_auto_user';
  static const _kAutoPass = 'ws_auto_pass';
  static const _kAutoOn = 'ws_auto_on';

  static const configCounts = [6, 10, 15, 20];

  static WindscribeSession? _session;
  static bool _loaded = false;
  static int _hostIdx = 0;
  static String _appVersion = _appVersions.first;
  static String _secureToken = '';
  static String _secureTokenSig = '';
  static int _secureTokAt = 0;

  /// آخرین چلنج کپچا (اگر سرور داده باشد) تا صفحهٔ ورود اسلایدر را نشان دهد.
  static WindscribeNeedCaptcha? pendingCaptcha;

  static final ValueNotifier<String> stage = ValueNotifier<String>('');

  // ------------------------------------------------------------- حساب

  static WindscribeSession? get session {
    _load();
    return _session;
  }

  static bool get loggedIn => session != null;

  static void _load() {
    if (_loaded) return;
    _loaded = true;
    final ver = Store.getStr(_kAppVer).trim();
    if (_appVersions.contains(ver)) _appVersion = ver;
    try {
      final raw = Store.getStr(_kSession);
      if (raw.isNotEmpty) {
        _session =
            WindscribeSession.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      }
    } catch (_) {
      _session = null;
    }
  }

  static Future<void> _saveSession(WindscribeSession s) async {
    _session = s;
    await Store.setStr(_kSession, jsonEncode(s.toJson()));
  }

  static Future<void> logout() async {
    _session = null;
    await Store.setStr(_kSession, '');
    await forgetLogin();
  }

  // ------------------------------------------------------- تعداد کانفیگ

  static int get configCount {
    final n = int.tryParse(Store.getStr(_kCount)) ?? 0;
    return configCounts.contains(n) ? n : configCounts.first;
  }

  static Future<void> setConfigCount(int n) async {
    await Store.setStr(
        _kCount, '${configCounts.contains(n) ? n : configCounts.first}');
  }

  // ------------------------------------------------------ ورود خودکار
  // بعد از ثبت‌نام در سایت Windscribe لازم نباشد هر بار رمز زد؛ اطلاعات
  // ورود فقط روی همین دستگاه نگه داشته می‌شود.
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

  static const _kRateUntil = 'ws_rate_until';
  static const _kCfgAt = 'ws_cfg_at';

  /// ورود بیصدا هنگام باز شدن اپ. بعد از 707 «Rate limited» سرور Windscribe
  /// چند دقیقه هر تلاشی (حتی با توکن درست) را دوباره 707 میزند و شکستِ
  /// تلاشهای بعدی، کولداون را طولانیتر میکند. بنابراین قبل از هر ورود
  /// خودکار/دستی چک میکنیم که زمان کولداون تمام شده باشد.
  static bool get rateLimited =>
      Store.getInt(_kRateUntil, 0) > DateTime.now().millisecondsSinceEpoch;

  static Future<void> _noteRateLimit() async {
    await Store.setInt(
        _kRateUntil, DateTime.now().millisecondsSinceEpoch + 5 * 60 * 1000);
  }

  static String _rateWait() {
    final left = (Store.getInt(_kRateUntil, 0) -
            DateTime.now().millisecondsSinceEpoch) ~/
        60000;
    return left > 0 ? '$left دقیقه' : 'چند دقیقه';
  }

  /// تعداد کانفیگ‌های Windscribe که الان داخل اپ هستند.
  static int configOnDisk() {
    var n = 0;
    for (final c in Store.customConfigs) {
      if ('${c['id']}'.startsWith('windscribe-')) n++;
    }
    return n;
  }

  /// حداقل ۳۰ دقیقه بین دو تازه‌سازی خودکار فاصله بیفتد (جلوگیری از
  /// درخواست‌های پشت‌سرِ هم که سرور Windscribe را محدودیت می‌زند).
  static bool _canRefreshConfigs() =>
      DateTime.now().millisecondsSinceEpoch - Store.getInt(_kCfgAt, 0) >
      30 * 60 * 1000;

  static Future<void> _noteConfigRefresh() =>
      Store.setInt(_kCfgAt, DateTime.now().millisecondsSinceEpoch);

  /// ورود بیصدا هنگام باز شدن برنامه؛ تعداد کانفیگهای ساختهشده را
  /// برمیگرداند و null یعنی کاری انجام نشد.
  static Future<int?> autoLogin() async {
    if (!autoLoginOn || !hasSavedLogin || rateLimited) return null;
    if (session != null) {
      // نشست سالم ولی کانفیگ‌ها کمتر از تعداد انتخابی (مثلاً ورودِ قبلی
      // وسطِ کار قطع شده) → همین حالا بی‌صدا تازه شوند. قبلاً همینجا
      // return null می‌شد و کانفیگ‌ها هیچ‌وقت خودکار ساخته نمی‌شدند.
      if (configOnDisk() >= configCount || !_canRefreshConfigs()) return null;
      try {
        return await fetchConfigs();
      } catch (_) {
        return null;
      }
    }
    try {
      await login(savedUser, Store.getStr(_kAutoPass));
    } on WindscribeNeed2fa {
      return null;
    } on WindscribeException catch (e) {
      // رمز/ایمیل دیگر قبول نمی‌شود: اطلاعات ذخیره‌شده را پاک کن تا هر بار
      // باز شدن اپ یک تلاش ورودِ بیهوده نسوزاند و محدودیت 707 نگیرد.
      if (e.code == 702) await forgetLogin();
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

  // ------------------------------------------------------------- http

  static String _clientAuthHash() {
    final t = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return md5.convert(utf8.encode('$_secret$t')).toString();
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// خطای قابل‌نمایش از پاسخ سرور.
  static WindscribeException _apiError(int code, String msg) {
    switch (code) {
      case 702:
        return WindscribeException(code, 'نام کاربری یا رمز عبور اشتباه است');
      case 707:
        return WindscribeException(
            code, 'چند دقیقه بعد دوباره تلاش کنید (محدودیت تعداد ورود)');
      case 708:
        // سرور کپچا می‌خواهد (پاسخ AuthToken فیلد captcha دارد)؛ پیام قدیمی
        // «توکن نامعتبر» گمراه‌کننده بود چون کاربر هیچ راهی برای حلش نداشت.
        return WindscribeException(
            code, 'Windscribe تأیید امنیتی (کپچا) می‌خواهد — اسلایدر را کامل کن');
      case 1313:
        return WindscribeException(
            code, 'سقف کلیدهای WireGuard پر است؛ دوباره تلاش کنید');
      case 1311:
        return WindscribeException(
            code, 'کلید WireGuard نامعتبر است — دوباره وارد شوید');
      case 1312:
        return WindscribeException(
            code, 'خطا در رزرو آدرس WireGuard — دوباره تلاش کنید');
      case 1337:
        return WindscribeException(
            code, 'نسخهٔ کلاینت پشتیبانی نمی‌شود — اپ را به‌روز کنید');
      default:
        return WindscribeException(
            code, msg.isEmpty ? 'خطای Windscribe (کد $code)' : msg);
    }
  }

  /// یک درخواست API. فرمِ همهٔ درخواست‌ها platform/app_version/time/
  /// client_auth_hash را دارد (همان کار رسمی wsnet) و اگر نشست باشد
  /// Bearer هم می‌فرستد.
  static Future<Map<String, dynamic>> _req(
    String path, {
    Map<String, String> extra = const <String, String>{},
    bool assets = false,
    bool isLogin = false,
  }) async {
    var routes = NetRoute.order(upstreamRaw: NetRoute.upstreamRaw());
    NetError? conn;
    var torTried = false;
    final sw = Stopwatch()..start();

    while (true) {
      for (final route in routes) {
        final proxy =
            await NetRoute.findProxy(route, upstreamRaw: NetRoute.upstreamRaw());
        if (route == NetRoute.tor && proxy.isEmpty) continue;
        final hosts = assets ? <String>[_assets] : _hosts;
        for (var attempt = 0; attempt < hosts.length; attempt++) {
          if (route != NetRoute.tor && sw.elapsed > const Duration(seconds: 45)) {
            break;
          }
          final idx = assets ? 0 : (_hostIdx + attempt) % _hosts.length;
          final base = assets ? _assets : _hosts[idx];
          final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
          if (proxy.isNotEmpty) c.findProxy = (_) => proxy;
          try {
            final uri = Uri.parse('$base$path');
            // لیست سرور GET است؛ بقیهٔ درخواست‌ها POSTِ فرمی
            final rq = assets ? await c.getUrl(uri) : await c.postUrl(uri);
            // UA باید دقیقاً همین الگو باشد وگرنه 1337 برمی‌گردد.
            rq.headers.set(HttpHeaders.userAgentHeader,
                'Windscribe/$_appVersion (android)');
            if (!assets) {
              rq.headers.set(HttpHeaders.contentTypeHeader,
                  'application/x-www-form-urlencoded');
              final form = <String, String>{
                'platform': 'android',
                'app_version': _appVersion,
                'time': '${_now()}',
                'client_auth_hash': _clientAuthHash(),
                'session_type_id': '4',
                // سرور WgConfigs این را در خودِ فرم واجب می‌داند (خطای 501
                // «Mandatory arguments are missing»)؛ همراه با Bearer می‌فرستیم
                if (!isLogin && session != null)
                  'session_auth_hash': session!.token,
                ...extra,
              };
              if (!isLogin && session != null) {
                rq.headers.set(HttpHeaders.authorizationHeader,
                    'Bearer ${session!.token}');
              }
              rq.add(utf8.encode(form.entries
                  .map((e) =>
                      '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
                  .join('&')));
            }

            final resp = await rq.close().timeout(const Duration(seconds: 45));
            final text = await resp.transform(utf8.decoder).join();
            Map<String, dynamic> j;
            try {
              final v = jsonDecode(text);
              if (v is! Map<String, dynamic>) throw const FormatException();
              j = v;
            } catch (_) {
              // پاسخِ غیر JSON یعنی فایروال/صفحهٔ مسدودکننده وسط راه آمده؛
              // این یک خطای «مسیر» است نه خطای API، پس باید میزبان بعدی و
              // بعد Tor/پروکسی امتحان شود — نه اینکه کل ورود قرمز شود.
              throw _RouteFail(
                  'پاسخ نامعتبر از Windscribe (صفحهٔ مسدودکننده یا ناقص) — ادامهٔ تلاش از مسیر دیگر');
            }

            if (!assets) {
              _hostIdx = idx;
              NetRoute.pin(route);
            }
            stage.value = '';

            final errCode = (j['errorCode'] as num?)?.toInt();
            if (errCode != null && errCode != 0) {
              throw _apiError(errCode, '${j['errorMessage'] ?? ''}');
            }
            if (resp.statusCode >= 400) {
              throw WindscribeException(
                  resp.statusCode, 'پاسخ نامعتبر از سرور Windscribe');
            }
            return j;
          } on _RouteFail catch (e) {
            // مسیر بسته/صفحهٔ مسدود → میزبان یا مسیر بعدی
            conn = NetError(e.message);
          } on WindscribeException {
            // خطای واقعی API (رمز اشتباه، محدودیت، …) — مرحلهٔ کاریِ باقی‌مانده
            // باید پاک شود وگرنه پیام «در حال دریافت…» بعد از خطا روی صفحه می‌ماند.
            stage.value = '';
            rethrow;
          } on TimeoutException {
            conn = NetError('پاسخی از Windscribe نرسید — اتصال یا پروکسی را بررسی کنید');
          } on SocketException {
            NetRoute.markDead(route);
            conn = NetError('اتصال به Windscribe برقرار نشد — دامنه‌های Windscribe در شبکهٔ شما مسدود است');
          } on HandshakeException {
            NetRoute.markDead(route);
            conn = NetError('اتصال امن به Windscribe برقرار نشد');
          } on HttpException catch (e) {
            conn = NetError('اتصال به Windscribe برقرار نشد (${e.message})');
          } finally {
            c.close(force: true);
          }
        }
      }

      if (!torTried) {
        torTried = true;
        if (await NetRoute.startTor()) {
          routes = const <String>[NetRoute.tor];
          continue;
        }
      }
      stage.value = '';
      throw WindscribeException(
          -1, conn?.message ?? 'اتصال به Windscribe برقرار نشد');
    }
  }

  // ------------------------------------------------------------- ورود

  /// توکن امنیتی رسمی: همهٔ کلاینت‌های Windscribe قبل از `POST /Session`
  /// از `AuthToken/login` می‌گیرند و به‌صورت `secure_token` **به‌همراه
  /// `secure_token_sig`** می‌فرستند. امضای لازم:
  /// `sha256(secure_token + SIGNATURE_TOKEN)` — همان ثابتِ رسمی در
  /// `wsnet/src/settings.h` (`signatureToken()`).
  ///
  /// اگر سرور برای این آی‌پی/حساب کپچا بخواهد، پاسخ AuthToken فیلد
  /// `captcha` دارد (تصویر پس‌زمینه+تکه به‌صورت base64 و `top`). آن را در
  /// [pendingCaptcha] می‌گذاریم تا صفحهٔ ورود اسلایدر را نشان دهد؛ ارسال
  /// solution با همان توکن انجام می‌شود (تست زنده: بدون حل کپچا → 708).
  static Future<void> _fetchSecureToken(String user) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_secureToken.isNotEmpty && now - _secureTokAt < 10 * 60 * 1000) return;
    pendingCaptcha = null;
    try {
      // captcha_type=ascii مثل MooshVpn/wsnet: کپچای متنی (قابل نمایش و
      // تایپ توسط کاربر) به‌جای اسلایدر تصویری که داخل اپ حلش سخت است.
      final j = await _req('/AuthToken/login',
          isLogin: true,
          extra: <String, String>{
            'username': user.trim(),
            'captcha_type': 'ascii',
          });
      final d = j['data'];
      final tok = d is Map ? '${d['token'] ?? ''}' : '';
      if (tok.isNotEmpty) {
        _secureToken = tok;
        _secureTokenSig = _sha256('$tok$_signatureToken');
        _secureTokAt = now;
        final cap = d is Map ? d['captcha'] : null;
        if (cap is Map) {
          final bg = '${cap['background'] ?? ''}';
          final sl = '${cap['slider'] ?? ''}';
          final art = _decodeAsciiCaptcha('${cap['ascii_art'] ?? ''}');
          // فقط وقتی واقعاً چیزی برای حل هست چلنج ثبت کن.
          if ((art != null && art.trim().isNotEmpty) || bg.isNotEmpty) {
            pendingCaptcha = WindscribeNeedCaptcha(
              secureToken: tok,
              secureTokenSig: _secureTokenSig,
              asciiArt: art,
              backgroundB64: bg,
              sliderB64: sl,
              top: (cap['top'] as num?)?.toInt() ?? 0,
            );
          }
        }
      }
    } catch (_) {
      // بهترین تلاش؛ بدون توکن ادامه می‌دهیم
    }
  }

  /// `ascii_art` به‌صورت base64 می‌آید (همان‌طور که Android-App
  /// AccessibleCaptchaDialog با Base64.DEFAULT decode می‌کند). اگر decode
  /// متنِ خوانا با newline بدهد همان را برمی‌گردانیم وگرنه null.
  static String? _decodeAsciiCaptcha(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    try {
      final decoded = utf8.decode(base64.decode(t.replaceAll(RegExp(r'\s'), '')));
      final ok = decoded.isNotEmpty &&
          decoded.contains('\n') &&
          decoded.codeUnits.every((c) =>
              c == 10 || c == 13 || c == 9 || (c >= 32 && c < 127) || c > 0x9f);
      return ok ? decoded : t;
    } catch (_) {
      return t;
    }
  }

  /// همان `signatureToken()` کلاینت رسمی (wsnet/src/settings.h).
  static const String _signatureToken =
      'if_you_copy_this_you_might_die_a_painful_death';

  static String _sha256(String s) => sha256.convert(utf8.encode(s)).toString();

  /// ورود با ایمیل/رمز. نسخهٔ ناسازگار کلاینت (1337) را خودکار با نسخهٔ
  /// بعدی امتحان می‌کند و نسخهٔ کارکرد را ذخیره می‌کند.
  ///
  /// اگر سرور کپچا بخواهد و [captchaSolution] داده نشده باشد،
  /// [WindscribeNeedCaptcha] پرتاب می‌شود تا صفحهٔ ورود اسلایدر را نشان دهد؛
  /// بعد از حل، کاربر دوباره صدا می‌زند با:
  /// `login(user, pass, captchaSolution: '...', captchaTrailX: [...], captchaTrailY: [...])`
  /// (همان پارامترهای `buildCaptchaParams` در wsnet: secure_token/sign،
  /// captcha_solution و captcha_trail[x][i]/[y][i] با ۳ رقم اعشار.)
  static Future<WindscribeSession> login(String user, String pass,
      {String? totp,
      String? captchaSolution,
      List<double>? captchaTrailX,
      List<double>? captchaTrailY}) async {
    final startedVersion = _appVersion;
    var tried = 0;
    var tokenRetried = false;
    while (true) {
      tried++;
      try {
        // کلاینت‌های رسمی Windscribe قبل از /Session حتماً `secure_token` را از
        // AuthToken/login می‌گیرند؛ بدون آن سرور با 708 جواب می‌دهد (و پشت‌سرِ
        // زدن، محدودیت 707 هم می‌آید).
        await _fetchSecureToken(user);
        // کپچا لازم است اما حل داده نشده → به صفحهٔ ورود بگو اسلایدر نشان دهد.
        // (قبلاً بي‌حل ادامه می‌دادیم و کاربر فقط «توکن نامعتبر» می‌دید.)
        if (pendingCaptcha != null &&
            (captchaSolution == null || captchaSolution.isEmpty)) {
          throw pendingCaptcha!;
        }
        final extra = <String, String>{
          'username': user.trim(),
          'password': pass,
          if (_secureToken.isNotEmpty) 'secure_token': _secureToken,
          if (_secureTokenSig.isNotEmpty) 'secure_token_sig': _secureTokenSig,
          if (totp != null && totp.isNotEmpty) '2fa_code': totp,
          if (captchaSolution != null && captchaSolution.isNotEmpty)
            'captcha_solution': captchaSolution,
        };
        if (captchaTrailX != null && captchaTrailY != null) {
          final n = captchaTrailX.length < captchaTrailY.length
              ? captchaTrailX.length
              : captchaTrailY.length;
          for (var i = 0; i < n; i++) {
            extra['captcha_trail[x][$i]'] =
                captchaTrailX[i].toStringAsFixed(3);
            extra['captcha_trail[y][$i]'] =
                captchaTrailY[i].toStringAsFixed(3);
          }
        }
        final j = await _req('/Session', isLogin: true, extra: extra);
        final d = j['data'];
        final data = d is Map<String, dynamic> ? d : <String, dynamic>{};
        final token = '${data['session_auth_hash'] ?? ''}';
        if (token.isEmpty) {
          throw const WindscribeException(-1, 'پاسخ نامعتبر از Windscribe');
        }
        final s = WindscribeSession(
          token: token,
          username: '${data['username'] ?? user.trim()}',
          premium: data['is_premium'] == 1 || data['is_premium'] == true,
          userId: '${data['user_id'] ?? ''}',
        );
        await _saveSession(s);
        return s;
      } on WindscribeException catch (e) {
        // 707: سرور محدودیت زد؛ کولداون ۵ دقیقه میگیریم تا تلاشهای بعدی
        // دوباره همان خطا نخورند و اپ به جای پیام درست، گیج نشود.
        if (e.code == 707) {
          await _noteRateLimit();
          throw WindscribeException(
              707,
              'Windscribe محدودیت تعداد ورود زد؛ صبر کن '
              '${_rateWait()} و دوباره تلاش کن. (هر تلاش اضافه، محدودیت را طولانیتر میکند)');
        }
        // حسابِ دارای ۲ مرحلهای: پیام سرور را تشخیص بده و صفحهٔ کد را باز کن
        final m = e.message.toLowerCase();
        if (m.contains('2fa') ||
            m.contains('two-factor') ||
            m.contains('two factor') ||
            m.contains('verification code')) {
          throw const WindscribeNeed2fa();
        }
        // 708: کپچا/توکن لازم است. اگر حل کپچا داده نشده، دیگر بی‌حل تلاش
        // نکن (هر تلاش هم سهمیهٔ 707 را می‌سوزاند)؛ صفحه اسلایدر نشان می‌دهد.
        if (e.code == 708) {
          if (captchaSolution == null || captchaSolution.isEmpty) {
            final cap = pendingCaptcha;
            if (cap != null) throw cap;
            throw const WindscribeException(708,
                'Windscribe تأیید امنیتی (کپچا) می‌خواهد — اسلایدر را کامل کن');
          }
          // حل داده شده ولی رد شد → توکن تازه و یک تلاشِ دوباره از صفحه
          if (!tokenRetried) {
            tokenRetried = true;
            _secureToken = '';
            _secureTokenSig = '';
            _secureTokAt = 0;
            pendingCaptcha = null;
            continue;
          }
        }
        // 1337: نسخهٔ کلاینت نامعتبر → نسخهٔ بعدی فهرست را امتحان کن
        if (e.code == 1337 && tried < _appVersions.length) {
          final i = _appVersions.indexOf(_appVersion);
          _appVersion = _appVersions[(i < 0 ? 0 : i + 1) % _appVersions.length];
          if (_appVersion == startedVersion) rethrow;
          continue;
        }
        rethrow;
      }
    }
  }

  // ------------------------------------------------------------- کلیدها

  static Future<({String priv, String pub})> _keys() async {
    final raw = Store.getStr(_kKey);
    if (raw.isNotEmpty) {
      try {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        final priv = '${j['priv'] ?? ''}';
        final pub = '${j['pub'] ?? ''}';
        if (priv.isNotEmpty && pub.isNotEmpty) return (priv: priv, pub: pub);
      } catch (_) {
        // regenerate below
      }
    }
    final kp = await X25519().newKeyPair();
    final priv = base64.encode(await kp.extractPrivateKeyBytes());
    final pub = base64.encode((await kp.extractPublicKey()).bytes);
    await Store.setStr(_kKey, jsonEncode(<String, String>{
      'priv': priv,
      'pub': pub,
    }));
    return (priv: priv, pub: pub);
  }

  // ------------------------------------------------------ لیست سرورها

  /// رکوردهای قابل استفاده: هر گروهِ رایگانِ یک لوکیشن.
  static Future<
      List<
          ({
            String name,
            String country,
            String code,
            String host,
            String pub,
          })>> _groups() async {
    final cHash = _clientAuthHash();
    final premium = (session?.premium ?? false) ? 1 : 0;
    final j = await _req('/serverlist/mob-v2/$premium/$cHash', assets: true);
    final raw = j['data'];
    if (raw is! List || raw.isEmpty) {
      throw const WindscribeException(0, 'لیست سرورها خالی بود — دوباره تلاش کنید');
    }
    final out = <({
      String name,
      String country,
      String code,
      String host,
      String pub,
    })>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final loc = Map<String, dynamic>.from(item);
      final isPremiumLoc = loc['premium_only'] == 1;
      if (isPremiumLoc && premium == 0) continue;
      final country = '${loc['short_name'] ?? loc['name'] ?? ''}';
      final code = '${loc['country_code'] ?? ''}';
      final groups = loc['groups'];
      if (groups is! List) continue;
      for (final g0 in groups) {
        if (g0 is! Map) continue;
        final g = Map<String, dynamic>.from(g0);
        if (g['pro'] == 1 && premium == 0) continue;
        final pub = '${g['wg_pubkey'] ?? ''}';
        if (pub.isEmpty) continue;
        // آدرس سرور: اول IP مستقیم (بدون DNS) بعد نام دامنه
        String host = '';
        final nodes = g['nodes'];
        if (nodes is List && nodes.isNotEmpty && nodes.first is Map) {
          final n = Map<String, dynamic>.from(nodes.first as Map);
          host = '${n['ip3'] ?? n['ip'] ?? ''}';
        }
        if (host.isEmpty) host = '${g['wg_endpoint'] ?? ''}';
        if (host.isEmpty) continue;
        final city = '${g['city'] ?? ''}';
        final nick = '${g['nick'] ?? ''}';
        final name = city.isEmpty ? country : '$country · $city${nick.isEmpty ? '' : ' $nick'}';
        out.add((
          name: name,
          country: country,
          code: code,
          host: host,
          pub: pub,
        ));
      }
    }
    if (out.isEmpty) {
      throw const WindscribeException(
          0, 'سرور رایگانی برای این حساب پیدا نشد');
    }
    return out;
  }

  // ------------------------------------------------------------ کانفیگ

  /// دریافت تا [configCount] کانفیگ WireGuard و جایگزینی کانفیگ‌های قبلی
  /// Windscribe. تعداد کانفیگ‌های ساخته‌شده را برمی‌گرداند.
  static Future<int> fetchConfigs() async {
    final s = session;
    if (s == null) {
      throw const WindscribeException(-1, 'اول وارد حساب Windscribe شوید');
    }
    final count = configCount;
    final groups = await _groups();
    final keys = await _keys();

    // پس از یک درخواست، PresharedKey مشترک همهٔ سرورها (بهترین تلاش:
    // نبودنِ PSK فقط کیفیت رمزنگاری را پایین می‌آورد، نه ساخت کانفیگ را.)
    var psk = '';
    try {
      psk = await _initPsk(s, keys.pub);
    } catch (_) {
      psk = '';
    }

    // اولویت با کشورهای متنوع، بعد بقیه (تا به تعداد برسیم)
    final picked = <({String name, String country, String code, String host, String pub})>[];
    final seen = <String>{};
    for (final g in groups) {
      if (picked.length >= count) break;
      if (seen.add(g.country)) picked.add(g);
    }
    for (final g in groups) {
      if (picked.length >= count) break;
      if (!picked.contains(g)) picked.add(g);
    }

    for (final c in List<Map<String, dynamic>>.from(Store.customConfigs)) {
      final id = '${c['id']}';
      if (id.startsWith('windscribe-')) await Store.removeCustom(id);
    }

    var n = 0;
    for (final g in picked) {
      String address = '';
      try {
        address = await _connect(s, keys.pub, g.host);
      } on WindscribeException {
        // بعضی گروه‌ها فقط با نام دامنه رزرو می‌شوند
        continue;
      }
      if (address.isEmpty) continue;
      final name = 'Windscribe · ${g.name}';
      final link = 'wireguard://${keys.priv}@${g.host}:443'
          '?publickey=${Uri.encodeQueryComponent(g.pub)}'
          '${psk.isEmpty ? '' : '&presharedkey=${Uri.encodeQueryComponent(psk)}'}'
          '&address=${Uri.encodeQueryComponent(address)}'
          '#${Uri.encodeComponent(name)}';
      await Store.addCustom(<String, dynamic>{
        'id': 'windscribe-${g.country}-${n}',
        'name': name,
        'link': link,
        'protocol': 'wireguard',
        'transport': 'udp',
        'country': g.country,
        'code': g.code,
        'tier': s.premium ? 'plus' : 'free',
      });
      n++;
      // سرور بین درخواست‌های رزرو کمی استراحت می‌خواهد
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (n == 0) {
      throw const WindscribeException(
          0, 'هیچ سروری کلید WireGuard نساخت — دوباره تلاش کنید');
    }
    await _noteConfigRefresh();
    return n;
  }

  /// `POST /WgConfigs/init` → PresharedKey (اگر سرور کلید ساخت خودش را
  /// برگرداند از همان استفاده می‌کنیم).
  static Future<String> _initPsk(WindscribeSession s, String pub) async {
    final j = await _req('/WgConfigs/init', extra: <String, String>{
      'wg_pubkey': pub,
      'force_init': '1',
    });
    final d = j['data'];
    final cfg = d is Map ? d['config'] : null;
    if (cfg is Map) {
      return '${cfg['PresharedKey'] ?? ''}';
    }
    return '';
  }

  /// `POST /WgConfigs/connect` → آدرس IP داخلی رابط WireGuard.
  static Future<String> _connect(
      WindscribeSession s, String pub, String hostname) async {
    final j = await _req('/WgConfigs/connect', extra: <String, String>{
      'wg_pubkey': pub,
      'hostname': hostname,
    });
    final d = j['data'];
    final cfg = d is Map ? d['config'] : null;
    if (cfg is Map) {
      final addr = '${cfg['Address'] ?? ''}';
      if (addr.isNotEmpty) return addr;
    }
    return '';
  }
}

/// خطای سطح اتصال (مسیر بسته) — فقط برای پیام نهایی.
class NetError {
  NetError(this.message);
  final String message;
}

/// پاسخی که JSON نیست (صفحهٔ مسدودکننده/فایروال)؛ به‌جای خطای API باعث
/// امتحان میزبان یا مسیر بعدی (پروکسی/Tor) می‌شود.
class _RouteFail implements Exception {
  const _RouteFail(this.message);
  final String message;
  @override
  String toString() => message;
}
