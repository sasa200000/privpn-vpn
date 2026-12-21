import 'package:flutter/material.dart';

import 'geph_engine.dart';
import 'store.dart';
import 'vpn_android.dart';

/// صفحهٔ موتور Geph: ساخت حساب رایگان (بدون ایمیل) و ذخیرهٔ کانفیگ
/// `geph://SECRET#name` که دقیقاً مثل بقیهٔ کانفیگها در لیست ظاهر میشود.
class GephPage extends StatefulWidget {
  const GephPage({super.key});

  @override
  State<GephPage> createState() => _GephPageState();
}

class _GephPageState extends State<GephPage> {
  bool _busy = false;
  double _progress = 0;
  String? _error;
  String get _code => Store.getStr('geph_secret').trim();

  Future<void> _createFree() async {
    setState(() {
      _busy = true;
      _progress = 0;
      _error = null;
    });
    try {
      final secret = await GephEngine.registerFree(
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        cancelled: () => false,
      );
      await _save(secret);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('حساب رایگان Geph ساخته و کانفیگ اضافه شد')));
      }
    } on GephError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enterCode() async {
    final ctl = TextEditingController(text: _code);
    final p = P.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: p.card,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('کد حساب Geph',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          content: TextField(
            controller: ctl,
            autofocus: true,
            keyboardType: TextInputType.number,
            style: const TextStyle(fontSize: 14),
            decoration: const InputDecoration(
              hintText: 'کد عددی حساب Geph',
              helperText: 'از برنامهٔ Geph کپی کنید',
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('انصراف')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('ذخیره')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final v = ctl.text.trim();
    if (!RegExp(r'^\d{16,40}$').hasMatch(v)) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('کد حساب باید ۱۶ تا ۴۰ رقم باشد')));
      return;
    }
    await _save(v);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('کد حساب ذخیره شد')));
  }

  Future<void> _save(String secret) async {
    await Store.setStr('geph_secret', secret);
    // لینک باید secret واقعی را داخل خودش داشته باشد؛ پارسر `geph://SECRET`
    // را میخواند. نسخهٔ قبلی کلمهٔ ثابت «Geph» را میگذاشت و همهٔ اتصالها
    // با سکرت اشتباه fail میشدند.
    final link = 'geph://$secret#Geph · حساب رایگان';
    final row = <String, dynamic>{
      'id': 'geph-main',
      'name': 'Geph · حساب رایگان',
      'quotaGb': 0,
      'expires': '',
      'link': link,
      'protocol': 'geph',
      'transport': 'tcp',
      'country': 'Geph Network',
      'code': '',
    };
    // ردیف قبلی (با لینک خرابِ نسخهٔ قبل) را بهروز کن، تکراری نساز.
    if (Store.customConfigs.any((c) => '${c['id']}' == 'geph-main')) {
      await Store.updateCustom('geph-main', row);
    } else {
      await Store.addCustom(row);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final p = P.of(context);
    final exe = GephEngine.binary;
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        backgroundColor: p.bg,
        elevation: 0,
        iconTheme: IconThemeData(color: p.text),
        title: Text('موتور Geph', style: TextStyle(color: p.text, fontSize: 17)),
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Icon(Icons.shield_outlined, size: 52, color: p.accent2),
          const SizedBox(height: 10),
          Text(
            'Geph یک موتور ضدفیلتر است که باینری آن در APK قرار دارد. '
            'برای استفاده یک حساب رایگان بساز (بدون ایمیل و رمز — موتور خودش '
            'مسئلهٔ PoW را حل میکند) یا کد حساب موجودت را وارد کن.',
            style: TextStyle(color: p.sub, fontSize: 13, height: 1.7),
          ),
          const SizedBox(height: 12),
          if (exe == null)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.withOpacity(0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.red.withOpacity(0.4)),
              ),
              child: const Text(
                'باینری libgeph.so در این APK وجود ندارد. نسخهٔ مخصوص معماری گوشی (arm64 / armeabi-v7a) را نصب کن، نه شبیهساز.',
                style: TextStyle(color: Colors.redAccent, fontSize: 12.5),
              ),
            ),
          const SizedBox(height: 18),
          if (_code.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: p.border),
              ),
              child: Row(children: [
                Icon(Icons.check_circle, color: p.accent2, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('حساب ذخیرهشده',
                          style: TextStyle(color: p.text, fontSize: 13)),
                      Text(_code,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Color(0xFF94A3B8), fontSize: 11),
                          textDirection: TextDirection.ltr),
                    ],
                  ),
                ),
              ]),
            ),
          const SizedBox(height: 16),
          if (_busy)
            Column(children: [
              LinearProgressIndicator(value: _progress > 0 ? _progress : null),
              const SizedBox(height: 8),
              Text('در حال ساخت حساب رایگان… ${(_progress * 100).toInt()}%',
                  style: TextStyle(color: p.sub, fontSize: 12.5)),
            ])
          else
            FilledButton.icon(
              onPressed: exe == null ? null : _createFree,
              icon: const Icon(Icons.person_add_alt_1_outlined),
              label: const Text('ساخت حساب رایگان'),
              style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14)),
            ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: exe == null ? null : _enterCode,
            icon: const Icon(Icons.key_outlined),
            label: const Text('وارد کردن کد حساب موجود'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
          ],
          const SizedBox(height: 20),
          Text(
            'بعد از ساخت حساب، کانفیگ «Geph · حساب رایگان» به لیست اضافه میشود '
            'و مثل بقیهٔ کانفیگها قابل اتصال است.',
            style: TextStyle(color: p.sub, fontSize: 12, height: 1.7),
          ),
        ],
      ),
    );
  }
}
