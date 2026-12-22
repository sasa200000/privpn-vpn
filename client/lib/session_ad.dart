import 'dart:async';

import 'package:flutter/material.dart';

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

/// صفحهٔ تبلیغ: کاربر ۱۰ ثانیه تبلیغ می‌بیند تا ۳۰ دقیقه وقت اضافه بگیرد.
/// هر بار که باز شود یک تبلیغ تازه است؛ محدودیتی در تعداد دفعات نیست و
/// وقت به مهلت فعلی اضافه می‌شود (هر چقدر تبلیغ ببیند بیشتر می‌شود).
class AdPage extends StatefulWidget {
  const AdPage({super.key});

  @override
  State<AdPage> createState() => _AdPageState();
}

class _AdPageState extends State<AdPage> {
  static const _adSec = 10;
  int _left = _adSec;
  Timer? _t;
  bool _done = false;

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
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              height: 260,
              width: double.infinity,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: const LinearGradient(colors: [Color(0xFF1D4ED8), Color(0xFF7C3AED)], begin: Alignment.topLeft, end: Alignment.bottomRight),
              ),
              child: Stack(children: [
                Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.campaign_rounded, color: Colors.white, size: 64),
                    const SizedBox(height: 12),
                    const Text('این جای تبلیغ است', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    Text('اینجا بنر/ویدیوی اسپانسر نمایش داده می‌شود',
                        style: TextStyle(color: Colors.white.withOpacity(0.85), fontSize: 12.5)),
                  ]),
                ),
                Positioned(
                  top: 10,
                  left: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                    child: Text(_done ? 'تبلیغ تمام شد' : '$_left ثانیه', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 16),
            Text(
              _done
                  ? 'وقت اضافه آماده است — هر بار که تبلیغ ببینی ${Store.adRewardMinutes} دقیقه به ساعتت اضافه می‌شود'
                  : 'تا پایان تبلیغ صبر کن تا ${Store.adRewardMinutes} دقیقه وقت اضافه بگیری',
              textAlign: TextAlign.center,
              style: TextStyle(color: p.sub, fontSize: 13, height: 1.7),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: !_done
                    ? null
                    : () async {
                        await Store.extendSession();
                        if (mounted) Navigator.pop(context, true);
                      },
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF29E07F), foregroundColor: Colors.black, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                child: Text('دریافت ${Store.adRewardMinutes} دقیقه وقت اضافه', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('بعداً', style: TextStyle(color: p.sub)),
            ),
          ]),
        ),
      ),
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
