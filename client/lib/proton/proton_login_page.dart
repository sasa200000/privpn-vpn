import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'proton_api.dart';

/// Open Proton's signup page in the EXTERNAL browser (captcha does not render
/// in webviews — same reasoning as the Firefox signup flow).
/// Returns true when the browser was actually opened.
Future<bool> startProtonSignUp(BuildContext context) async {
  final uri = Uri.parse('https://account.protonvpn.com/signup');
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    ok = false;
  }
  if (!ok && context.mounted) {
    await Clipboard.setData(ClipboardData(text: uri.toString()));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لینک ثبت‌نام در کلیپ‌بورد کپی شد')),
      );
    }
  }
  return ok;
}

/// Native SRP login for Proton + config fetch. Pops with the number of
/// configs created (int) on success.
class ProtonLoginPage extends StatefulWidget {
  const ProtonLoginPage({super.key, this.onOpenProxy});

  /// باز کردن صفحهٔ پروکسی بالادستی (در صفحهٔ تنظیمات پیشرفته).
  final Future<void> Function()? onOpenProxy;

  @override
  State<ProtonLoginPage> createState() => _ProtonLoginPageState();
}

class _ProtonLoginPageState extends State<ProtonLoginPage> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _totp = TextEditingController();
  bool _need2fa = false;
  bool _busy = false;
  bool _auto = false;
  bool _netFail = false; // مسیرِ شبکه بسته بود (اتصال/زمان‌سنجی)
  String? _error;
  String? _captchaUrl;
  String? _captchaToken;

  @override
  void initState() {
    super.initState();
    _auto = ProtonApi.autoLoginOn;
    if (ProtonApi.hasSavedLogin && _user.text.isEmpty) {
      _user.text = ProtonApi.savedUser; // پرکردن خودکار ایمیل ذخیره‌شده
    }
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    _totp.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_user.text.trim().isEmpty || _pass.text.isEmpty) {
      setState(() => _error = 'نام کاربری و رمز عبور را وارد کنید');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _netFail = false;
      _captchaUrl = null;
    });
    try {
      await ProtonApi.login(
        _user.text,
        _pass.text,
        totp: _need2fa ? _totp.text : null,
        hvToken: _captchaToken,
      );
      if (_auto) {
        await ProtonApi.saveLogin(_user.text, _pass.text);
      } else {
        await ProtonApi.forgetLogin();
      }
      final n = await ProtonApi.fetchConfigs();
      if (mounted) Navigator.pop(context, n);
    } on ProtonNeed2fa {
      setState(() {
        _need2fa = true;
        _busy = false;
        _error = 'کد دو مرحله‌ای (TOTP) را وارد کنید';
      });
    } on ProtonException catch (e) {
      setState(() {
        _busy = false;
        _error = e.message;
        _netFail = e.code == -1 || e.code == -2;
        _captchaUrl = e.verifyUrl;
        _captchaToken = e.verifyToken;
        if (e.code == 8003 || e.code == 10013) _need2fa = true;
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  /// تلاش دوباره از راه موتور Tor (پل‌های WebTunnel) که در شبکه‌های فیلترشده
  /// معمولاً تنها مسیر باز است.
  Future<void> _retryViaTor() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await ProtonApi.startTorRoute();
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = 'Tor بالا نیامد: ${ProtonApi.torError}';
      });
      return;
    }
    await _submit();
  }

  InputDecoration _field(String label, IconData icon) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Color(0xFF9CA3AF)),
        prefixIcon: Icon(icon, color: const Color(0xFF9CA3AF), size: 20),
        filled: true,
        fillColor: const Color(0xFF0F1420),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF233044)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF60A5FA)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF070B12),
      appBar: AppBar(
        backgroundColor: const Color(0xFF070B12),
        foregroundColor: Colors.white,
        title: const Text('ورود به Proton VPN'),
        elevation: 0,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'با اکانت Proton خودت وارد شو؛ کانفیگ‌های WireGuard به‌صورت خودکار ساخته و اضافه می‌شوند.',
                style: TextStyle(color: Color(0xFF9CA3AF), fontSize: 13, height: 1.6),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _user,
                enabled: !_busy,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.username],
                style: const TextStyle(color: Colors.white),
                decoration: _field('نام کاربری یا ایمیل', Icons.person_outline),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _pass,
                enabled: !_busy,
                obscureText: true,
                autofillHints: const [AutofillHints.password],
                style: const TextStyle(color: Colors.white),
                decoration: _field('رمز عبور', Icons.lock_outline),
              ),
              if (_need2fa) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _totp,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  maxLength: 8,
                  style: const TextStyle(color: Colors.white, letterSpacing: 4),
                  decoration: _field('کد دو مرحله‌ای (۶ رقمی)', Icons.shield_outlined)
                      .copyWith(counterText: ''),
                ),
              ],
              if (_captchaUrl != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2A1F0B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF92400E)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Proton کپچا خواست. دکمه را بزن، کپچا را در مرورگر حل کن و بعد دوباره وارد شو.',
                        style: TextStyle(color: Color(0xFFFBBF24), fontSize: 12.5, height: 1.6),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => launchUrl(Uri.parse(_captchaUrl!),
                                mode: LaunchMode.externalApplication),
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: const Text('باز کردن صفحهٔ کپچا'),
                      ),
                    ],
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: const TextStyle(color: Color(0xFFF87171), fontSize: 13, height: 1.5),
                ),
              ],
              // مرحلهٔ کاری (مثلاً «در حال بالا آوردن Tor…») حین اتصال
              ValueListenableBuilder<String>(
                valueListenable: ProtonApi.stage,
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
                                  strokeWidth: 2, color: Color(0xFF60A5FA)),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                st,
                                style: const TextStyle(
                                    color: Color(0xFF93C5FD),
                                    fontSize: 12.5,
                                    height: 1.5),
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
              // مسیرِ شبکه بسته بود: راه‌های دور زدن را همین‌جا پیشنهاد بده
              if (_netFail && !_busy) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF101A2E),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF1D4ED8)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'اتصال مستقیم به Proton در این شبکه بسته است. یکی از این دو مسیر را امتحان کن:',
                        style: TextStyle(
                            color: Color(0xFFBFDBFE),
                            fontSize: 12.5,
                            height: 1.6),
                      ),
                      const SizedBox(height: 10),
                      Row(children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _retryViaTor,
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF2563EB),
                              padding:
                                  const EdgeInsets.symmetric(vertical: 10),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                            ),
                            icon: const Icon(Icons.shield_outlined, size: 16),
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
                              onPressed: () => widget.onOpenProxy!(),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF93C5FD),
                                side: const BorderSide(
                                    color: Color(0xFF3B82F6)),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 10),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10)),
                              ),
                              icon: const Icon(Icons.dns_outlined, size: 16),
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
              // ورود خودکار: اطلاعات ورود فقط روی همین دستگاه ذخیره می‌شود
              const SizedBox(height: 14),
              Row(
                children: [
                  const Icon(Icons.autorenew, size: 16, color: Color(0xFF6B7280)),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'ورود خودکار در دفعات بعد',
                      style: TextStyle(color: Color(0xFF9CA3AF), fontSize: 12.5),
                    ),
                  ),
                  Switch(
                    value: _auto,
                    activeColor: const Color(0xFF2563EB),
                    onChanged: (v) async {
                      setState(() => _auto = v);
                      await ProtonApi.setAutoLoginOn(v);
                      if (!v) await ProtonApi.forgetLogin();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF2563EB),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('ورود و دریافت کانفیگ‌ها',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 10),
              TextButton(
                onPressed: _busy ? null : () => startProtonSignUp(context),
                child: const Text(
                  'حساب نداری؟ ثبت‌نام رایگان',
                  style: TextStyle(color: Color(0xFF60A5FA)),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _auto
                    ? 'رمز عبور فقط یک‌بار برای ورود SRP ارسال می‌شود و اگر «ورود خودکار» روشن باشد فقط روی همین دستگاه ذخیره می‌شود؛ هر وقت خواستی با خاموش کردنش پاک می‌شود.'
                    : 'رمز عبور فقط برای همین یک ورود SRP ارسال می‌شود و هیچ‌جا ذخیره نمی‌شود.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF4B5563), fontSize: 11.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
