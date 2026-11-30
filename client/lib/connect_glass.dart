import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'api.dart';
import 'store.dart';
import 'vpn_service.dart';

const Color _kBlue = Color(0xFF3D7BFF);
const Color _kCyan = Color(0xFF33B5FF);
const Color _kGreen = Color(0xFF29E07F);

enum _GS { hidden, connecting, verifying, ok, fail }

class ConnectGlassOverlay extends StatefulWidget {
  const ConnectGlassOverlay({super.key});

  @override
  State<ConnectGlassOverlay> createState() => _ConnectGlassOverlayState();
}

class _ConnectGlassOverlayState extends State<ConnectGlassOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(seconds: 10));
  Timer? _tick;
  Timer? _hide;
  Timer? _verifyTimeout;
  _GS _gs = _GS.hidden;
  String _failMsg = '';
  double _bar = 0;
  DateTime? _t0;
  Phase _last = VpnService.I.status.value.phase;

  @override
  void initState() {
    super.initState();
    VpnService.I.status.addListener(_onStatus);
    VpnService.I.health.addListener(_onHealth);
    if (_last == Phase.connecting) _begin();
  }

  @override
  void dispose() {
    VpnService.I.status.removeListener(_onStatus);
    VpnService.I.health.removeListener(_onHealth);
    _tick?.cancel();
    _hide?.cancel();
    _verifyTimeout?.cancel();
    _loop.dispose();
    super.dispose();
  }

  void _begin() {
    _hide?.cancel();
    _verifyTimeout?.cancel();
    _t0 = DateTime.now();
    _gs = _GS.connecting;
    _bar = 0;
    _loop.repeat();
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!mounted || _gs != _GS.connecting) return;
      final s = DateTime.now().difference(_t0!).inMilliseconds / 1000.0;
      final v = min(0.9, 0.9 * (1 - exp(-s / 11)));
      if (v > _bar) setState(() => _bar = v);
    });
  }

  void _verify() {
    _tick?.cancel();
    final h = VpnService.I.health.value;
    if (h == 1) return _success();
    if (h == 2) return _fail('اتصال پایدار نیست؛ اینترنت از تونل عبور نمی‌کند');
    setState(() {
      _gs = _GS.verifying;
      _bar = 0.95;
    });
    _verifyTimeout?.cancel();
    _verifyTimeout = Timer(const Duration(seconds: 25), () {
      if (mounted && _gs == _GS.verifying) _fail('پینگ/داده‌ای از تونل برنگشت');
    });
  }

  void _success() {
    _tick?.cancel();
    _verifyTimeout?.cancel();
    setState(() {
      _gs = _GS.ok;
      _bar = 1.0;
    });
    _hide = Timer(const Duration(milliseconds: 1100), _close);
  }

  void _fail(String why) {
    _tick?.cancel();
    _verifyTimeout?.cancel();
    if (!mounted) return;
    setState(() {
      _gs = _GS.fail;
      _failMsg = why;
    });
    _hide?.cancel();
    _hide = Timer(const Duration(milliseconds: 4200), _close);
  }

  void _close() {
    if (!mounted) return;
    _loop.stop();
    setState(() => _gs = _GS.hidden);
  }

  void _onHealth() {
    if (_gs != _GS.verifying) return;
    final h = VpnService.I.health.value;
    if (h == 1) {
      _success();
    } else if (h == 2) {
      _fail('اتصال پایدار نیست؛ اینترنت از تونل عبور نمی‌کند');
    }
  }

  void _onStatus() {
    final ph = VpnService.I.status.value.phase;
    if (ph == _last) return;
    final prev = _last;
    _last = ph;
    if (ph == Phase.connecting) {
      if (mounted) setState(_begin);
    } else if (prev == Phase.connecting && _gs == _GS.connecting) {
      if (ph == Phase.on) {
        _verify();
      } else {
        _fail('اتصال برقرار نشد');
      }
    } else if (ph == Phase.off && (_gs == _GS.verifying || _gs == _GS.ok)) {
      _fail('اتصال قطع شد');
    }
  }

  @override
  Widget build(BuildContext context) {
    final show = _gs != _GS.hidden;
    return IgnorePointer(
      ignoring: !show,
      child: AnimatedOpacity(
        opacity: show ? 1 : 0,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOut,
        child: AnimatedScale(
          scale: show ? 1 : 0.94,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          child: _card(),
        ),
      ),
    );
  }

  Widget _failBody() {
    const red = Color(0xFFFF5A5F);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      const SizedBox(height: 6),
      Container(
        width: 62,
        height: 62,
        decoration: BoxDecoration(shape: BoxShape.circle, color: red.withOpacity(0.14), border: Border.all(color: red.withOpacity(0.55), width: 1.6)),
        child: const Icon(Icons.close_rounded, color: red, size: 38),
      ),
      const SizedBox(height: 12),
      const Text('وصل نشد', style: TextStyle(color: red, fontSize: 20, fontWeight: FontWeight.w900)),
      const SizedBox(height: 6),
      Text(_failMsg, textAlign: TextAlign.center, style: TextStyle(color: Colors.white.withOpacity(0.85), fontSize: 12.5, height: 1.5)),
      const SizedBox(height: 8),
    ]);
  }

  int? _pingMs() {
    for (final r in VpnService.I.pingResults.value.reversed) {
      if (Api.validPing(r.ms)) return r.ms;
    }
    final id = '${Store.config.value?['id'] ?? ''}';
    final v = id.isEmpty ? null : VpnService.I.pingCache[id];
    return (v != null && Api.validPing(v)) ? v : null;
  }

  Widget _rows() {
    return AnimatedBuilder(
      animation: Listenable.merge([VpnService.I.status, VpnService.I.geo, VpnService.I.pingResults, VpnService.I.pingCacheRev]),
      builder: (_, __) {
        final on = VpnService.I.status.value.phase == Phase.on;
        final geo = VpnService.I.geo.value;
        final ms = _pingMs();
        final settled = _gs == _GS.ok;
        final place = geo == null ? null : '${geo.flag}  ${geo.country.isEmpty ? geo.code : geo.country}';
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          decoration: BoxDecoration(color: const Color(0xFF0E1630), borderRadius: BorderRadius.circular(24)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _row(Icons.lock_rounded, 'تونل رمزگذاری‌شده', on ? 'فعال' : null, on),
            _row(Icons.hub_rounded, 'زمان پاسخ', ms != null ? '$ms میلی‌ثانیه' : (settled ? '—' : null), ms != null || settled),
            _row(Icons.public_rounded, 'موقعیت جدید', place ?? (settled ? '—' : null), place != null || settled),
          ]),
        );
      },
    );
  }

  Widget _row(IconData ic, String label, String? value, bool done) {
    const green = Color(0xFF29E07F);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(children: [
        Icon(ic, color: const Color(0xFF9DB4FF), size: 24),
        const SizedBox(width: 12),
        Expanded(child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 15.5, fontWeight: FontWeight.w600))),
        if (value != null) ...[
          Flexible(child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800))),
          const SizedBox(width: 10),
        ],
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: done
              ? Container(
                  key: const ValueKey('d'),
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: green.withOpacity(0.18)),
                  child: const Icon(Icons.check_rounded, color: green, size: 18),
                )
              : const SizedBox(key: ValueKey('w'), width: 26, height: 26, child: Padding(padding: EdgeInsets.all(3), child: CircularProgressIndicator(strokeWidth: 2.6, color: Color(0xFF6C8CFF)))),
        ),
      ]),
    );
  }

  Widget _card() {
    final fail = _gs == _GS.fail;
    final accent = fail ? const Color(0xFFFF5A5F) : _kBlue;
    final ok = _gs == _GS.ok;
    final title = _gs == _GS.verifying
        ? 'در حال بررسی پایداری و پینگ'
        : ok
            ? 'اتصال پایدار است'
            : 'در حال آماده‌سازی اتصال شما';
    final sub = ok ? 'همه‌چیز آماده است' : 'در برنامه بمانید؛ خروج از برنامه اتصال را قطع می‌کند';
    final mq = MediaQuery.of(context);
    final cardW = min(400.0, max(250.0, mq.size.width * 0.88));
    final maxH = max(240.0, (mq.size.height - mq.padding.vertical) * 0.9);
    final panelH = min(240.0, cardW * 0.62);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: cardW, maxHeight: maxH),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(32),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(32),
                color: const Color(0xF2182440),
                border: Border.all(color: (fail ? accent : Colors.white).withOpacity(fail ? 0.6 : 0.14), width: 1.2),
                boxShadow: [BoxShadow(color: accent.withOpacity(0.30), blurRadius: 36, spreadRadius: -6)],
              ),
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: fail
                    ? _failBody()
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(24),
                          child: SizedBox(
                            height: panelH,
                            width: double.infinity,
                            child: Stack(children: [
                              Positioned.fill(
                                child: DecoratedBox(
                                  decoration: const BoxDecoration(color: Color(0xFF0E1630)),
                                  child: RepaintBoundary(
                                    child: AnimatedBuilder(
                                      animation: _loop,
                                      builder: (_, __) => CustomPaint(painter: _RocketPainter(_loop.value * 10.0, ok, _bar)),
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 22,
                                right: 22,
                                bottom: 16,
                                child: SizedBox(
                                  height: 14,
                                  child: LayoutBuilder(builder: (_, c) {
                                    final x = c.maxWidth * _bar.clamp(0.0, 1.0).toDouble();
                                    final col = ok ? _kGreen : _kBlue;
                                    return Stack(clipBehavior: Clip.none, alignment: Alignment.centerLeft, children: [
                                      Container(height: 5, decoration: BoxDecoration(color: Colors.white.withOpacity(0.16), borderRadius: BorderRadius.circular(5))),
                                      Container(
                                        height: 5,
                                        width: x,
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(5),
                                          gradient: LinearGradient(colors: ok ? const [_kGreen, Color(0xFF7BF5B0)] : const [_kBlue, _kCyan]),
                                          boxShadow: [BoxShadow(color: col.withOpacity(0.8), blurRadius: 9)],
                                        ),
                                      ),
                                      Positioned(
                                        left: max(0.0, x - 7),
                                        child: Container(
                                          width: 14,
                                          height: 14,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: Colors.white,
                                            border: Border.all(color: col, width: 3),
                                            boxShadow: [BoxShadow(color: col.withOpacity(0.7), blurRadius: 8)],
                                          ),
                                        ),
                                      ),
                                    ]);
                                  }),
                                ),
                              ),
                            ]),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Directionality(
                          textDirection: TextDirection.rtl,
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 300),
                              child: Text(
                                title,
                                key: ValueKey(title),
                                textAlign: TextAlign.center,
                                style: TextStyle(color: ok ? _kGreen : Colors.white, fontSize: 21, height: 1.3, fontWeight: FontWeight.w900),
                              ),
                            ),
                            const SizedBox(height: 16),
                            _rows(),
                            const SizedBox(height: 16),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              child: Text(
                                sub,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.white.withOpacity(0.62), fontSize: 14, height: 1.7, fontWeight: FontWeight.w500),
                              ),
                            ),
                          ]),
                        ),
                      ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

