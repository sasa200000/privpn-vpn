import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;

import 'store.dart';

/// مهلت جلسهٔ ۳۰ دقیقه‌ای: هر ثانیه مانده را به روز می‌کند و در پایان
/// (صفر شدن) [onExpire] را صدا می‌زند. فقط یک نمونه در کل اپ لازم است.
class SessionClock {
  SessionClock._();

  static final ValueNotifier<int> leftSec = ValueNotifier<int>(0);
  static Timer? _t;
  static VoidCallback? onExpire;
  static bool _expiredFired = false;

  static void start({VoidCallback? onExpire}) {
    SessionClock.onExpire = onExpire ?? SessionClock.onExpire;
    _expiredFired = false;
    _t?.cancel();
    _tick();
    _t = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  static void stop() {
    _t?.cancel();
    _t = null;
  }

  static void _tick() {
    final left = Store.sessionLeftSec;
    leftSec.value = left;
    if (left != 0 || _expiredFired) return;
    if (Store.sessionDeadline.value == 0) return;
    _expiredFired = true;
    onExpire?.call();
  }

  static String fmt(int sec) {
    final m = sec ~/ 60;
    final s = sec % 60;
    if (m >= 60) {
      final h = m ~/ 60;
      return '$h:${(m % 60).toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

/// آدرس تبلیغ (لینک HTML) از تنظیمات اپ خوانده می‌شود
/// ([Store.adUrl])؛ در WebView باز می‌شود و روی دسکتاپ در مرورگر.

/// صفحهٔ تبلیغ: تبلیغ واقعی از [Store.adUrl] نمایش داده می‌شود و بعد از
/// [adSec] ثانیه دکمهٔ دریافت وقت باز می‌شود.
///
/// هر بار که باز شود یک تبلیغ تازه است؛ محدودیتی در تعداد دفعات نیست و
/// وقت به مهلت فعلی اضافه می‌شود (هر چقدر تبلیغ ببیند بیشتر می‌شود).
class AdPage extends StatefulWidget {
  const AdPage({super.key, this.onReward});

  /// بعد از دیدن تبلیغ و زدن دکمه، وقت اضافه را ثبت می‌کند.
  final Future<void> Function()? onReward;

  @override
  State<AdPage> createState() => _AdPageState();
}

class _AdPageState extends State<AdPage> {
  static const adSec = 10;
  int _left = adSec;
  Timer? _t;
  bool _done = false;
  wf.WebViewController? _view;
  String? _viewError;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _left--);
      if (_left <= 0) {
        t.cancel();
        setState(() => _done = true);
      }
    });
    if (Platform.isAndroid || Platform.isIOS) _initWebView();
  }

  void _initWebView() {
    try {
      final c = wf.WebViewController()
        ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
        ..setBackgroundColor(const Color(0xFF060B16))
        ..setNavigationDelegate(wf.NavigationDelegate(
          onWebResourceError: (e) {
            if (e.isForMainFrame == true && mounted) {
              setState(() => _viewError = e.description);
            }
          },
        ))
        ..loadRequest(Uri.parse(Store.adUrl));
      if (mounted) setState(() => _view = c);
    } catch (e) {
      if (mounted) setState(() => _viewError = '$e');
    }
  }

  Future<void> _openBrowser() async {
    try {
      await launchUrl(Uri.parse(Store.adUrl), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _claim() async {
    if (widget.onReward != null) {
      await widget.onReward!();
    } else {
      await Store.extendSession();
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: p.text),
        title: Text('وقت اضافه', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 17)),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: p.border.withOpacity(0.8)),
                color: const Color(0xFF060B16),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(children: [
                Positioned.fill(child: _adContent()),
                Positioned(
                  top: 10,
                  left: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(20)),
                    child: Text(_done ? 'تبلیغ تمام شد' : '$_left ثانیه',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            _done
                ? 'وقت اضافه آماده است — هر بار که تبلیغ ببینی ${Store.adRewardMinutes} دقیقه به ساعتت اضافه می‌شود'
                : 'تا پایان تبلیغ صبر کن تا ${Store.adRewardMinutes} دقیقه وقت اضافه بگیری',
            textAlign: TextAlign.center,
            style: TextStyle(color: p.sub, fontSize: 12.5, height: 1.7),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              onPressed: !_done ? null : _claim,
              style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF29E07F),
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              child: Text('دریافت ${Store.adRewardMinutes} دقیقه وقت اضافه',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('بعداً', style: TextStyle(color: p.sub)),
          ),
        ]),
      ),
    );
  }

  Widget _adContent() {
    final view = _view;
    if (view != null) return wf.WebViewWidget(controller: view);
    // تبلیغ آنلاین در دسترس نیست (دسکتاپ یا خطای WebView): تبلیغ داخلی.
    return const PrivpnAd();
  }
}

