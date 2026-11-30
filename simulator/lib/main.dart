import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app/main.dart' as app;
import 'app/sim_env.dart';
import 'app/store.dart';
import 'app/vpn_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.init();
  SimEnv.os = 'android';
  SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
  runApp(const SimApp());
}

class SimApp extends StatelessWidget {
  const SimApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'شبیه ساز',
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(brightness: Brightness.dark, useMaterial3: true, fontFamily: 'Vazirmatn', scaffoldBackgroundColor: const Color(0xFF05070D)),
      locale: const Locale('fa'),
      home: const Shell(),
    );
  }
}

const _names = {'android': 'اندروید', 'windows': 'ویندوز', 'mac': 'مک', 'linux': 'لینوکس'};
const _icons = {'android': Icons.android_rounded, 'windows': Icons.window_rounded, 'mac': Icons.laptop_mac_rounded, 'linux': Icons.terminal_rounded};
const _scen = ['عادی (وصل می‌شود)', 'وصل نمی‌شود', 'وصل می‌شود ولی اینترنت ندارد', 'پینگ نمی‌دهد'];

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  String _os = 'android';
  bool _hidden = false;
  bool _max = false;
  Offset _pos = Offset.zero;
  Timer? _clock;

  bool get _desk => _os != 'android';

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
    _sizes();
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  Size get _win => _max ? const Size(1366, 768 - 48 - 34) : const Size(1120, 600);

  void _sizes() {
    if (_desk) {
      SimEnv.pad = EdgeInsets.zero;
      SimEnv.size.value = _win;
    } else {
      SimEnv.pad = const EdgeInsets.only(top: 30, bottom: 22);
      SimEnv.size.value = const Size(390, 844);
    }
  }

  Future<void> _setOs(String o) async {
    if (o == _os) return;
    await VpnService.I.disconnect();
    SystemChrome.setPreferredOrientations(o == 'android' ? const [DeviceOrientation.portraitUp] : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
    setState(() {
      _os = o;
      SimEnv.os = o;
      _hidden = false;
      _max = false;
      _pos = Offset.zero;
      _sizes();
    });
  }

  String get _time {
    final d = DateTime.now();
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  Widget _bar() {
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        children: [
          for (final k in _names.keys)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: ChoiceChip(
                avatar: Icon(_icons[k], size: 16),
                label: Text(_names[k]!, style: const TextStyle(fontSize: 12.5)),
                selected: _os == k,
                onSelected: (_) => _setOs(k),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ValueListenableBuilder<int>(
            valueListenable: SimEnv.scenario,
            builder: (_, v, __) => PopupMenuButton<int>(
              onSelected: (i) => SimEnv.scenario.value = i,
              itemBuilder: (_) => [for (var i = 0; i < _scen.length; i++) PopupMenuItem(value: i, child: Text(_scen[i]))],
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), border: Border.all(color: Colors.white24)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.science_rounded, size: 15),
                  const SizedBox(width: 6),
                  Text('سناریو: ${_scen[v]}', style: const TextStyle(fontSize: 12.5)),
                ]),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _phone() {
    const sz = Size(390, 844);
    return FittedBox(
      fit: BoxFit.contain,
      child: Container(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(color: const Color(0xFF14171F), borderRadius: BorderRadius.circular(50), border: Border.all(color: const Color(0xFF2B303B), width: 2)),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(42),
          child: SizedBox(
            width: sz.width,
            height: sz.height,
            child: Stack(children: [
              Positioned.fill(child: KeyedSubtree(key: const ValueKey('app-android'), child: const app.App())),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 30,
                child: IgnorePointer(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    child: Row(children: [
                      Text(_time, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                      const Spacer(),
                      Container(width: 10, height: 10, decoration: const BoxDecoration(color: Colors.black, shape: BoxShape.circle)),
                      const Spacer(),
                      const Icon(Icons.signal_cellular_alt_rounded, size: 14, color: Colors.white),
                      const SizedBox(width: 4),
                      const Icon(Icons.wifi_rounded, size: 14, color: Colors.white),
                      const SizedBox(width: 4),
                      const Icon(Icons.battery_full_rounded, size: 14, color: Colors.white),
                    ]),
                  ),
                ),
              ),
              Positioned(
                bottom: 7,
                left: 0,
                right: 0,
                child: IgnorePointer(child: Center(child: Container(width: 120, height: 4, decoration: BoxDecoration(color: Colors.white70, borderRadius: BorderRadius.circular(3))))),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _windowButtons() {
    Widget b(IconData i, VoidCallback f, {bool red = false}) => InkWell(
          onTap: f,
          child: Container(width: 44, height: 34, alignment: Alignment.center, color: Colors.transparent, child: Icon(i, size: 15, color: Colors.white)),
        );
    return Row(mainAxisSize: MainAxisSize.min, children: [
      b(Icons.remove_rounded, () => setState(() => _hidden = true)),
      b(_max ? Icons.filter_none_rounded : Icons.crop_square_rounded, () => setState(() {
            _max = !_max;
            _pos = Offset.zero;
            SimEnv.size.value = _win;
          })),
      b(Icons.close_rounded, () => setState(() => _hidden = true), red: true),
    ]);
  }

  Widget _trafficLights() {
    Widget d(Color c, VoidCallback f) => GestureDetector(onTap: f, child: Container(margin: const EdgeInsets.only(right: 8), width: 13, height: 13, decoration: BoxDecoration(color: c, shape: BoxShape.circle)));
    return Row(children: [
      const SizedBox(width: 12),
      d(const Color(0xFFFF5F57), () => setState(() => _hidden = true)),
      d(const Color(0xFFFEBC2E), () => setState(() => _hidden = true)),
      d(const Color(0xFF28C840), () => setState(() {
            _max = !_max;
            _pos = Offset.zero;
            SimEnv.size.value = _win;
          })),
    ]);
  }

  Widget _window() {
    final w = _win;
    final mac = _os == 'mac';
    final title = Container(
      height: 34,
      color: mac ? const Color(0xFF2A2A2E) : (_os == 'windows' ? const Color(0xFF1F1F23) : const Color(0xFF303030)),
      child: Row(children: [
        if (mac) _trafficLights() else const SizedBox(width: 12),
        if (!mac) const Icon(Icons.shield_rounded, size: 15, color: Color(0xFF33B5FF)),
        const SizedBox(width: 8),
        Expanded(child: Text('PRIVPN VPN', textAlign: mac ? TextAlign.center : TextAlign.start, style: const TextStyle(color: Colors.white70, fontSize: 12.5))),
        if (!mac) _windowButtons() else const SizedBox(width: 60),
      ]),
    );
    final box = Container(
      width: w.width,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(_max ? 0 : 10), boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 30)]),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        GestureDetector(
          onPanUpdate: _max ? null : (d) => setState(() => _pos += d.delta),
          onDoubleTap: () => setState(() {
            _max = !_max;
            _pos = Offset.zero;
            SimEnv.size.value = _win;
          }),
          child: title,
        ),
        SizedBox(width: w.width, height: w.height, child: KeyedSubtree(key: ValueKey('app-$_os'), child: const app.App())),
      ]),
    );
    return Transform.translate(offset: _pos, child: box);
  }

  Widget _desktop() {
    const sz = Size(1366, 768);
    final mac = _os == 'mac';
    final lin = _os == 'linux';
    final wall = mac
        ? const [Color(0xFF3A1C71), Color(0xFFD76D77), Color(0xFFFFAF7B)]
        : lin
            ? const [Color(0xFF2C0A3D), Color(0xFF8E2A1E), Color(0xFFF08A24)]
            : const [Color(0xFF0A2A66), Color(0xFF1C6BFF), Color(0xFF6FD3FF)];
    final topBar = mac || lin;
    return FittedBox(
      fit: BoxFit.contain,
      child: ClipRect(
        child: SizedBox(
          width: sz.width,
          height: sz.height,
          child: Stack(children: [
            Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: wall)))),
            Positioned(
              top: topBar ? 40 : 14,
              left: 16,
              child: Column(children: [
                _deskIcon(Icons.delete_outline_rounded, mac ? 'Trash' : lin ? 'Trash' : 'Recycle Bin'),
                _deskIcon(Icons.folder_rounded, mac ? 'Documents' : lin ? 'Home' : 'This PC'),
              ]),
            ),
            Positioned(
              top: topBar ? (mac ? 26 : 30) : 0,
              left: 0,
              right: 0,
              bottom: mac ? 70 : lin ? 70 : 48,
              child: _hidden ? const SizedBox() : Center(child: _window()),
            ),
            if (topBar) Positioned(top: 0, left: 0, right: 0, child: _topBar(mac)),
            Positioned(left: 0, right: 0, bottom: 0, child: _taskbar()),
          ]),
        ),
      ),
    );
  }

  Widget _deskIcon(IconData i, String t) => Container(
        width: 84,
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(children: [
          Icon(i, color: Colors.white, size: 38),
          const SizedBox(height: 4),
          Text(t, style: const TextStyle(color: Colors.white, fontSize: 12, shadows: [Shadow(color: Colors.black87, blurRadius: 4)])),
        ]),
      );

  Widget _topBar(bool mac) {
    return Container(
      height: mac ? 26 : 30,
      color: mac ? Colors.black.withOpacity(0.35) : Colors.black.withOpacity(0.85),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(children: [
        if (mac) ...const [
          Icon(Icons.apple, size: 16, color: Colors.white),
          SizedBox(width: 14),
          Text('PRIVPN VPN', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
          SizedBox(width: 14),
          Text('File  Edit  View  Window  Help', style: TextStyle(color: Colors.white70, fontSize: 12.5)),
        ] else
          const Text('Activities', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
        const Spacer(),
        if (!mac) Text(_time, style: const TextStyle(color: Colors.white, fontSize: 13)),
        const Spacer(),
        const Icon(Icons.wifi_rounded, size: 15, color: Colors.white),
        const SizedBox(width: 8),
        const Icon(Icons.battery_full_rounded, size: 15, color: Colors.white),
        if (mac) ...[const SizedBox(width: 10), Text(_time, style: const TextStyle(color: Colors.white, fontSize: 12.5))],
      ]),
    );
  }

  Widget _taskbar() {
    final win = _os == 'windows';
    Widget app(IconData i, Color c, {bool vpn = false}) => InkWell(
          onTap: vpn ? () => setState(() => _hidden = !_hidden) : null,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 5),
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(color: Colors.white.withOpacity(vpn && !_hidden ? 0.16 : 0.06), borderRadius: BorderRadius.circular(win ? 8 : 14)),
            child: Icon(i, size: win ? 24 : 34, color: c),
          ),
        );
    final icons = [
      app(Icons.shield_rounded, const Color(0xFF33B5FF), vpn: true),
      app(Icons.language_rounded, Colors.white),
      app(Icons.folder_rounded, const Color(0xFFFFC53D)),
      app(Icons.settings_rounded, Colors.white70),
    ];
    if (win) {
      return Container(
        height: 48,
        color: const Color(0xFF14181F).withOpacity(0.92),
        child: Row(children: [
          const Spacer(),
          const Icon(Icons.window_rounded, color: Color(0xFF4CC2FF), size: 24),
          const SizedBox(width: 10),
          Container(width: 150, height: 30, alignment: Alignment.centerLeft, padding: const EdgeInsets.symmetric(horizontal: 10), decoration: BoxDecoration(color: Colors.white10, borderRadius: BorderRadius.circular(16)), child: const Text('Search', style: TextStyle(color: Colors.white54, fontSize: 12))),
          const SizedBox(width: 6),
          ...icons,
          const Spacer(),
          const Icon(Icons.wifi_rounded, size: 16, color: Colors.white),
          const SizedBox(width: 10),
          const Icon(Icons.volume_up_rounded, size: 16, color: Colors.white),
          const SizedBox(width: 12),
          Text(_time, style: const TextStyle(color: Colors.white, fontSize: 12.5)),
          const SizedBox(width: 16),
        ]),
      );
    }
    return SizedBox(
      height: 70,
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(color: Colors.white.withOpacity(0.2), borderRadius: BorderRadius.circular(22), border: Border.all(color: Colors.white24)),
          child: Row(mainAxisSize: MainAxisSize.min, children: icons),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          _bar(),
          Expanded(child: Padding(padding: const EdgeInsets.all(4), child: Center(child: _desk ? _desktop() : _phone()))),
        ]),
      ),
    );
  }
}
