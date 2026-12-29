import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import 'device_api.dart';
import 'device_session.dart';

class NativeDeviceApp extends StatefulWidget {
  const NativeDeviceApp({
    super.key,
    required this.session,
    required this.platform,
    this.close,
  });

  final DeviceSession session;
  final String platform;
  final VoidCallback? close;

  @override
  State<NativeDeviceApp> createState() => _NativeDeviceAppState();
}

class _NativeDeviceAppState extends State<NativeDeviceApp> {
  final _form = GlobalKey<FormState>();
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _pin = TextEditingController();
  late final AppLifecycleListener _lifecycle;
  Locale _locale = const Locale('lo');

  DeviceSession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _lock, onPause: _lock);
    unawaited(_session.restore());
  }

  void _lock() {
    _pin.clear();
    _code.clear();
    _session.lock();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _code.dispose();
    _name.dispose();
    _pin.dispose();
    _session.dispose();
    widget.close?.call();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_session.busy ||
        _session.waitingToRetry ||
        !(_form.currentState?.validate() ?? false)) {
      return;
    }
    final pin = _pin.text;
    _pin.clear();
    if (_session.step == DeviceSessionStep.activation) {
      await _session.activate(
        code: _code.text.trim(),
        pin: pin,
        name: _name.text.trim(),
        platform: widget.platform,
      );
      if (mounted && _session.step != DeviceSessionStep.activation) {
        _code.clear();
      }
    } else {
      await _session.unlock(pin);
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Kanghan Valley POS',
    locale: _locale,
    supportedLocales: PosLocale.supported,
    localizationsDelegates: PosLocale.delegates,
    theme: PosTheme.build(PosBrand.forest, Brightness.light, _locale),
    darkTheme: PosTheme.build(PosBrand.forest, Brightness.dark, _locale),
    home: Builder(
      builder: (context) => ListenableBuilder(
        listenable: _session,
        builder: (context, _) => Scaffold(
          appBar: AppBar(
            title: const Text('Kanghan Valley'),
            actions: [
              if (_session.step == DeviceSessionStep.workspace)
                IconButton(
                  onPressed: _lock,
                  tooltip: context.tr('ລັອກ', 'Lock', 'ล็อก'),
                  icon: const Icon(Icons.lock_outline),
                ),
              PopupMenuButton<Locale>(
                tooltip: context.tr('ພາສາ', 'Language', 'ภาษา'),
                icon: const Icon(Icons.language),
                initialValue: _locale,
                onSelected: (locale) => setState(() => _locale = locale),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: Locale('lo'), child: Text('ລາວ')),
                  PopupMenuItem(value: Locale('en'), child: Text('English')),
                  PopupMenuItem(value: Locale('th'), child: Text('ไทย')),
                ],
              ),
            ],
          ),
          body: SafeArea(
            child: Listener(
              onPointerDown: (_) => _session.recordActivity(),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(PosSpace.xl),
                    child: switch (_session.step) {
                      DeviceSessionStep.restoring => _restoring(context),
                      DeviceSessionStep.activation => _credentials(
                        context,
                        true,
                      ),
                      DeviceSessionStep.locked => _credentials(context, false),
                      DeviceSessionStep.workspace => _workspace(context),
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _restoring(BuildContext context) {
    if (_session.busy) return const Center(child: CircularProgressIndicator());
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _status(context),
        FilledButton(
          onPressed: _session.restore,
          child: Text(context.tr('ລອງອີກຄັ້ງ', 'Try again', 'ลองอีกครั้ง')),
        ),
      ],
    );
  }

  Widget _credentials(BuildContext context, bool activation) => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          activation
              ? context.tr(
                  'ເປີດໃຊ້ອຸປະກອນ',
                  'Activate this device',
                  'เปิดใช้งานอุปกรณ์',
                )
              : context.tr('ປົດລັອກ', 'Unlock', 'ปลดล็อก'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: PosSpace.lg),
        if (activation) ...[
          TextFormField(
            controller: _name,
            enabled: !_session.busy,
            textInputAction: TextInputAction.next,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: context.tr('ຊື່ອຸປະກອນ', 'Device name', 'ชื่ออุปกรณ์'),
              counterText: '',
            ),
            validator: (name) => name == null || name.trim().isEmpty
                ? context.tr(
                    'ໃສ່ຊື່ອຸປະກອນ',
                    'Enter a device name',
                    'กรอกชื่ออุปกรณ์',
                  )
                : null,
          ),
          const SizedBox(height: PosSpace.md),
          TextFormField(
            controller: _code,
            enabled: !_session.busy,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: context.tr(
                'ລະຫັດເປີດໃຊ້',
                'Activation code',
                'รหัสเปิดใช้งาน',
              ),
            ),
            validator: (code) => code == null || code.trim().isEmpty
                ? context.tr(
                    'ໃສ່ລະຫັດເປີດໃຊ້',
                    'Enter the activation code',
                    'กรอกรหัสเปิดใช้งาน',
                  )
                : null,
          ),
          const SizedBox(height: PosSpace.md),
        ],
        TextFormField(
          controller: _pin,
          enabled: !_session.busy,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          decoration: InputDecoration(
            labelText: context.tr('PIN ສ່ວນຕົວ', 'Personal PIN', 'PIN ส่วนตัว'),
          ),
          validator: (pin) => pin?.length == 6
              ? null
              : context.tr(
                  'ໃສ່ PIN 6 ໂຕ',
                  'Enter the six-digit PIN',
                  'กรอก PIN 6 หลัก',
                ),
          onFieldSubmitted: (_) => unawaited(_submit()),
        ),
        const SizedBox(height: PosSpace.lg),
        _status(context),
        FilledButton(
          onPressed: _session.busy || _session.waitingToRetry ? null : _submit,
          child: Text(
            activation
                ? context.tr('ເປີດໃຊ້', 'Activate', 'เปิดใช้งาน')
                : context.tr('ປົດລັອກ', 'Unlock', 'ปลดล็อก'),
          ),
        ),
        if (!activation)
          TextButton(
            onPressed: _session.busy ? null : () => _confirmSignOut(context),
            child: Text(context.tr('ອອກຈາກລະບົບ', 'Sign out', 'ออกจากระบบ')),
          ),
      ],
    ),
  );

  Widget _workspace(BuildContext context) {
    final role = _session.identity!.role;
    final title = role == DeviceRole.kitchen
        ? context.tr('ຄົວ', 'Kitchen', 'ครัว')
        : context.tr('ຂາຍ', 'Sales', 'ขาย');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: PosSpace.md),
        Text(
          context.tr('ເຂົ້າໃຊ້ແລ້ວ', 'Signed in', 'เข้าสู่ระบบแล้ว'),
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: PosSpace.xl),
        OutlinedButton(
          onPressed: () => _confirmSignOut(context),
          child: Text(context.tr('ອອກຈາກລະບົບ', 'Sign out', 'ออกจากระบบ')),
        ),
      ],
    );
  }

  Widget _status(BuildContext context) {
    if (_session.busy) {
      return const Padding(
        padding: EdgeInsets.only(bottom: PosSpace.md),
        child: LinearProgressIndicator(),
      );
    }
    final error = _session.failure;
    if (error == null) return const SizedBox.shrink();
    final text = switch (error.issue) {
      DeviceAuthIssue.rejected => context.tr(
        'ກວດເບິ່ງ PIN ຫຼືລະຫັດເປີດໃຊ້',
        'Check the PIN or activation code.',
        'ตรวจสอบ PIN หรือรหัสเปิดใช้งาน',
      ),
      DeviceAuthIssue.rateLimited => context.tr(
        'ລອງຫຼາຍຄັ້ງແລ້ວ ກະລຸນາລໍຖ້າ',
        'Too many attempts. Wait before trying again.',
        'ลองหลายครั้งแล้ว กรุณารอก่อนลองใหม่',
      ),
      DeviceAuthIssue.connectionUnavailable ||
      DeviceAuthIssue.unavailable => context.tr(
        'ກວດເບິ່ງອິນເຕີເນັດ ແລ້ວລອງອີກຄັ້ງ',
        'Check your connection and try again.',
        'ตรวจสอบการเชื่อมต่อแล้วลองอีกครั้ง',
      ),
      DeviceAuthIssue.storageUnavailable ||
      DeviceAuthIssue.malformedResponse => context.tr(
        'ເຂົ້າໃຊ້ອຸປະກອນບໍ່ໄດ້ ກະລຸນາລອງອີກຄັ້ງ',
        'Device sign-in is unavailable. Try again.',
        'ไม่สามารถเข้าสู่ระบบอุปกรณ์ได้ ลองอีกครั้ง',
      ),
      DeviceAuthIssue.activationRequired => context.tr(
        'ກູ້ຄືນເຊສຊັນບໍ່ໄດ້. ຂໍລະຫັດເປີດໃຊ້ໃໝ່ຈາກເຈົ້າຂອງ.',
        'This session could not be recovered. Ask the Owner for a new activation code.',
        'กู้คืนเซสชันไม่ได้ ขอรหัสเปิดใช้งานใหม่จากเจ้าของ',
      ),
      DeviceAuthIssue.sessionExpired => context.tr(
        'ເຊສຊັນໝົດອາຍຸ. ໃສ່ PIN ເພື່ອປົດລັອກອີກຄັ້ງ.',
        'The session expired. Enter your PIN to unlock again.',
        'เซสชันหมดอายุ กรอก PIN เพื่อปลดล็อกอีกครั้ง',
      ),
      DeviceAuthIssue.signOutUnconfirmed => context.tr(
        'ອອກຈາກລະບົບໃນເຄື່ອງນີ້ແລ້ວ. ຍັງຢືນຢັນການປິດເຊສຊັນຢູ່ເຊີບເວີບໍ່ໄດ້.',
        'Signed out on this device. The server did not confirm revocation.',
        'ออกจากระบบบนอุปกรณ์นี้แล้ว ยังยืนยันการเพิกถอนจากเซิร์ฟเวอร์ไม่ได้',
      ),
    };
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: PosSpace.md),
        child: Text(
          text,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    );
  }

  Future<void> _confirmSignOut(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('ອອກຈາກລະບົບ', 'Sign out', 'ออกจากระบบ')),
        content: Text(
          context.tr(
            'ການເຂົ້າໃຊ້ຄັ້ງຕໍ່ໄປຈະຕ້ອງມີລະຫັດເປີດໃຊ້ໃໝ່',
            'You will need a new activation code to sign in again.',
            'คุณต้องใช้รหัสเปิดใช้งานใหม่เพื่อเข้าสู่ระบบอีกครั้ง',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('ຍົກເລີກ', 'Cancel', 'ยกเลิก')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('ອອກຈາກລະບົບ', 'Sign out', 'ออกจากระบบ')),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await _session.signOut();
  }
}
