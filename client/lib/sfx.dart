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
Future<void>? _warming;

/// فایل‌های صدای اتصال + برچسب فارسی آن‌ها (ترتیب با kConnectSoundAssets یکی است)
const List<String> kConnectSoundAssets = [
  'sounds/connect.wav',
  'sounds/chime.wav',
  'sounds/pop.wav',
  'sounds/digital.wav',
  'sounds/sparkle.wav',
];
const List<String> kConnectSoundLabels = [
  'وصل شد (پیش‌فرض)',
  'زنگ ملایم',
  'پاپ نرم',
  'بیپ دیجیتال',
  'درخشش',
];

/// ایندکس صدای انتخابی (مقدار خارج از محدوده = پیش‌فرض)
int soundTypeIndex() {
  final i = Store.getInt('sound_type', 0);
  return (i < 0 || i >= kConnectSoundAssets.length) ? 0 : i;
}

/// بعد از عوض کردن نوع صدا صدا زده می‌شود تا پخش‌کننده فایلٔ جدید را بارگذاری کند
void resetSfx() {
  _p = null;
  _warming = null;
  _pending = false;
}

/// آیا صدای اتصال روشن است؟
bool soundEnabled() => Store.getBool('sound_on', true);

/// پخش صدای «وصل شد» (بعد از برقراری اتصال)
void playConnectSound() {
  if (!soundEnabled()) return;
  _pending = true;
  _tryStart();
}

/// پیش‌نمونهٔ صدا هنگام روشن کردن کلید یا انتخاب صدا در تنظیمات
void previewConnectSound() {
  _pending = true;
  _tryStart();
}

void _tryStart() {
  if (!_pending) return;
  final a = _p;
  if (a != null) {
    _pending = false;
    unawaited(a.stop().then((_) => a.play(AssetSource(kConnectSoundAssets[soundTypeIndex()]), volume: 0.9)).catchError((_) {}));
  } else {
    _warming ??= _start();
  }
}

Future<void> _start() async {
  try {
    final a = AudioPlayer()..setReleaseMode(ReleaseMode.stop);
    _p = a;
    // پیش‌گرمی: یک بار بدون صدا آماده می‌شود تا پخش اول تأخیر نداشته باشد.
    await a.setSource(AssetSource(kConnectSoundAssets[soundTypeIndex()])).catchError((_) {});
    _warming = null;
    _tryStart();
  } catch (_) {
    // پخش صدا روی این دستگاه ممکن نیست؛ کلید را خاموش می‌گذاریم.
    _warming = null;
    _p = null;
    _pending = false;
  }
}
