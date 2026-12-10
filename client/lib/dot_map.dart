import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'api.dart';
import 'geo_atlas.dart';
import 'light_dance.dart';
import 'store.dart';
import 'vpn_service.dart';

const Color _kLand = Color(0xFF8FA3C4);
const Color _kBlue = Color(0xFF3D7BFF);
const Color _kAmber = Color(0xFFFFC53D);
const Color _kRed = Color(0xFFFF4D5A);

/// شبکه‌ی نقطه‌ای خشکی (هر خانه ۱٫۵ درجه) که یک‌بار از مرز کشورها ساخته می‌شود.
class _DotGrid {
  static const double step = 1.5;
  static const double topLat = 84;
  static const int cols = 240; // 360 / 1.5
  static const int rows = 96; // 144 / 1.5  (۸۴ تا ۶۰- درجه)
  final Int16List owner; // اندیس کشور یا -1 (دریا)
  _DotGrid._(this.owner);

  static _DotGrid? _cache;
  static GeoAtlas? _for;

  static _DotGrid build(GeoAtlas atlas) {
    if (_cache != null && identical(_for, atlas)) return _cache!;
    final owner = Int16List(cols * rows)..fillRange(0, cols * rows, -1);
    final cs = atlas.countries;
    for (var ci = 0; ci < cs.length; ci++) {
      final co = cs[ci];
      for (var r = 0; r < rows; r++) {
        final y = topLat - (r + 0.5) * step;
        for (var c = 0; c < cols; c++) {
          if (owner[r * cols + c] != -1) continue;
          final x = -180 + (c + 0.5) * step;
          var inside = false;
          for (final g in co.rings) {
            if (x < g.minLon || x > g.maxLon || y < g.minLat || y > g.maxLat) continue;
            if (_inRing(g, x, y)) inside = !inside;
          }
          if (inside) owner[r * cols + c] = ci;
        }
      }
    }
    _for = atlas;
    return _cache = _DotGrid._(owner);
  }

  static bool _inRing(GeoRing g, double x, double y) {
    final ll = g.ll;
    final n = g.n;
    var inside = false;
    for (var i = 0, j = n - 1; i < n; j = i++) {
      final xi = ll[2 * i], yi = ll[2 * i + 1], xj = ll[2 * j], yj = ll[2 * j + 1];
      if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) inside = !inside;
    }
    return inside;
  }
}

/// نقشه‌ی نقطه‌ای صفحه‌ی خانه: نقطه‌ی لوکیشن واقعی کاربر، و بعد از اتصال یک مسیر نقطه‌چین
/// تا کشور جدید (کشور مقصد آبی می‌شود). هیچ صفحه‌ی تمام‌صفحه‌ای باز نمی‌شود.
class DotMapHero extends StatefulWidget {
  final bool on;
  final bool busy;
  /// رنگ خاکی نقاط و رنگ برجسته‌سازی مقصد (null = رنگ پیش‌فرض آبی)
  final Color? land;
  final Color? accentColor;
  const DotMapHero({super.key, required this.on, required this.busy, this.land, this.accentColor});

  @override
  State<DotMapHero> createState() => _DotMapHeroState();
}

class _DotMapHeroState extends State<DotMapHero> with SingleTickerProviderStateMixin {
  late final Ticker _tk;
  final ValueNotifier<int> _rev = ValueNotifier<int>(0);
  double _t = 0;
  // دوربین
  double _cLon = 53, _cLat = 32, _span = 95;
  bool _camInit = false;
  // پیشرفت مسیر و روشن شدن کشور مقصد
  double _link = 0, _hl = 0, _ret = 0;
  _Pt? _rDest, _rHome, _lastHome;
  // مبدأ و مقصد
  String _homeCode = '';
  String _destCode = '';
  // آخرین مقصد/مبدأ شناخته‌شده تا خط روی نقشه هیچ‌وقت یک‌دفعه ناپدید نشود
  String _lastDestCode = '';
  int _geoTries = 0;
  bool _geoQueued = false;
  _Pt? _home, _dest;
  int _homeIdx = -1, _destIdx = -1;
  _DotGrid? _grid;
  bool _gridQueued = false;