/// تبلیغ داخلی Privpn: بدون اینترنت هم کار می‌کند (وقتی تبلیغ آنلاین باز
/// نشد یا روی دسکتاپ). انیمیشن چرخان با رنگ‌های رقص نور و جمله‌های کوتاه
/// که هر چند ثانیه عوض می‌شوند.
class PrivpnAd extends StatefulWidget {
  const PrivpnAd({super.key});

  @override
  State<PrivpnAd> createState() => _PrivpnAdState();
}

class _PrivpnAdState extends State<PrivpnAd> with SingleTickerProviderStateMixin {
  static const _msgs = <String>[
    'Privpn VPN · سریع و بدون محدودیت',
    'چند موتور اتصال، بهترین مسیر خودکار',
    'با دیدن تبلیغ، وقت اتصال بیشتری بگیر',
    'بی‌دردسر وصل شو، بی‌دردسر بمون',
  ];
  static const _colors = <Color>[
    Color(0xFF29E07F), Color(0xFF33B5FF), Color(0xFF8E5BFF),
    Color(0xFFFF4FA3), Color(0xFFFFA726),
  ];
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 6))..repeat();
  int _i = 0;

  @override
  void initState() {
    super.initState();
    _c.addListener(() {
      final i = (_c.value * _msgs.length).floor() % _msgs.length;
      if (i != _i && mounted) setState(() => _i = i);
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = _c.value;
        final c1 = _colors[(t * _colors.length).floor() % _colors.length];
        final c2 = _colors[((t * _colors.length).floor() + 2) % _colors.length];
        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [c1.withOpacity(0.35), const Color(0xFF060B16), c2.withOpacity(0.35)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Transform.rotate(
                angle: t * 6.2832,
                child: Container(
                  width: 92,
                  height: 92,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: c1, width: 3),
                    boxShadow: [BoxShadow(color: c2.withOpacity(0.6), blurRadius: 24)],
                  ),
                  child: const Icon(Icons.bolt_rounded, color: Colors.white, size: 46),
                ),
              ),
              const SizedBox(height: 18),
              Text('Privpn VPN',
                  style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: 1)),
              const SizedBox(height: 10),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 350),
                child: Text(
                  _msgs[_i],
                  key: ValueKey<int>(_i),
                  textDirection: TextDirection.rtl,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: c1, fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: 16),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var k = 0; k < _colors.length; k++)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _colors[(k + (_c.value * 5).floor()) % _colors.length],
                    ),
                  ),
              ]),
            ]),
          ),
        );
      },
    );
  }
}

/// بنر شمارش معکوس که در صفحهٔ خانه زیر سوئیچ اتصال نمایش داده می‌شود.
class SessionBanner extends StatefulWidget {
  const SessionBanner({super.key, this.onOpenAd});

  final Future<void> Function()? onOpenAd;

  @override
  State<SessionBanner> createState() => _SessionBannerState();
}

class _SessionBannerState extends State<SessionBanner> {
  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    return ValueListenableBuilder<int>(
      valueListenable: SessionClock.leftSec,
      builder: (context, left, _) {
        final active = Store.sessionDeadline.value > 0;
        if (!active) return const SizedBox.shrink();
        final warn = left <= 120;
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: p.card,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: (warn ? Colors.redAccent : const Color(0xFF29E07F)).withOpacity(0.5)),
            ),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Row(children: [
                Icon(Icons.timer_outlined, color: warn ? Colors.redAccent : const Color(0xFF29E07F), size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    left == 0 ? 'وقت اتصال تمام شد' : 'زمان باقی‌ماندهٔ اتصال: ${SessionClock.fmt(left)}',
                    style: TextStyle(color: warn ? Colors.redAccent : p.text, fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton(
                  onPressed: widget.onOpenAd,
                  style: TextButton.styleFrom(foregroundColor: const Color(0xFF29E07F), padding: const EdgeInsets.symmetric(horizontal: 8)),
                  child: Text('+${Store.adRewardMinutes} دقیقه (تبلیغ)',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }
}
