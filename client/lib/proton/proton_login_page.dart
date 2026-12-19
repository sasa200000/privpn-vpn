import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'proton_api.dart';

/// Open Proton's signup page in the EXTERNAL browser (captcha does not render
/// in webviews — same reasoning as the Firefox signup flow).
Future<void> startProtonSignUp(BuildContext context) async {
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
}

/// Native SRP login for Proton + config fetch. Pops with the number of
/// configs created (int) on success.
class ProtonLoginPage extends StatefulWidget {
  const ProtonLoginPage({super.key});

  @override
  State<ProtonLoginPage> createState() => _ProtonLoginPageState();
}

class _ProtonLoginPageState extends State<ProtonLoginPage> {
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _totp = TextEditingController();
  bool _need2fa = false;
  bool _busy = false;
  String? _error;
  String? _captchaUrl;
  String? _captchaToken;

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
    });
    try {
      await ProtonApi.login(
        _user.text,
        _pass.text,
        totp: _need2fa ? _totp.text : null,
        hvToken: _captchaToken,
      );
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
              const SizedBox(height: 20),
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
              const Text(
                'رمز عبور فقط برای همین یک ورود SRP ارسال می‌شود و هیچ‌جا ذخیره نمی‌شود.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF4B5563), fontSize: 11.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