  @override
  void initState() {
    super.initState();
    _homeCode = Store.getStr('homeGeoCode');
    GeoAtlas.preload();
    GeoAtlas.ready.addListener(_onAtlas);
    VpnService.I.status.addListener(_onState);
    VpnService.I.geo.addListener(_onState);
    VpnService.I.homeRev.addListener(_onHome);
    _tk = createTicker(_onTick)..start();
    _onAtlas();
    _resolveHome();
  }

  @override
  void didUpdateWidget(covariant DotMapHero old) {
    super.didUpdateWidget(old);
    _onState();
  }

  @override
  void dispose() {
    GeoAtlas.ready.removeListener(_onAtlas);
    VpnService.I.status.removeListener(_onState);
    VpnService.I.geo.removeListener(_onState);
    VpnService.I.homeRev.removeListener(_onHome);
    _tk.dispose();
    _rev.dispose();
    super.dispose();
  }

  // لوکیشن واقعی کاربر (قبل از اتصال): اول کش، بعد یک استعلام مستقیم سریع
  Future<void> _resolveHome() async {
    if (_homeCode.length == 2) return;
    if (VpnService.I.status.value.phase != Phase.off) return;
    try {
      final g = await Api.geo(attempts: 1);
      if (g != null && g.code.length == 2 && VpnService.I.status.value.phase == Phase.off) {
        _homeCode = g.code.toUpperCase();
        await Store.setStr('homeGeoCode', _homeCode);
        if (mounted) _onState();
      }
    } catch (_) {}
  }

  void _onHome() {
    final c = Store.getStr('homeGeoCode');
    if (c.length == 2) _homeCode = c.toUpperCase();
    _onState();
  }

  void _onAtlas() {
    final atlas = GeoAtlas.ready.value;
    if (atlas == null || _grid != null || _gridQueued) {
      _onState();
      return;
    }
    _gridQueued = true;
    // ساخت شبکه بعد از اولین فریم تا صفحه‌ی خانه نپرد
    Future<void>.delayed(const Duration(milliseconds: 60), () {
      if (!mounted) return;
      _grid = _DotGrid.build(atlas);
      _onState();
    });
  }

  String _currentDestCode() {
    final g = VpnService.I.geo.value;
    var code = g?.code ?? '';
    if (code.length != 2) {
      final c = Store.config.value;
      code = '${c?['code'] ?? ''}';
      if (code.length != 2) {
        final gc = Store.geoCache[Api.hostOf('${c?['link'] ?? ''}')];
        if (gc is List && gc.length == 2) code = '${gc[1]}';
      }
    }
    return code.length == 2 ? code.toUpperCase() : '';
  }

  _Pt? _pt(GeoAtlas atlas, String code) {
    if (code.length != 2) return null;
    final co = atlas.byCode(code);
    if (co == null) return null;
    return _Pt(co.cLon, co.cLat.clamp(-58.0, 82.0).toDouble(), atlas.countries.indexOf(co));
  }

  void _onState() {
    final atlas = GeoAtlas.ready.value;
    if (atlas == null) return;
    // حین «در حال اتصال» (busy) هم مقصد لازم است تا خط نقشه همیشه کشیده شود
    final active = widget.on || widget.busy;
    _destCode = active ? _currentDestCode() : '';
    if (_destCode.length == 2) {
      _lastDestCode = _destCode;
      _geoTries = 0;
    } else if (active && _lastDestCode.length == 2) {
      _destCode = _lastDestCode;
    } else if (active) {
      _queueDestGeo(); // کد مقصد هنوز معلوم نیست (مثلاً WARP/کانفیگ دلخواه)؛ از روی میزبان پیدا کن
    }
    final h0 = _pt(atlas, _homeCode);
    if (h0 != null) {
      _home = h0;
      _lastHome = h0;
    } else if (active && _lastHome != null) {
      // لوکیشن مبدأ لحظه‌ای گم شد؛ تا وقتی فعالیم خط را نگه دار
      _home = _lastHome;
    } else if (active) {
      // آخرین راه‌حل: مبدأ پیش‌فرض تا خط همیشه (موقع اتصال) دیده شود
      _home = _pt(atlas, 'IR');
      if (_home != null) _lastHome = _home;
    } else {
      _home = null;
    }
    var nd = active ? _pt(atlas, _destCode) : null;
    // مقصد را تا وقتی فعال هستیم نگه دار (اگر geo لحظه‌ای خالی شد، خط یک‌دفعه نپرد)
    if (active && nd == null && _dest != null) nd = _dest;
    if (!active && _dest != null && _link > 0.05) {
      // قطع شد: خط قرمز به‌آرامی از مقصد به مبدأ برمی‌گردد
      _rDest = _dest;
      _rHome = _home ?? _lastHome;
      _ret = _link;
      _link = 0;
    }
    if (nd != null) {
      _rDest = null;
      _rHome = null;
      _ret = 0;
    }
    _dest = nd;
    _homeIdx = _home?.idx ?? -1;
    _destIdx = _dest?.idx ?? -1;
  }

