import 'dart:io';
import 'package:flutter/widgets.dart';

class SimEnv {
  static String? os;
  static final ValueNotifier<int> scenario = ValueNotifier(0);
  static final ValueNotifier<Size> size = ValueNotifier(const Size(390, 800));
  static EdgeInsets pad = EdgeInsets.zero;

  static bool get active => os != null;
  static bool get isAndroid => os == null ? Platform.isAndroid : os == 'android';
  static bool get isWindows => os == null ? Platform.isWindows : os == 'windows';
  static bool get isMac => os == null ? Platform.isMacOS : os == 'mac';
  static bool get isLinux => os == null ? Platform.isLinux : os == 'linux';

  static TransitionBuilder? get appBuilder => os == null
      ? null
      : (ctx, child) => ValueListenableBuilder<Size>(
            valueListenable: size,
            builder: (c, s, _) => MediaQuery(
              data: MediaQuery.of(c).copyWith(size: s, padding: pad, viewPadding: pad, viewInsets: EdgeInsets.zero),
              child: child!,
            ),
          );
}
