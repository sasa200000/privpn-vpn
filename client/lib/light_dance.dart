import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'store.dart';

/// ============================================================
///  PRIVPN — افکت‌های «رقص نور»
///  یک ویجت تزئینی که دور هر ویجت فرزندش یک هاله‌ی رنگین‌کمانی
///  می‌سازد و رنگش را مدام (هر ثانیه) عوض می‌کند.
///  با کلید 'light_dance_on' در تنظیمات خاموش/روشن می‌شود.
/// ============================================================

/// رنگ‌های رنگین‌کمانی که هاله بین‌شان چرخش می‌کند.
const List<Color> kDanceColors = [
  Color(0xFFFF3DF0), // magenta
  Color(0xFFFF9A3C), // orange
  Color(0xFFFFE94D), // yellow canary
  Color(0xFF39FF9E), // green
  Color(0xFF35E8FF), // cyan
  Color(0xFF3D7BFF), // blue
  Color(0xFF9B4DFF), // violet
];

/// آیا رقص نور روشن است؟ (از استور، با پیش‌فرض روشن)
bool lightDanceEnabled() => Store.getBool('light_dance_on', true);

/// شکل‌های مختلف رقص نور (در تنظیمات پیشرفته انتخاب می‌شود)
const List<String> kDanceModeLabels = [
  'رنگین‌کمان چرخشی',
  'نبض نور',
  'مدار نورانی',
  'بازوهای رنگی',
  'هلال نرم',
];
const List<int> kDanceModeValues = [0, 1, 2, 3, 4];

/// حالت انتخاب‌شدهٔ رقص نور (0 = رنگین‌کمانی، پیش‌فرض)
int lightDanceMode() => Store.getInt('light_dance_mode', 0);

/// رنگ وسطی بین دو رنگ طیف در لحظهٔ t (بین 0 تا 1)
Color danceColorAt(double t) {
  final x = t * kDanceColors.length;
  final i = x.floor() % kDanceColors.length;
  final j = (i + 1) % kDanceColors.length;
  return Color.lerp(kDanceColors[i], kDanceColors[j], x - x.floor())!;
}

/// دکوراسیون حلقهٔ رقص نور دور دکمهٔ اتصال — بسته به حالت انتخابی شکل عوض می‌شود.
Decoration danceRingDecoration({
  required int mode,
  required double t,
  required double radius,
  double glowBlur = 24,
  double width = 7,
}) {
  final c = danceColorAt(t);
  final rot = GradientRotation(t * 2 * math.pi);
  switch (mode) {
    case 1: // نبض نور
      final k = math.sin(t * 2 * math.pi) * 0.5 + 0.5;
      return BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: c.withOpacity(0.30 + 0.65 * k), width: width * 0.6),
        boxShadow: [BoxShadow(color: c.withOpacity(0.18 + 0.6 * k), blurRadius: glowBlur * (0.4 + 1.0 * k), spreadRadius: 1 + 5 * k)],
      );
    case 2: // مدار نورانی (دنباله‌دار)
      return BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: SweepGradient(
          colors: [c.withOpacity(0), c.withOpacity(0.10), c.withOpacity(0.55), c.withOpacity(1), c.withOpacity(0)],
          stops: const [0, 0.5, 0.72, 0.88, 1],
          transform: rot,
        ),
        boxShadow: [BoxShadow(color: c.withOpacity(0.55), blurRadius: glowBlur * 0.8, spreadRadius: 3)],
      );
    case 3: // بازوهای رنگی
      final seg = <Color>[];
      for (final e in kDanceColors) {
        seg.add(e);
        seg.add(e.withOpacity(0.12));
      }
      return BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: SweepGradient(colors: [...seg, seg[0]], transform: rot),
        boxShadow: [BoxShadow(color: c.withOpacity(0.45), blurRadius: glowBlur * 0.6, spreadRadius: 2)],
      );
    case 4: // هلال نرم
      return BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: SweepGradient(
          colors: [c.withOpacity(0.12), c, c.withOpacity(0.12), c],
          transform: rot,
        ),
        boxShadow: [BoxShadow(color: c.withOpacity(0.32), blurRadius: glowBlur * 0.5, spreadRadius: 1)],
      );
    default: // 0 — رنگین‌کمان کامل (پیش‌فرض)
      return BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: SweepGradient(colors: [...kDanceColors, kDanceColors[0]], transform: rot),
        boxShadow: [BoxShadow(color: c.withOpacity(0.6), blurRadius: glowBlur, spreadRadius: 4)],
      );
  }
}