  /// کد کشور مقصد را از روی میزبان کانفیگ پیدا می‌کند (برای کانفیگ‌های دلخواه مثل WARP)
  /// تا خط نقشه موقع اتصال همیشه مقصدی برای کشیدن داشته باشد.
  void _queueDestGeo() {
    if (_geoQueued || _geoTries >= 3) return;
    _geoQueued = true;
    _geoTries++;
    unawaited(_resolveDestGeo());
  }

  Future<void> _resolveDestGeo() async {
    try {
      await Api.fillGeo();
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 400));
    _geoQueued = false;
    if (mounted) _onState();
  }

  void _onTick(Duration d) {
    final t = d.inMicroseconds / 1000000.0;
    final dt = (t - _t).clamp(0.0, 0.1).toDouble();
    _t = t;
    // هدف دوربین
    double tLon, tLat, tSpan;
    final h = _home, de = _dest ?? _rDest;
    if (h != null && de != null) {
      final dl = _wrap(de.lon - h.lon);
      tLon = _wrap(h.lon + dl / 2);
      tLat = (h.lat + de.lat) / 2;
      tSpan = max(230.0, max(dl.abs() * 1.7, (de.lat - h.lat).abs() * 1.7 * 1.25)).clamp(230.0, 360.0).toDouble();
    } else if (de != null) {
      tLon = de.lon;
      tLat = de.lat;
      tSpan = 110;
    } else if (h != null) {
      tLon = h.lon;
      tLat = h.lat;
      tSpan = 95;
    } else {
      tLon = 53;
      tLat = 32;
      tSpan = 95;
    }
    if (!_camInit) {
      _cLon = tLon;
      _cLat = tLat;
      _span = tSpan;
      _camInit = true;
    } else {
      final k = min(1.0, dt * 2.2);
      _cLon = _wrap(_cLon + _wrap(tLon - _cLon) * k);
      _cLat += (tLat - _cLat) * k;
      _span += (tSpan - _span) * k;
    }
    // مسیر و هایلایت — موقع «در حال اتصال» و «متصل» همیشه کشیده شود
    final active = widget.on || widget.busy;
    final wantLink = (active && h != null && de != null) ? 1.0 : 0.0;
    _link += (wantLink - _link).clamp(-dt / 5.0, dt / 5.0).toDouble();
    _link = _link.clamp(0.0, 1.0).toDouble();
    final wantHl = (active && de != null && (h == null || _link > 0.85)) ? 1.0 : 0.0;
    _hl += (wantHl - _hl).clamp(-dt / 0.4, dt / 0.8).toDouble();
    _hl = _hl.clamp(0.0, 1.0).toDouble();
    if (_rDest != null) {
      _ret -= dt / 5.0;
      if (_ret <= 0) {
        _ret = 0;
        _rDest = null;
        _rHome = null;
      }
    }
    _rev.value++;
  }

  @override
  Widget build(BuildContext context) {
    // محو شدن لبه‌ها (افقی و عمودی) تا نقشه به‌عنوان پس‌زمینه‌ی کل صفحه در پس‌زمینه حل شود
    Widget fade(Axis axis, Widget child) => ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) => LinearGradient(
            begin: axis == Axis.horizontal ? Alignment.centerLeft : Alignment.topCenter,
            end: axis == Axis.horizontal ? Alignment.centerRight : Alignment.bottomCenter,
            colors: axis == Axis.horizontal ? const [Color(0x00FFFFFF), Colors.white, Colors.white, Color(0x00FFFFFF)] : const [Color(0x00FFFFFF), Colors.white, Colors.white, Colors.white],
            stops: axis == Axis.horizontal ? const [0.0, 0.14, 0.86, 1.0] : const [0.0, 0.08, 0.5, 1.0],
          ).createShader(r),
          child: child,
        );
    return FractionallySizedBox(
      alignment: Alignment.topCenter,
      widthFactor: 1,
      heightFactor: 0.5,
      child: RepaintBoundary(
        child: fade(Axis.vertical, fade(Axis.horizontal, CustomPaint(isComplex: true, painter: _MapPainter(this)))),
      ),
    );
  }
}

