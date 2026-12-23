#!/usr/bin/env python3
"""Adds the installed-apps channel (privpn/apps) used by «تونل‌سازی جداگانه» (per-app VPN) to the generated Android host.
Run after tools/prepare_updater_android.py:  python3 tools/prepare_apps_android.py client
"""
from pathlib import Path
import sys

app = Path(sys.argv[1] if len(sys.argv) > 1 else 'client').resolve()
here = Path(__file__).resolve().parent / 'apps_android'
pkg = 'com.privpn.privpn_client'
android = app / 'android'
kotlin = android / 'app' / 'src' / 'main' / 'kotlin' / Path(*pkg.split('.'))
kotlin.mkdir(parents=True, exist_ok=True)
(kotlin / 'AppsChannel.kt').write_text((here / 'AppsChannel.kt').read_text(encoding='utf-8').replace('__PKG__', pkg), encoding='utf-8')
(kotlin / 'ConnNotification.kt').write_text((here / 'ConnNotification.kt').read_text(encoding='utf-8').replace('__PKG__', pkg), encoding='utf-8')

# ---- manifest: دیدن همه‌ی برنامه‌های نصب‌شده (اندروید ۱۱+) ----
manifest = android / 'app' / 'src' / 'main' / 'AndroidManifest.xml'
m = manifest.read_text(encoding='utf-8')
perm = 'android.permission.QUERY_ALL_PACKAGES'
if perm not in m:
    m = m.replace('<application', f'    <uses-permission android:name="{perm}" tools:ignore="QueryAllPackagesPermission" />\n    <application', 1)
# نوتیفیکیشن اتصال (دانلود/آپلود + رقص نور) یک Foreground Service جداست.
fgs = 'android.permission.FOREGROUND_SERVICE'
if fgs not in m:
    m = m.replace('<application', f'    <uses-permission android:name="{fgs}" />\n    <application', 1)
# نوع سرویس داده‌ای لازم است (اندروید ۱۴+): specialUse مثل سرویس VPN اصلی اپ.
svc_name = 'ConnNotificationService'
if svc_name not in m:
    m = m.replace('</application>',
        f'        <service android:name=".{svc_name}" android:exported="false"\n'
        f'            android:foregroundServiceType="specialUse">\n'
        f'            <property android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"\n'
        f'                android:value="connection status notification" />\n'
        f'        </service>\n    </application>', 1)
if 'xmlns:tools=' not in m:
    m = m.replace('<manifest ', '<manifest xmlns:tools="http://schemas.android.com/tools" ', 1)
manifest.write_text(m, encoding='utf-8')

# ---- MainActivity ----
main_activity = kotlin / 'MainActivity.kt'
if not main_activity.exists():
    raise SystemExit('MainActivity.kt not found (run prepare_firefox_android.py / prepare_updater_android.py first)')
a = main_activity.read_text(encoding='utf-8')
if 'AppsChannel.register' not in a:
    if 'super.configureFlutterEngine(flutterEngine)' not in a:
        raise SystemExit('MainActivity.kt: configureFlutterEngine not found')
    a = a.replace('super.configureFlutterEngine(flutterEngine)',
                  'super.configureFlutterEngine(flutterEngine)\n        AppsChannel.register(flutterEngine, this)\n        ConnNotificationChannel.register(flutterEngine, this)', 1)
elif 'ConnNotificationChannel.register' not in a:
    a = a.replace('AppsChannel.register(flutterEngine, this)',
                  'AppsChannel.register(flutterEngine, this)\n        ConnNotificationChannel.register(flutterEngine, this)', 1)
main_activity.write_text(a, encoding='utf-8')
print('Prepared apps channel: AppsChannel.kt, ConnNotification.kt, QUERY_ALL_PACKAGES, MainActivity.')
