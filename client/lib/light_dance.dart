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
        final idx = (t * kDanceColors.length).floor() % kDanceColors.length;
        final col = kDanceColors[idx];
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            border: Border.all(color: col, width: widget.width),
            boxShadow: [
              BoxShadow(color: col.withOpacity(0.55), blurRadius: 14, spreadRadius: 1),
            ],
          ),
          child: widget.child,
        );
      },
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
