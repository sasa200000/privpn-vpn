import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'splash.dart';
import 'auto_config_sync.dart';
import 'cloud_backup.dart';
import 'store.dart';
import 'sim_env.dart';
import 'tor_bridges.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.init();
  // ساخت خودکار چند کانفیگ Tor (پیش‌فرض ۶ گروه) و حذف کانفیگ تکی قدیمی —
  // فقط یک‌بار اجرا می‌شود (کلید tor_seeded) و فقط روی اندروید.
  unawaited(TorBridges.ensureConfigs());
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