double _wrap(double d) {
  while (d > 180) {
    d -= 360;
  }
  while (d < -180) {
    d += 360;
  }
  return d;
}

class _Pt {
  final double lon, lat;
  final int idx;
  const _Pt(this.lon, this.lat, this.idx);
}

class _MapPainter extends CustomPainter {
  final _DotMapHeroState s;
  _MapPainter(this.s) : super(repaint: s._rev);

  @override
  bool shouldRepaint(covariant _MapPainter old) => true;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = s._grid;
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final span = s._span;
    final spanLat = span * h / w;
    final left = s._cLon - span / 2;
    final top = s._cLat + spanLat / 2;
    double px(double lon) => (lon - left) / span * w;
    double py(double lat) => (top - lat) / spanLat * h;
    final land = s.widget.land ?? _kLand;
    final acc = s.widget.accentColor ?? _kBlue;

    if (grid != null) {
      final spacing = _DotGrid.step / span * w;
      final r = (spacing * 0.30).clamp(0.7, 2.8).toDouble();
      final int c0 = ((left + 180) / _DotGrid.step).floor().clamp(0, _DotGrid.cols - 1).toInt();
      final int c1 = ((left + span + 180) / _DotGrid.step).ceil().clamp(0, _DotGrid.cols - 1).toInt();
      final int r0 = ((_DotGrid.topLat - top) / _DotGrid.step).floor().clamp(0, _DotGrid.rows - 1).toInt();
      final int r1 = ((_DotGrid.topLat - (top - spanLat)) / _DotGrid.step).ceil().clamp(0, _DotGrid.rows - 1).toInt();
      final landB = List<List<double>>.generate(4, (_) => <double>[]);
      final homeDots = <double>[];
      final destDots = <double>[];
      for (var rr = r0; rr <= r1; rr++) {
        final lat = _DotGrid.topLat - (rr + 0.5) * _DotGrid.step;
        final y = py(lat);
        for (var cc = c0; cc <= c1; cc++) {
          final o = grid.owner[rr * _DotGrid.cols + cc];
          if (o < 0) continue;
          final lon = -180 + (cc + 0.5) * _DotGrid.step;
          final x = px(lon);
          if (o == s._destIdx && s._hl > 0.02) {
            destDots..add(x)..add(y);
          } else if (o == s._homeIdx) {
            homeDots..add(x)..add(y);
          } else {
            final fy = y / h;
            landB[fy < 0.45 ? 0 : (fy < 0.65 ? 1 : (fy < 0.85 ? 2 : 3))]..add(x)..add(y);
          }
        }
      }
      Paint dotPaint(Color c, [double k = 1.0]) => Paint()
        ..color = c
        ..strokeCap = StrokeCap.round
        ..strokeWidth = r * 2 * k;
      void pts(List<double> l, Paint p) {
        if (l.isEmpty) return;
        canvas.drawRawPoints(ui.PointMode.points, Float32List.fromList(l), p);
      }

      const ops = [0.50, 0.40, 0.30, 0.22];
      const ks = [1.0, 0.88, 0.74, 0.6];
      for (var i = 3; i >= 0; i--) {
        pts(landB[i], dotPaint(land.withOpacity(ops[i]), ks[i]));
      }
      pts(homeDots, dotPaint(land.withOpacity(0.78)));
      if (destDots.isNotEmpty) {
        pts(destDots, dotPaint(Color.lerp(land.withOpacity(0.5), acc, s._hl)!.withOpacity(0.55 + 0.4 * s._hl)));
      }
    }

    final home = s._home ?? (s._ret > 0.001 ? s._rHome : null);
    final dest = s._dest;
    final rdest = dest ?? s._rDest;
    final t = s._t;
    Offset? hp, dp;
    if (home != null) hp = Offset(px(home.lon), py(home.lat));
    if (rdest != null) dp = Offset(px(home != null ? home.lon + _wrap(rdest.lon - home.lon) : rdest.lon), py(rdest.lat));

