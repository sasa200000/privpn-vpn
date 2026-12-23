typedef AndroidStatusCb = void Function(String state, int up, int down, int upSpeed, int downSpeed, String duration);

// نسخه‌ی خالی برای دسکتاپ (ویندوز / لینوکس / مک)؛ API باید دقیقاً با vpn_android.dart یکی باشد.
class AndroidVpn {
  bool get supported => false;

  static String libDiag = '';

  static String get packageName => '';
  static String? get nativeLibDir => null;
  static String? get singboxPath => null;

  bool nativeParsable(String link) => false;

  Future<void> init(AndroidStatusCb cb) async {}

  Future<bool> start(String link, String remark, Map<String, dynamic> outbound, {List<String> dns = const [], int profile = 0}) async => false;

  Future<bool> startChain(String remark, int socksPort, {List<String> dns = const []}) async => false;

  Future<void> stop() async {}

  Future<int> delay(String link, Map<String, dynamic> outbound, {List<String> dns = const []}) async => -1;

  /// نوتیفیکیشن زندهٔ اتصال فقط روی اندروید وجود دارد.
  static Future<void> notifShow() async {}

  static Future<void> notifHide() async {}

  static Future<void> notifPush({
    int? up,
    int? down,
    int? secs,
    String? country,
    String? title,
  }) async {}

  /// هندلر «قطع اتصال» نوتیفیکیشن؛ دسکتاپ نوتیفیکیشن سفارشی ندارد.
  static void notifListen(Future<void> Function() onDisconnect) {}
}