/// حلقه/هاله‌ی رنگین متحرک دور یک فرزند.
/// [size] ابعاد ناحیه، [glowWidth] ضخامت هاله، [interval] مدت یک چرخه‌ی رنگی.
class LightDanceBorder extends StatefulWidget {
  final Widget child;
  final double size;
  final double glowWidth;
  final double radius;
  final Duration interval;
  final bool enabled;
  const LightDanceBorder({
    super.key,
    required this.child,
    this.size = 88,
    this.glowWidth = 4,
    this.radius = 44,
    this.interval = const Duration(seconds: 1),
    this.enabled = true,
  });

  @override
  State<LightDanceBorder> createState() => _LightDanceBorderState();
}

class _LightDanceBorderState extends State<LightDanceBorder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(vsync: this, duration: widget.interval)
    ..repeat();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return AnimatedBuilder(
      animation: _ctl,
      builder: (_, __) {
        final t = _ctl.value;
        final c0 = kDanceColors[(t * kDanceColors.length).floor() % kDanceColors.length];
        final c1 = kDanceColors[(t * kDanceColors.length).floor() % kDanceColors.length + 1];
        final mix = t * kDanceColors.length - (t * kDanceColors.length).floor();
        final col = Color.lerp(c0, c1, mix)!;
        return Container(
          width: widget.size,
          height: widget.size,
          padding: EdgeInsets.all(widget.glowWidth + 3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(color: col.withOpacity(0.9), blurRadius: 20, spreadRadius: 2),
              BoxShadow(color: col.withOpacity(0.4), blurRadius: 38, spreadRadius: 5),
            ],
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: col.withOpacity(0.95), width: widget.glowWidth),
            ),
            child: widget.child,
          ),
        );
      },
    );
  }
}

/// خط پایانی که رنگش هر ثانیه در تمام طیف می‌چرخد (برای دور حاشیه‌ی کارت‌ها).
class DancingBorderBox extends StatefulWidget {
  final Widget child;
  final double radius;
  final double width;
  final Duration interval;
  final bool enabled;
  const DancingBorderBox({
    super.key,
    required this.child,
    this.radius = 20,
    this.width = 2.5,
    this.interval = const Duration(seconds: 1),
    this.enabled = true,
  });

  @override
  State<DancingBorderBox> createState() => _DancingBorderBoxState();
}

class _DancingBorderBoxState extends State<DancingBorderBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(vsync: this, duration: widget.interval)
    ..repeat();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return AnimatedBuilder(
      animation: _ctl,
      builder: (_, __) {
        final t = _ctl.value;
        final mode = lightDanceMode();
        final col = danceColorAt(t);
        var w = widget.width;
        var blur = 14.0;
        var op = 0.55;
        if (mode == 1) {
          final k = math.sin(t * 2 * math.pi) * 0.5 + 0.5;
          op = 0.18 + 0.62 * k;
          w = widget.width * (0.7 + 0.8 * k);
          blur = 8 + 18 * k;
        } else if (mode == 2) {
          op = 0.85;
          blur = 22;
          w = widget.width * 1.5;
        } else if (mode == 3) {
          op = 0.7;
          blur = 10;
          w = widget.width * 1.25;
        } else if (mode == 4) {
          op = 0.38;
          blur = 24;
        }
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            border: Border.all(color: mode == 4 ? col.withOpacity(0.75) : col, width: w),
            boxShadow: [
              BoxShadow(color: col.withOpacity(op), blurRadius: blur, spreadRadius: 1),
            ],
          ),
          child: widget.child,
        );
      },
    );
  }
}

