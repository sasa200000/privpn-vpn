import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'windscribe_api.dart';

/// حل کپچای اسلایدر Windscribe: کاربر تکه را با انگشت تا جای خالی می‌کشد.
/// نتیجه همان چیزی است که wsnet می‌فرستد:
/// `captcha_solution` (مختصات نهایی به‌صورت رشته) و
/// `captcha_trail[x][i]/[y][i]` (مسیر واقعی حرکت انگشت، با ۳ رقم اعشار).
///
/// تصاویر از پاسخ AuthToken می‌آیند (base64): پس‌زمینه ۷۰۰×۴۰۰، تکه
/// ۲۴۰×۲۴۰ و `top` ارتفاعی که تکه باید در آن قرار بگیرد. اسلایدر از
/// x=۰ شروع می‌شود؛ کاربر آن را تا x هدف می‌کشد و رها می‌کند.
class WindscribeCaptchaSolver extends StatefulWidget {
  const WindscribeCaptchaSolver({
    super.key,
    required this.challenge,
    required this.onSolved,
  });

  final WindscribeNeedCaptcha challenge;

  /// (solution, trailX, trailY) — مختصات در فضای تصویر ۷۰۰×۴۰۰.
  final void Function(String solution, List<double> trailX, List<double> trailY)
      onSolved;

  @override
  State<WindscribeCaptchaSolver> createState() =>
      _WindscribeCaptchaSolverState();
}

class _WindscribeCaptchaSolverState extends State<WindscribeCaptchaSolver> {
  static const double _bgW = 700;
  static const double _bgH = 400;
  static const double _piece = 240;

  double _x = 0; // موقعیت فعلی تکه (در فضای تصویر)
  final List<Offset> _trail = <Offset>[];
  bool _dragging = false;
  bool _submitted = false;

  @override
  Widget build(BuildContext context) {
    final bg = _decode(widget.challenge.backgroundB64);
    final piece = _decode(widget.challenge.sliderB64);
    return Container(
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
            'تأیید امنیتی Windscribe: تکه را تا جای خالی بکش',
            style: TextStyle(
                color: Color(0xFFBBF7D0), fontSize: 12.5, height: 1.6),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(builder: (context, constraints) {
            final w = constraints.maxWidth;
            return GestureDetector(
              onPanStart: (d) {
                _dragging = true;
                _trail.clear();
                _addPoint(d.localPosition, w);
              },
              onPanUpdate: (d) {
                _addPoint(d.localPosition, w);
              },
              onPanEnd: (d) {
                _dragging = false;
                if (!_submitted) {
                  _submitted = true;
                  _submit();
                }
              },
              onPanCancel: () {
                _dragging = false;
              },
              child: AspectRatio(
                aspectRatio: _bgW / _bgH,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (bg != null)
                        Image.memory(bg, fit: BoxFit.cover)
                      else
                        const ColoredBox(color: Color(0xFF1E293B)),
                      if (piece != null)
                        Positioned(
                          left: _x / _bgW * w,
                          top: widget.challenge.top / _bgH * (w * _bgH / _bgW),
                          width: _piece / _bgW * w,
                          height: _piece / _bgW * w,
                          child: Image.memory(piece, fit: BoxFit.fill),
                        ),
                      // جای خالی راهنما
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _HintPainter(
                                x: _x,
                                trail: _trail,
                                top: widget.challenge.top.toDouble()),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
          const SizedBox(height: 8),
          Text(
            _dragging
                ? 'در حال کشیدن… رها کن تا بررسی شود'
                : 'تکه را بگیر و تا جای خالی بکش، بعد رها کن',
            style:
                const TextStyle(color: Color(0xFF86EFAC), fontSize: 11.5),
          ),
        ],
      ),
    );
  }

  void _addPoint(Offset local, double viewW) {
    if (viewW <= 0) return;
    final scale = _bgW / viewW;
    final imgX = (local.dx * scale).clamp(0.0, _bgW - _piece);
    final imgY = (local.dy * scale).clamp(0.0, _bgH);
    setState(() {
      _x = imgX;
      // trail: مختصات مرکز تکه (همان چیزی که انگشت ردیابی می‌کند)
      _trail.add(Offset(_x + _piece / 2, imgY));
    });
  }

  void _submit() {
    if (_trail.isEmpty) {
      _trail.add(Offset(_x + _piece / 2, widget.challenge.top + _piece / 2));
    }
    // solution: مختصات نهایی تکه (x) به‌همراه top؛ سرور هم x و هم مسیر را می‌سنجد.
    final sol = '${_x.toStringAsFixed(3)},${widget.challenge.top}';
    widget.onSolved(
      sol,
      [for (final p in _trail) p.dx],
      [for (final p in _trail) p.dy],
    );
  }

  Uint8List? _decode(String b64) {
    if (b64.isEmpty) return null;
    try {
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }
}

class _HintPainter extends CustomPainter {
  _HintPainter({required this.x, required this.trail, required this.top});
  final double x;
  final List<Offset> trail;
  final double top;

  @override
  void paint(Canvas canvas, Size size) {
    if (trail.length > 1) {
      final paint = Paint()
        ..color = const Color(0x3322C55E)
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke;
      final path = Path();
      final sx = size.width / 700;
      final sy = size.height / 400;
      path.moveTo(trail.first.dx * sx, trail.first.dy * sy);
      for (final p in trail.skip(1)) {
        path.lineTo(p.dx * sx, p.dy * sy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_HintPainter old) =>
      old.x != x || old.trail.length != trail.length;
}
