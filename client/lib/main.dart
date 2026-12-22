import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'api.dart';
import 'splash.dart';
import 'auto_config_sync.dart';
import 'cloud_backup.dart';
import 'store.dart';
import 'sim_env.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // خطای زمان ساخت (build) در release به صفحهٔ خالی خاموش تبدیل می‌شد و
  // کاربر فقط یک صفحهٔ خاکستری می‌دید. حالا متن واقعی خطا نمایش داده و
  // لاگ می‌شود تا بشود ریشه را دید و گزارش داد.
  ErrorWidget.builder = (FlutterErrorDetails d) {
    final msg = d.exceptionAsString();
    unawaited(Api.logError('UI / build', 'widget_error', detail: msg, reason: 'خطای نمایش صفحه'));
    return Container(
      color: const Color(0xFF040A1C),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.error_outline, color: Colors.redAccent, size: 40),
          const SizedBox(height: 12),
          const Text('خطا در نمایش این صفحه',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          SelectableText(msg.length > 400 ? msg.substring(0, 400) : msg,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF8FA6CC), fontSize: 12, height: 1.6)),
        ]),
      ),
    );
  };
  await Store.init();
  // همگامی خودکار لیست سرورها از ورکر کلودفلر: بدون دخالت کاربر، موقع باز
  // شدن اپ و هر ۵ دقیقه لیست تازه میشود (و اگر خالی باشد، از لیست محلی
  // ذخیرهشده با همان توکن دوباره منتشر میشود).
  AutoConfigSync.start();
  CloudBackup.hook();
  runApp(const App());
}

ThemeData _theme(Brightness b) {
  final p = b == Brightness.dark ? P.dark : P.light;
  return ThemeData(
    brightness: b,
    useMaterial3: true,
    fontFamily: 'Vazirmatn',
    scaffoldBackgroundColor: p.bg,
    colorScheme: ColorScheme.fromSeed(seedColor: p.accent, brightness: b),
    // سبک‌تر برای گوشی‌های ضعیف: موج لمسی ساده (به‌جای InkSparkle که شیدر دارد) و انتقال صفحه‌ی سبک
    splashFactory: InkRipple.splashFactory,
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.windows: ZoomPageTransitionsBuilder(),
      TargetPlatform.linux: ZoomPageTransitionsBuilder(),
    }),
  );
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: Store.themeMode,
      builder: (context, mode, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Privpn VPN',
        themeMode: mode,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        themeAnimationDuration: Duration.zero,
        locale: const Locale('fa'),
        supportedLocales: const [Locale('fa'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: SimEnv.appBuilder,
        home: const SplashGate(),
      ),
    );
  }
}