/// پیش‌زندهٔ زندهٔ شکل رقص نور برای صفحهٔ تنظیمات:
/// همان حلقه‌ای که دور دکمهٔ اتصال می‌افتد، اینجا هم دیده می‌شود تا
/// با عوض کردن «شکل رقص نور» بلافاصله تفاوت را ببینی.
class LightDancePreview extends StatefulWidget {
  final double width;
  final double height;
  final Duration interval;
  const LightDancePreview({
    super.key,
    this.width = 172,
    this.height = 62,
    this.interval = const Duration(seconds: 1),
  });

  @override
  State<LightDancePreview> createState() => _LightDancePreviewState();
}

class _LightDancePreviewState extends State<LightDancePreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctl =
      AnimationController(vsync: this, duration: widget.interval)..repeat();

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.height / 2;
    Widget ring(double t) => Container(
          width: widget.width,
          height: widget.height,
          padding: const EdgeInsets.all(7),
          decoration: danceRingDecoration(
            mode: lightDanceMode(),
            t: t,
            radius: r,
            glowBlur: 22,
            width: 5,
          ),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(r - 7),
              gradient: const LinearGradient(
                  colors: [Color(0xFF0A1646), Color(0xFF050A26)]),
              border: Border.all(color: Colors.white.withOpacity(0.65), width: 1.6),
            ),
            child: Center(
              child: Text(
                'Connected',
                style: TextStyle(
                  color: danceColorAt(t),
                  fontSize: 14,
                  letterSpacing: 0.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        );

    // رقص نور خاموش است → همان حلقه را ثابت و کم‌رنگ نشان بده
    if (!lightDanceEnabled()) return Opacity(opacity: 0.4, child: ring(0));
    return AnimatedBuilder(
      animation: _ctl,
      builder: (_, __) => ring(_ctl.value),
    );
  }
}

/// «نمودار زنده‌ی موج دریا» — موجی که بالا/پایین می‌رود و هر ثانیه رنگش عوض می‌شود.
class OceanWave extends StatefulWidget {
  final double width;
  final double height;
  final Color bg;
  final bool enabled;
  const OceanWave({
    super.key,
    this.width = double.infinity,
    this.height = 96,
    this.bg = const Color(0xFF070A1A),
    this.enabled = true,
  });

  @override
  State<OceanWave> createState() => _OceanWaveState();
}

class _OceanWaveState extends State<OceanWave> with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(vsync: this, duration: const Duration(seconds: 1))
    ..repeat();
  final math.Random _rnd = math.Random(42);
  late List<double> _hs; // ارتفاع ستون‌ها
  int _lastFrame = -1;

  @override
  void initState() {
    super.initState();
    _hs = List.generate(40, (_) => 0.25 + _rnd.nextDouble() * 0.5);
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return Container(color: widget.bg, height: widget.height);
    return AnimatedBuilder(
      animation: _ctl,
      builder: (_, __) {
        final t = _ctl.value;
        final idx = (t * kDanceColors.length).floor() % kDanceColors.length;
        final accent = kDanceColors[idx];
        // هر ۸ فریم یک بار ستون‌ها را جابه‌جا کن (شبیه موج)
        final f = (t * 10).floor();
        if (f != _lastFrame) {
          _lastFrame = f;
          for (var i = 0; i < _hs.length; i++) {
            _hs[i] = (_hs[i] + _rnd.nextDouble() * 0.14 - 0.07).clamp(0.15, 0.95);
          }
        }
        return Container(
          width: widget.width,
          height: widget.height,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: widget.bg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: accent.withOpacity(0.6), width: 2),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (var i = 0; i < _hs.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 4,
                  height: widget.height * 0.72 * _hs[i],
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [accent.withOpacity(0.15), accent],
                    ),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