    if (home != null && rdest != null && (s._link > 0.001 || s._ret > 0.001)) {
      final dLon = _wrap(rdest.lon - home.lon);
      final a = Offset(px(home.lon), py(home.lat));
      var b = Offset(px(home.lon + dLon), py(rdest.lat));
      // اگر مبدأ و مقصد خیلی به‌هم نزدیک‌اند (مثلاً یک کشور)، کمان را کمی باز می‌کنیم
      // تا خط همیشه دیده شود و دو نشانگر روی هم نیفتند.
      if ((b - a).distance < 72) b = a + const Offset(72, -34);
      final dist = (b - a).distance;
      // کمان نرم و تمیز (بزیه): همیشه رو به بالا، بدون پیچ‌وخم
      final lift = (dist * 0.20).clamp(8.0, 64.0).toDouble();
      final ctrl = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2 - lift * 2);
      Offset at(double u) {
        final k = 1 - u;
        return a * (k * k) + ctrl * (2 * k * u) + b * (u * u);
      }

      final n = max(64, (dist / 1.5).round());
      void draw(double prog, Color col, bool packets) {
        final shown = (n * prog).floor();
        if (shown < 1) return;
        final path = Path()..moveTo(a.dx, a.dy);
        var tip = a;
        for (var i = 1; i <= shown; i++) {
          tip = at(i / n);
          path.lineTo(tip.dx, tip.dy);
        }
        final stroke = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        canvas.drawPath(path, stroke..strokeWidth = 12..color = col.withOpacity(0.20)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9));
        final core = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 3.4
          ..shader = ui.Gradient.linear(a, (b - a).distance < 1 ? a + const Offset(1, 0) : b, [col.withOpacity(0.30), col, col], const [0.0, 0.5, 1.0]);
        canvas.drawPath(path, core);
        canvas.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeCap = StrokeCap.round..strokeJoin = StrokeJoin.round..strokeWidth = 1.1..color = Colors.white.withOpacity(0.75));
        if (prog < 0.999) {
          canvas.drawCircle(tip, 9, Paint()..color = col.withOpacity(0.55)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7));
          canvas.drawCircle(tip, 3, Paint()..color = Colors.white);
        }
        if (packets) {
          void packet(double u, bool back) {
            final q = at(back ? 1 - u : u);
            canvas.drawCircle(q, 7, Paint()..color = col.withOpacity(0.45)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
            canvas.drawCircle(q, 2.6, Paint()..color = Colors.white);
          }

          for (var k = 0; k < 2; k++) {
            packet(((t * 0.2) + k / 2) % 1.0, false);
            packet(((t * 0.2) + k / 2 + 0.25) % 1.0, true);
          }
        }
      }

      // رنگ خط: هر ثانیه یک‌بار در تمام طیف «رقص نور» عوض می‌شود
      final nc = kDanceColors.length;
      final sec = t.floor();
      final col = Color.lerp(kDanceColors[sec % nc], kDanceColors[(sec + 1) % nc], t - sec)!;
      if (s._link > 0.001) draw(s._link, col, s._link >= 0.999);
      if (s._ret > 0.001) draw(s._ret, _kRed, false);
    }

    void marker(Offset c, Color color, double pulseOffset) {
      final p = ((t * 0.6) + pulseOffset) % 1.0;
      canvas.drawCircle(c, 5 + 20 * p, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.4..color = color.withOpacity((1 - p) * 0.55));
      canvas.drawCircle(c, 12, Paint()..color = color.withOpacity(0.28)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9));
      canvas.drawCircle(c, 5.2, Paint()..color = color);
      canvas.drawCircle(c, 2.2, Paint()..color = Colors.white);
    }

    // لوکیشن قبلی (خانه)
    if (hp != null) {
      final color = s.widget.busy ? _kAmber : (dest != null ? Colors.white.withOpacity(0.85) : land);
      marker(hp, color, 0);
    }
    // لوکیشن جدید
    if (dp != null && dest != null && (s._link > 0.35 || home == null)) {
      marker(dp, acc, 0.4);
    } else if (dp != null && s._rDest != null && s._ret > 0.05) {
      marker(dp, _kRed, 0.4);
    }
  }
}
