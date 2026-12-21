import 'package:flutter/material.dart';

import '../net_route.dart';
import 'windscribe_api.dart';
import 'windscribe_captcha_widget.dart';
import 'windscribe_signup_page.dart';

/// ورود به حساب Windscribe و دریافت خودکار کانفیگ‌های WireGuard.
///
/// «ثبت‌نام رایگان» صفحهٔ ثبت‌نام را داخل خودِ اپ باز می‌کند تا ایمیل/رمزی
/// که کاربر تایپ می‌کند ذخیره شود و ورود (و ساخت کانفیگ) خودکار انجام شود؛
/// اگر WebView در دسترس نباشد در مرورگر سیستم باز می‌شود.
class WindscribeLoginPage extends StatefulWidget {
  const WindscribeLoginPage({super.key, this.onOpenProxy});

  /// باز کردن صفحهٔ پروکسی بالادستی (تنظیمات پیشرفته).
  final Future<void> Function()? onOpenProxy;

  @override
  State<WindscribeLoginPage> createState() => _WindscribeLoginPageState();
}

class _WindscribeLoginPageState extends State<WindscribeLoginPage>
    with WidgetsBindingObserver {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _totp = TextEditingController();
  bool _need2fa = false;
  bool _busy = false;
  bool _auto = false;
  bool _netFail = false;
  bool _rateFail = false;
  bool _captchaFail = false;
  WindscribeNeedCaptcha? _captcha;
  final TextEditingController _captchaCtl = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _auto = WindscribeApi.autoLoginOn;
    if (WindscribeApi.hasSavedLogin && _user.text.isEmpty) {
      _user.text = WindscribeApi.savedUser;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _user.dispose();
    _pass.dispose();
    _totp.dispose();
    _captchaCtl.dispose();
    super.dispose();
  }

  /// با برگشتن از مرورگر ثبت‌نام، فیلدها را با ایمیلِ احتمالی پر کن.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) setState(() {});
  }

  Future<void> _submit({
    bool viaOtherIp = false,
    String? captchaSolution,
    List<double>? trailX,
    List<double>? trailY,
  }) async {
    if (WindscribeApi.rateLimited && !viaOtherIp) {
      // محدودیت سرور با آیپی فعلی است؛ به‌جای قفلِ کامل، راه‌های دور زدن
      // (Tor / پروکسی = آیپی دیگر) را هم نشان بده تا کاربر بتواند همین حالا ادامه دهد.
      setState(() {
        _rateFail = true;
        _netFail = false;
        _error =
            'Windscribe چند دقیقه روی این آیپی محدودیت زد؛ با Tor یا پروکسی (آیپی دیگر) دوباره تلاش کن یا صبر کن تا کولداون تمام شود';
      });
      return;
    }
    if (_user.text.trim().isEmpty || _pass.text.isEmpty) {
      setState(() => _error = 'ایمیل و رمز عبور را وارد کنید');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _netFail = false;
      _rateFail = false;
      _captchaFail = false;
    });
    try {
      // اگر نشست از تلاش قبلی مانده باشد فقط کانفیگ‌ها را بگیر؛ دوباره زدنِ
      // /Session هدر دادنِ سهمیهٔ ورود است و سریعاً به 707 (محدودیت) می‌رسد.
      if (WindscribeApi.session == null) {
        await WindscribeApi.login(
          _user.text,
          _pass.text,
          totp: _need2fa ? _totp.text : null,
          captchaSolution: captchaSolution,
          captchaTrailX: trailX,
          captchaTrailY: trailY,
        );
      }
      if (_auto) {
        await WindscribeApi.saveLogin(_user.text, _pass.text);
      } else {
        await WindscribeApi.forgetLogin();
      }
      final n = await WindscribeApi.fetchConfigs();
      if (mounted) Navigator.pop(context, n);
    } on WindscribeNeedCaptcha catch (cap) {
      // سرور اسلایدر می‌خواهد؛ همان‌جا روی همین صفحه نشانش بده.
      setState(() {
        _captcha = cap;
        _busy = false;
        _error = null;
      });
    } on WindscribeNeed2fa {
      setState(() {
        _need2fa = true;
        _busy = false;
        _error = 'کد دو مرحله‌ای (TOTP) را وارد کنید';
      });
    } on WindscribeException catch (e) {
      setState(() {
        _busy = false;
        _error = e.message;
        _netFail = e.code == -1;
        _rateFail = e.code == 707;
        _captchaFail = e.code == 708;
        // حل رد شد → چلنج تازه را از سرور بگیر (توکن قبلی سوخته).
        if (e.code == 708) _captcha = WindscribeApi.pendingCaptcha;
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  /// تلاش دوباره از راه موتور Tor (پل‌های WebTunnel).
  Future<void> _retryViaTor() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await NetRoute.startTor();
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = 'Tor بالا نیامد: ${NetRoute.torError}';
      });
      return;
    }
    // Tor یک آیپی دیگر است؛ محدودیتِ آیپی قبلی دیگر صادق نیست.
    await _submit(viaOtherIp: true);
  }

  Future<void> _signup() async {
    // ثبت‌نام داخل اپ است؛ اگر ورود خودکار و ساخت کانفیگ انجام شد، همین
    // صفحه را با تعداد کانفیگ‌ها ببند تا پیام «N کانفیگ اضافه شد» نمایش داده شود.
    final n = await startWindscribeSignUp(context);
    if (!mounted) return;
    if (n != null) Navigator.pop(context, n);
  }

  InputDecoration _field(String label, IconData icon) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
        prefixIcon: Icon(icon, color: const Color(0xFF64748B), size: 18),
        filled: true,
        fillColor: const Color(0xFF0D1526),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF1E293B)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF22C55E), width: 1.4),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF060B16),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Color(0xFFE2E8F0)),
        title: const Text('ورود به Windscribe',
            style: TextStyle(color: Color(0xFFE2E8F0), fontSize: 17)),
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF0B1224), Color(0xFF060B16)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 430),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.shield_moon_outlined,
                        size: 46, color: Color(0xFF22C55E)),
                    const SizedBox(height: 10),
                    const Text(
                      'با ایمیل و رمز Windscribe وارد شو؛ کانفیگ‌های WireGuard '
                      'بهترین سرورهای رایگان خودکار ساخته و اضافه می‌شوند.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: Color(0xFF94A3B8), fontSize: 13, height: 1.7),
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      controller: _user,
                      keyboardType: TextInputType.emailAddress,
                      style: const TextStyle(
                          color: Color(0xFFE2E8F0), fontSize: 14),
                      decoration: _field('ایمیل', Icons.mail_outline),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _pass,
                      obscureText: true,
                      style: const TextStyle(
                          color: Color(0xFFE2E8F0), fontSize: 14),
                      decoration: _field('رمز عبور', Icons.lock_outline),
                    ),
                    if (_need2fa) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _totp,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(
                            color: Color(0xFFE2E8F0), fontSize: 14),
                        decoration: _field('کد دو مرحله‌ای', Icons.pin_outlined),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        style: const TextStyle(
                            color: Color(0xFFF87171), fontSize: 13, height: 1.5),
                      ),
                    ],
                    // کپچا (وقتی سرور 708 می‌دهد): متنی (ASCII) یا اسلایدر تصویری
                    if (_captcha != null && !_busy) ...[
                      const SizedBox(height: 12),
                      if (_captcha!.isAscii) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0B1A12),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFF15803D)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                'کد داخل تصویر متنی را وارد کن:',
                                style: TextStyle(
                                    color: Color(0xFFBBF7D0),
                                    fontSize: 12.5,
                                    height: 1.6),
                              ),
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF020617),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: SelectableText(
                                  _captcha!.asciiArt!.trimRight(),
                                  textDirection: TextDirection.ltr,
                                  style: const TextStyle(
                                    color: Color(0xFF86EFAC),
                                    fontFamily: 'monospace',
                                    fontSize: 14,
                                    height: 1.15,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _captchaCtl,
                                textDirection: TextDirection.ltr,
                                maxLength: 16,
                                style: const TextStyle(
                                    color: Color(0xFFE2E8F0), fontSize: 15),
                                decoration: _field('پاسخ کپچا', Icons.keyboard_alt_outlined),
                              ),
                              const SizedBox(height: 10),
                              FilledButton(
                                onPressed: () {
                                  final a = _captchaCtl.text.trim();
                                  if (a.isEmpty) return;
                                  _captcha = null;
                                  _submit(
                                    viaOtherIp: true,
                                    captchaSolution: a,
                                  );
                                },
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF16A34A),
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                                child: const Text('ارسال پاسخ و ورود',
                                    style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700)),
                              ),
                            ],
                          ),
                        ),
                      ] else
                        WindscribeCaptchaSolver(
                          key: ValueKey<String>(_captcha!.secureToken),
                          challenge: _captcha!,
                          onSolved: (solution, trailX, trailY) {
                            _captcha = null;
                            _submit(
                              viaOtherIp: true,
                              captchaSolution: solution,
                              trailX: trailX,
                              trailY: trailY,
                            );
                          },
                        ),
                      if (_captchaFail) ...[
                        const SizedBox(height: 6),
                        const Text(
                          'پاسخ درست نبود؛ کپچای تازه را حل کن.',
                          style: TextStyle(
                              color: Color(0xFFFCA5A5), fontSize: 12),
                        ),
                      ],
                    ],
                    // مرحلهٔ کاری حین اتصال (مثلاً بالا آوردن Tor)
                    ValueListenableBuilder<String>(
                      valueListenable: WindscribeApi.stage,
                      builder: (context, st, _) => st.isEmpty
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Row(
                                children: [
                                  const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Color(0xFF22C55E)),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      st,
                                      style: const TextStyle(
                                          color: Color(0xFF86EFAC),
                                          fontSize: 12.5,
                                          height: 1.5),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                    ),
                    if ((_netFail || _rateFail || _captchaFail) && !_busy) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0B1A12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFF15803D)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _rateFail
                                  ? 'ورود به Windscribe روی این آیپی محدود شد. '
                                      'Tor یا پروکسی یعنی آیپی دیگر؛ با آن دوباره تلاش کن:'
                                  : 'اتصال مستقیم به Windscribe در این شبکه بسته است. '
                                      'یکی از این دو مسیر را امتحان کن:',
                              style: const TextStyle(
                                  color: Color(0xFFBBF7D0),
                                  fontSize: 12.5,
                                  height: 1.6),
                            ),
                            const SizedBox(height: 10),
                            Row(children: [
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed: _retryViaTor,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF16A34A),
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(10)),
                                  ),
                                  icon: const Icon(Icons.shield_outlined,
                                      size: 16),
                                  label: const Text('اتصال از راه Tor',
                                      style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700)),
                                ),
                              ),
                              if (widget.onOpenProxy != null) ...[
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: () async {
                                      await widget.onOpenProxy!();
                                      // اگر پروکسی بالادستی تنظیم شده باشد، آیپی
                                      // عوض می‌شود پس محدودیت قبلی را نادیده بگیر.
                                      if (NetRoute.upstreamRaw().isNotEmpty &&
                                          mounted) {
                                        await _submit(viaOtherIp: true);
                                      }
                                    },
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFF86EFAC),
                                      side: const BorderSide(
                                          color: Color(0xFF22C55E)),
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 10),
                                      shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(10)),
                                    ),
                                    icon: const Icon(Icons.dns_outlined,
                                        size: 16),
                                    label: const Text('پروکسی',
                                        style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700)),
                                  ),
                                ),
                              ],
                            ]),
                          ],
                        ),
                      ),
                    ],
                    // ورود خودکار
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Icon(Icons.autorenew,
                            size: 16, color: Color(0xFF64748B)),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'ورود خودکار در دفعات بعد',
                            style: TextStyle(
                                color: Color(0xFF94A3B8), fontSize: 12.5),
                          ),
                        ),
                        Switch(
                          value: _auto,
                          onChanged: (v) async {
                            setState(() => _auto = v);
                            await WindscribeApi.setAutoLoginOn(v);
                            if (!v) await WindscribeApi.forgetLogin();
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF16A34A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Text('ورود و دریافت کانفیگ‌ها',
                              style: TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(height: 10),
                    TextButton.icon(
                      onPressed: _busy ? null : _signup,
                      icon: const Icon(Icons.person_add_alt_1_outlined,
                          size: 18, color: Color(0xFF94A3B8)),
                      label: const Text('ثبت‌نام رایگان',
                          style: TextStyle(
                              color: Color(0xFF94A3B8), fontSize: 14)),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _auto
                          ? 'رمز عبور فقط برای ورود ارسال می‌شود و اگر «ورود خودکار» '
                              'روشن باشد فقط روی همین دستگاه ذخیره می‌شود.'
                          : 'رمز عبور فقط برای همین یک ورود ارسال می‌شود و ذخیره نمی‌شود.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: Color(0xFF475569), fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