double _seg(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0).toDouble();
double _ease(double x) => x * x * (3 - 2 * x);

/// صحنه‌ی موشک (چرخه‌ی ۱۰ ثانیه‌ای، بدون پرش در تکرار): ستاره‌های در حال عبور، خطوط سرعت، ابر، حلقه‌ی گردان،
/// موشک با شعله‌ی زنده و ذرات، و با موفقیت حلقه‌های سبز.
class _RocketPainter extends CustomPainter {
  final double t; // ثانیه 0..10
  final bool ok;
  final double prog;
  _RocketPainter(this.t, this.ok, this.prog);

  static final List<List<double>> _stars = () {
    final r = Random(11);
    return [for (var i = 0; i < 46; i++) [r.nextDouble(), r.nextDouble(), 0.6 + r.nextDouble() * 1.3, r.nextDouble() * 6.28, (1 + r.nextInt(2)).toDouble()]];
  }();
  static final List<List<double>> _streaks = () {
    final r = Random(5);
    return [for (var i = 0; i < 9; i++) [r.nextDouble(), r.nextDouble(), 0.6 + r.nextDouble() * 0.8]];
  }();

  double _cyc(double perSec) => (t * perSec) % 1.0; // perSec*10 باید عدد صحیح باشد

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final c = Offset(w / 2, h * 0.47);
    final R = min(w * 0.36, h * 0.44);

