import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_windows/webview_windows.dart' as ww;

import 'windscribe_api.dart';

/// آدرس ثبت‌نام Windscribe.
const String kWindscribeSignupUrl = 'https://windscribe.com/signup';

/// خواندن ایمیل و رمز از فرمِ ثبت‌نام داخل صفحه. هر ورودیِ ایمیل/رمز را
/// پیدا می‌کند (بدون وابستگی به کلاس/نام خاص) و به صورت JSON برمی‌گرداند.
const String _probeJs = r'''
(() => {
  const mail = document.querySelector(
      'input[type=email], input[autocomplete=email], input[name*="mail" i], input[id*="mail" i]');
  const pass = document.querySelector(
      'input[type=password], input[autocomplete*="password" i]');
  const e = mail && mail.value ? mail.value.trim() : '';
  const p = pass && pass.value ? pass.value : '';
  return JSON.stringify([e, p]);
})()
''';

String _asText(dynamic v) {
  var s = '${v ?? ''}'.trim();
  if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) {
    try {
      s = jsonDecode(s) as String;
    } catch (_) {}
  }
  return s;
}

/// ثبت‌نام Windscribe داخل خودِ اپ.
///
/// کاربر ایمیل و رمز را داخل همین صفحه تایپ می‌کند؛ به‌محض اینکه هر دو وارد
/// شدند (و صفحه از ثبت‌نام بیرون رفت یا دکمه زده شد) اپ خودش وارد حساب
/// می‌شود و کانفیگ‌ها را می‌سازد — یعنی «ثبت‌نام کردی ← ورود خودکار».
///
/// تعداد کانفیگ‌های ساخته‌شده را برمی‌گرداند؛ null یعنی کاری انجام نشد.
Future<int?> startWindscribeSignUp(BuildContext context) async {
  final n = await Navigator.push<int>(
    context,
    MaterialPageRoute(builder: (_) => const WindscribeSignupPage()),
  );
  return n;
}

class WindscribeSignupPage extends StatefulWidget {
  const WindscribeSignupPage({super.key});

  @override
  State<WindscribeSignupPage> createState() => _WindscribeSignupPageState();
}

class _WindscribeSignupPageState extends State<WindscribeSignupPage> {
  ww.WebviewController? _windows;
  StreamSubscription<ww.LoadingState>? _loadingSub;
  wf.WebViewController? _view;
  Timer? _probe;
  bool _loading = true;
  bool _busy = false;
  bool _done = false;
  String? _error;
  String _user = '';
  String _pass = '';
  String _lastUrl = '';

