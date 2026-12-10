import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

import 'store.dart';

/// ============================================================
///  PRIVPN — صداهای برنامه
///  الان فقط یک صدا داریم: «وصل شد» که با کلید 'sound_on'
///  (تنظیمات پیشرفته ← ظاهر و عملکرد) روشن/خاموش می‌شود.
///
///  نکته‌های مهم:
///   - همهٔ تلاش‌ها بی‌صدا خورده می‌شوند؛ صدا هیچ‌وقت نباید
///     وصل شدن VPN را کند یا خراب کند.
///   - پخشِ همزمان جلوی هم گرفته می‌شود (کلید موقتی می‌سازیم).
///   - اگر هنوز رابط پخش آماده نبود، همان تیکِ بعدی دوباره
///     تلاش می‌کند تا صدای اولِ اتصال از دست نرود.
/// ============================================================

AudioPlayer? _p;
bool _pending = false;
bool _started = false;
Future<void>? _warming;

/// آیا صدای اتصال روشن است؟
bool soundEnabled() => Store.getBool('sound_on', true);

/// پخش صدای «وصل شد» (بعد از برقراری اتصال)
void playConnectSound() {
  if (!soundEnabled()) return;
  _pending = true;
  _tryStart();
}

/// پیش‌نمونهٔ صدا هنگام روشن کردن کلید در تنظیمات
void previewConnectSound() {
  _pending = true;
  _tryStart();
}

void _tryStart() {
  if (!_pending) return;
  final a = _p;
  if (a != null) {
    _pending = false;
    unawaited(a.stop().then((_) => a.play(AssetSource('sounds/connect.wav'), volume: 0.9)).catchError((_) {}));
  } else {
    _warming ??= _start();
  }
}

Future<void> _start() async {
  try {
    final a = AudioPlayer()..setReleaseMode(ReleaseMode.stop);
    _p = a;
    // پیش‌گرمی: یک بار بدون صدا آماده می‌شود تا پخش اول تأخیر نداشته باشد.
    await a.setSource(AssetSource('sounds/connect.wav')).catchError((_) {});
    _warming = null;
    _tryStart();
  } catch (_) {
    // پخش صدا روی این دستگاه ممکن نیست؛ کلید را خاموش می‌گذاریم.
    _warming = null;
    _p = null;
    _pending = false;
  }
}