    // ستاره‌ها (آرام پایین می‌آیند تا حس صعود بدهند)
    for (final s in _stars) {
      final y = ((s[1] + (t / 10) * s[4]) % 1.0) * h;
      final tw = 0.3 + 0.7 * (0.5 + 0.5 * sin(2 * pi * t * 0.4 + s[3]));
      final o = Offset(s[0] * w, y);
      canvas.drawCircle(o, s[2] * 0.85, Paint()..color = Colors.white.withOpacity(0.6 * tw));
      if (s[2] > 1.5) {
        final l = s[2] * 3.2;
        final pp = Paint()..strokeWidth = 0.8..color = _kCyan.withOpacity(0.5 * tw);
        canvas.drawLine(o.translate(-l, 0), o.translate(l, 0), pp);
        canvas.drawLine(o.translate(0, -l), o.translate(0, l), pp);
      }
    }

    // دایره‌ی پشت موشک + درخشش
    canvas.drawCircle(c, R * 1.25, Paint()..color = _kBlue.withOpacity(0.20)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 26));
    canvas.drawCircle(c, R, Paint()..shader = ui.Gradient.radial(c.translate(0, -R * 0.3), R * 1.2, [const Color(0xFF1B2C66), const Color(0xFF0B1330)]));
    canvas.drawCircle(c, R, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.4..color = _kCyan.withOpacity(0.35));

    // حلقه‌ی گردان خط‌چین
    final ringR = R * 1.12;
    final rot = 2 * pi * t / 10;
    final dash = Paint()..style = PaintingStyle.stroke..strokeWidth = 2..strokeCap = StrokeCap.round..color = _kCyan.withOpacity(0.55);
    for (var k = 0; k < 10; k++) {
      canvas.drawArc(Rect.fromCircle(center: c, radius: ringR), rot + k * 2 * pi / 10, 0.2, false, dash);
    }
    // ماهواره‌ی چرخان
    final oa = 2 * pi * t / 5;
    final op = c + Offset(cos(oa), sin(oa) * 0.9) * (R * 1.12);
    canvas.drawCircle(op, 8, Paint()..color = _kCyan.withOpacity(0.5)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
    canvas.drawCircle(op, 2.8, Paint()..color = Colors.white);

    // پالس‌های رادار از زیر موشک
    for (var k = 0; k < 3; k++) {
      final ph = (_cyc(0.3) + k / 3) % 1.0;
      canvas.drawCircle(c, R * (0.4 + 0.9 * ph), Paint()..style = PaintingStyle.stroke..strokeWidth = 1.2..color = (ok ? _kGreen : _kCyan).withOpacity((1 - ph) * 0.25));
    }

    // خطوط سرعت داخل دایره
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: R)));
    for (final s in _streaks) {
      final ph = (_cyc(0.8) + s[1]) % 1.0;
      final x = c.dx - R * 0.8 + s[0] * R * 1.6;
      final y = c.dy - R + ph * R * 2.4;
      final len = 14 + 22 * s[2];
      canvas.drawLine(Offset(x, y), Offset(x, y - len), Paint()..strokeWidth = 1.6..strokeCap = StrokeCap.round..shader = ui.Gradient.linear(Offset(x, y), Offset(x, y - len), [Colors.white.withOpacity(0.55), Colors.white.withOpacity(0)]));
    }
    canvas.restore();

    // ابرها
    for (var k = 0; k < 2; k++) {
      final ph = (_cyc(0.2) + k * 0.5) % 1.0;
      final cx = w * 1.25 - ph * w * 1.6;
      final cy = h * (k == 0 ? 0.72 : 0.58);
      final cl = Paint()..color = const Color(0xFF2B3C6E).withOpacity(0.75);
      final sc = k == 0 ? 1.0 : 0.7;
      canvas.drawCircle(Offset(cx, cy), 15 * sc, cl);
      canvas.drawCircle(Offset(cx + 18 * sc, cy + 4 * sc), 19 * sc, cl);
      canvas.drawCircle(Offset(cx + 40 * sc, cy + 6 * sc), 13 * sc, cl);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(cx - 14 * sc, cy + 4 * sc, 66 * sc, 16 * sc), Radius.circular(8 * sc)), cl);
    }

    // موشک
    final hr = h * 0.50;
    final wr = hr * 0.44;
    final bob = sin(pi * t) * 4 - (prog * 6);
    final shake = sin(2 * pi * t * 4.0) * 0.6;
    canvas.save();
    canvas.translate(c.dx + shake, c.dy + bob);
    _flame(canvas, hr, wr);
    _rocket(canvas, hr, wr);
    canvas.restore();

    // موفقیت: حلقه‌های سبز
    if (ok) {
      for (var k = 0; k < 2; k++) {
        final ph = (_cyc(0.4) + k * 0.5) % 1.0;
        canvas.drawCircle(c, R * (0.5 + 0.9 * ph), Paint()..style = PaintingStyle.stroke..strokeWidth = 2.4..color = _kGreen.withOpacity((1 - ph) * 0.7));
      }
    }
  }

  void _flame(Canvas canvas, double hr, double wr) {
    final f = 0.82 + 0.18 * sin(2 * pi * t * 3.7) + 0.08 * sin(2 * pi * t * 2.3);
    final boost = ok ? 1.5 : 1.0;
    final L = hr * 0.5 * f * boost;
    final y0 = hr * 0.38;
    final outer = Path()
      ..moveTo(-wr * 0.24, y0)
      ..quadraticBezierTo(-wr * 0.30, y0 + L * 0.65, 0, y0 + L)
      ..quadraticBezierTo(wr * 0.30, y0 + L * 0.65, wr * 0.24, y0)
      ..close();
    canvas.drawPath(outer, Paint()..color = const Color(0xFFFF8A2B).withOpacity(0.55)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10));
    canvas.drawPath(outer, Paint()..shader = ui.Gradient.linear(Offset(0, y0), Offset(0, y0 + L), [const Color(0xFFFFD25A), const Color(0xFFFF6A2B), const Color(0x00FF3A1E)], const [0.0, 0.6, 1.0]));
    final li = L * 0.55;
    final inner = Path()
      ..moveTo(-wr * 0.11, y0)
      ..quadraticBezierTo(-wr * 0.14, y0 + li * 0.6, 0, y0 + li)
      ..quadraticBezierTo(wr * 0.14, y0 + li * 0.6, wr * 0.11, y0)
      ..close();
    canvas.drawPath(inner, Paint()..color = const Color(0xFFFFF3C4));
    // ذرات دود و جرقه
    for (var k = 0; k < 16; k++) {
      final ph = (_cyc(1.6) + k / 16) % 1.0;
      final y = y0 + L * 0.3 + ph * hr * 1.0;
      final x = sin(k * 2.3 + 2 * pi * t * 3) * wr * 0.28 * ph;
      final r = (1 - ph) * 3.6 + 0.4;
      canvas.drawCircle(Offset(x, y), r, Paint()..color = Color.lerp(const Color(0xFFFFB347), const Color(0xFF8FA3D6), ph)!.withOpacity((1 - ph) * 0.65));
    }
  }

  void _rocket(Canvas canvas, double hr, double wr) {
    final body = Path()
      ..moveTo(0, -hr / 2)
      ..cubicTo(wr * 0.66, -hr * 0.30, wr * 0.56, hr * 0.05, wr * 0.5, hr * 0.30)
      ..lineTo(-wr * 0.5, hr * 0.30)
      ..cubicTo(-wr * 0.56, hr * 0.05, -wr * 0.66, -hr * 0.30, 0, -hr / 2)
      ..close();
    // بال‌ها
    for (final sx in const [-1.0, 1.0]) {
      final fin = Path()
        ..moveTo(sx * wr * 0.46, -hr * 0.02)
        ..quadraticBezierTo(sx * wr * 1.15, hr * 0.10, sx * wr * 1.0, hr * 0.36)
        ..lineTo(sx * wr * 0.5, hr * 0.30)
        ..close();
      canvas.drawPath(fin, Paint()..color = const Color(0xFF3D63D8));
      canvas.drawPath(fin, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = Colors.white.withOpacity(0.25));
    }
    // نازل
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(-wr * 0.27, hr * 0.29, wr * 0.27, hr * 0.39), const Radius.circular(3)), Paint()..color = const Color(0xFF5B6B96));
    // بدنه
    canvas.drawPath(body, Paint()..shader = ui.Gradient.linear(Offset(-wr * 0.5, 0), Offset(wr * 0.5, 0), [const Color(0xFFFFFFFF), const Color(0xFFD5DCF5)]));
    canvas.save();
    canvas.clipPath(body);
    canvas.drawRect(Rect.fromLTRB(-wr, -hr / 2, wr, -hr * 0.22), Paint()..color = const Color(0xFF4A72E8));
    canvas.drawRect(Rect.fromLTRB(wr * 0.2, -hr / 2, wr, hr * 0.4), Paint()..color = const Color(0xFF8CA0D8).withOpacity(0.22));
    canvas.restore();
    canvas.drawPath(body, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = Colors.white.withOpacity(0.5));
    // پنجره
    final wc = Offset(0, -hr * 0.02);
    final wrad = wr * 0.28;
    canvas.drawCircle(wc, wrad + 3.5, Paint()..color = const Color(0xFF1E2F6B));
    canvas.drawCircle(wc, wrad, Paint()..shader = ui.Gradient.radial(wc.translate(-wrad * 0.3, -wrad * 0.3), wrad * 1.4, [const Color(0xFF5FA8FF), const Color(0xFF0E1A48)]));
    canvas.drawCircle(wc, wrad + 3.5, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.6..color = _kCyan.withOpacity(0.8));
    canvas.drawArc(Rect.fromCircle(center: wc, radius: wrad * 0.7), pi * 1.1, pi * 0.5, false, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.8..strokeCap = StrokeCap.round..color = Colors.white.withOpacity(0.75));
    // خط سبز
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(0, hr * 0.17), width: wr * 0.15, height: hr * 0.14), const Radius.circular(4)), Paint()..color = _kGreen..maskFilter = const MaskFilter.blur(BlurStyle.solid, 1.2));
  }

  @override
  bool shouldRepaint(covariant _RocketPainter old) => old.t != t || old.ok != ok || old.prog != prog;
}