  bool get _hasCreds => _user.isNotEmpty && _pass.isNotEmpty;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  @override
  void dispose() {
    _probe?.cancel();
    _loadingSub?.cancel();
    _windows?.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      if (Platform.isWindows) {
        try {
          await ww.WebviewController.initializeEnvironment();
        } on PlatformException {
          // محیط WebView2 قبلاً ساخته شده است.
        }
        final c = ww.WebviewController();
        await c.initialize();
        await c.setBackgroundColor(Colors.white);
        await c.setPopupWindowPolicy(ww.WebviewPopupWindowPolicy.sameWindow);
        _loadingSub = c.loadingState.listen((s) {
          if (!mounted) return;
          if (s == ww.LoadingState.navigationCompleted) {
            setState(() => _loading = false);
            _afterNav();
          }
        });
        await c.loadUrl(kWindscribeSignupUrl);
        if (!mounted) {
          await c.dispose();
          return;
        }
        setState(() => _windows = c);
      } else {
        late final wf.WebViewController c;
        c = wf.WebViewController()
          ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
          ..setNavigationDelegate(wf.NavigationDelegate(
            onPageStarted: (u) => _lastUrl = u,
            onPageFinished: (u) {
              _lastUrl = u;
              if (mounted) setState(() => _loading = false);
              _afterNav();
            },
            onWebResourceError: (e) {
              if (mounted && (e.isForMainFrame ?? true)) {
                setState(() => _error =
                    'سایت ثبت‌نام باز نشد؛ VPN یا فیلترشکن را روشن کن یا از «باز کردن در مرورگر» استفاده کن.');
              }
            },
          ))
          ..loadRequest(Uri.parse(kWindscribeSignupUrl));
        if (mounted) setState(() => _view = c);
      }
      _probe = Timer.periodic(const Duration(milliseconds: 700),
          (_) => unawaited(_readForm()));
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'صفحه ثبت‌نام باز نشد: $e');
      }
    }
  }

  /// بعد از هر ناوبری: اگر از صفحهٔ ثبت‌نام بیرون رفتیم و اطلاعات کامل است،
  /// یعنی ثبت‌نام انجام شد → خودکار ورود.
  void _afterNav() {
    if (_done || _busy || !_hasCreds) return;
    final u = _lastUrl.toLowerCase();
    if (u.isEmpty || u.contains('signup')) return;
    if (u.contains('windscribe.com')) {
      _autoLogin();
    }
  }

  Future<void> _readForm() async {
    if (_done || _busy) return;
    try {
      dynamic raw;
      if (_windows != null) {
        raw = await _windows!.executeScript(_probeJs);
      } else if (_view != null) {
        // runJavaScript در webview_flutter مقدار برنمی‌گرداند؛ برای خواندن
        // مقدار فرم باید runJavaScriptReturningResult استفاده شود.
        raw = await _view!.runJavaScriptReturningResult(_probeJs);
      }
      if (raw == null) return;
      final s = _asText(raw);
      if (!s.startsWith('[')) return;
      final v = jsonDecode(s);
      if (v is! List || v.length < 2) return;
      final u = '${v[0]}'.trim();
      final p = '${v[1]}';
      if ((u.isNotEmpty && u != _user) || (p.isNotEmpty && p != _pass)) {
        if (mounted) {
          setState(() {
            if (u.isNotEmpty) _user = u;
            if (p.isNotEmpty) _pass = p;
          });
        } else {
          if (u.isNotEmpty) _user = u;
          if (p.isNotEmpty) _pass = p;
        }
      }
    } catch (_) {
      // صفحه هنوز آماده نیست؛ در تایمر بعدی دوباره
    }
  }

  /// ورود خودکار با همان اطلاعاتی که کاربر داخل فرم ثبت‌نام تایپ کرده.
  Future<void> _autoLogin() async {
    if (_busy || !_hasCreds) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await WindscribeApi.saveLogin(_user, _pass);
      if (WindscribeApi.session == null) {
        await WindscribeApi.login(_user, _pass);
      }
      final n = await WindscribeApi.fetchConfigs();
      _done = true;
      if (mounted) Navigator.pop(context, n);
    } on WindscribeNeed2fa {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'این حساب کد دو مرحله‌ای دارد؛ از «ورود با اکانت» وارد شو.';
        });
      }
    } on WindscribeException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.code == 707
              ? 'Windscribe چند دقیقه محدودیت زد؛ چند دقیقه بعد از همین صفحه دوباره بزن.'
              : 'ورود خودکار نشد: ${e.message}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'ورود خودکار نشد: $e';
        });
      }
    }
  }

  Future<void> _openInBrowser() async {
    var ok = false;
    try {
      ok = await launchUrl(Uri.parse(kWindscribeSignupUrl),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok && mounted) {
      setState(() => _error = 'مرورگر باز نشد: $kWindscribeSignupUrl');
    }
  }

  void _reload() {
    setState(() {
      _error = null;
      _loading = true;
    });
    _windows?.loadUrl(kWindscribeSignupUrl);
    _view?.loadRequest(Uri.parse(kWindscribeSignupUrl));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final web = _windows != null
        ? ww.Webview(_windows!)
        : _view != null
            ? wf.WebViewWidget(controller: _view!)
            : null;
    return Scaffold(
      backgroundColor: const Color(0xFF060B16),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Color(0xFFE2E8F0)),
        title: const Text('ثبت‌نام Windscribe',
            style: TextStyle(color: Color(0xFFE2E8F0), fontSize: 17)),
        actions: [
          IconButton(
              tooltip: 'باز کردن در مرورگر',
              onPressed: _openInBrowser,
              icon: const Icon(Icons.open_in_new_rounded,
                  color: Color(0xFF94A3B8), size: 20)),
          IconButton(
              tooltip: 'بارگذاری دوباره',
              onPressed: _reload,
              icon: const Icon(Icons.refresh_rounded,
                  color: Color(0xFF94A3B8), size: 20)),
        ],
      ),
      body: Column(
        children: [
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (_error != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: const Color(0xFF2A1620),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF7F1D1D))),
              child: Text(_error!,
                  style:
                      const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13)),
            ),
          if (_hasCreds && !_busy && !_done)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: const Color(0xFF0B1A12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF15803D))),
              child: Text(
                'ایمیل و رمز پیدا شد ($_user) — با ثبت‌نام، ورود خودکار انجام می‌شود.',
                style: const TextStyle(
                    color: Color(0xFFBBF7D0), fontSize: 12.5, height: 1.5),
              ),
            ),
          Expanded(
            child: web ??
                Center(
                  child: Text(
                    'WebView در این سیستم‌عامل در دسترس نیست؛ در مرورگر باز کن.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: theme.hintColor, fontSize: 13),
                  ),
                ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: FilledButton.icon(
                onPressed: _busy
                    ? null
                    : _hasCreds
                        ? _autoLogin
                        : _openInBrowser,
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : Icon(
                        _hasCreds
                            ? Icons.login_rounded
                            : Icons.open_in_new_rounded,
                        size: 18),
                label: Text(
                  _busy
                      ? 'در حال ورود خودکار و ساخت کانفیگ…'
                      : _hasCreds
                          ? 'ثبت‌نام کردم — ورود خودکار'
                          : 'باز کردن در مرورگر',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF16A34A),
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
