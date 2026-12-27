import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_localization/pos_localization.dart';

import 'components.dart';
import 'preview_widgets.dart';
import 'tokens.dart';

enum AuthMode { signIn, signUp, recovery, reset, verify, passkey }

class OwnerAuthPreview extends StatefulWidget {
  const OwnerAuthPreview({super.key});
  @override
  State<OwnerAuthPreview> createState() => _OwnerAuthPreviewState();
}

class _OwnerAuthPreviewState extends State<OwnerAuthPreview> {
  static const sampleEmail = 'owner@example.invalid';
  static const samplePassword = 'gallery-demo';
  final _email = TextEditingController(text: sampleEmail);
  final _password = TextEditingController();
  final _code = TextEditingController();
  final _emailFocus = FocusNode();
  AuthMode _mode = AuthMode.signIn;
  String? _result;
  int _attempts = 0;
  bool _verified = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    _emailFocus.dispose();
    super.dispose();
  }

  void _switch(AuthMode next) => setState(() {
    _mode = next;
    _password.clear();
    _code.clear();
    _result = null;
    _verified = false;
  });

  @override
  Widget build(BuildContext context) {
    final invalidEmail = context.tr(
      'ໃຊ້ອີເມວຕົວຢ່າງ',
      'Use the sample email',
      'ใช้อีเมลตัวอย่าง',
    );
    final withPassword = _mode == AuthMode.signIn || _mode == AuthMode.signUp;
    final submitted = context.tr(
      'ຈົບການກວດຕົວຢ່າງ',
      'Sample verification complete',
      'ตรวจสอบตัวอย่างเสร็จแล้ว',
    );
    final ready =
        _mode == AuthMode.passkey ||
        _mode == AuthMode.recovery ||
        ((_mode == AuthMode.verify || _mode == AuthMode.reset)
            ? _code.text.length == 6
            : _password.text.isNotEmpty);
    void submit() {
      setState(() {
        if (_email.text.trim() != sampleEmail) {
          _result = invalidEmail;
        } else if (withPassword && _password.text != samplePassword) {
          _attempts++;
          _result = _attempts >= 3
              ? context.tr(
                  'ລອງຫຼາຍຄັ້ງແລ້ວ',
                  'Too many sample attempts',
                  'ลองตัวอย่างหลายครั้งเกินไป',
                )
              : context.tr(
                  'ລະຫັດຕົວຢ່າງບໍ່ຖືກ',
                  'Sample password is incorrect',
                  'รหัสผ่านตัวอย่างไม่ถูกต้อง',
                );
        } else if (_mode == AuthMode.recovery) {
          _result = context.tr(
            'ກວດອີເມວຕົວຢ່າງເພື່ອກູ້ບັນຊີ',
            'Sample recovery email ready to preview',
            'เปิดดูตัวอย่างอีเมลกู้บัญชีได้',
          );
        } else if ((_mode == AuthMode.verify || _mode == AuthMode.reset) &&
            _code.text != '246810') {
          _result = context.tr(
            'ລະຫັດຢືນຢັນບໍ່ຖືກ',
            'Incorrect verification code',
            'รหัสยืนยันไม่ถูกต้อง',
          );
        } else if (withPassword) {
          _switch(AuthMode.verify);
        } else {
          _verified = true;
          _result = submitted;
        }
      });
    }

    return PreviewStack([
      Text(
        context.tr(
          'ໃຊ້ສະເພາະບັນຊີຕົວຢ່າງ.',
          'Use sample credentials only.',
          'ใช้ข้อมูลเข้าสู่ระบบตัวอย่างเท่านั้น',
        ),
      ),
      PreviewChoices(
        label: context.tr('ວິທີເຂົ້າໃຊ້', 'Account access', 'การเข้าถึงบัญชี'),
        options: [
          (AuthMode.signIn, context.tr('ເຂົ້າລະບົບ', 'Sign in', 'เข้าสู่ระบบ')),
          (AuthMode.signUp, context.tr('ສ້າງບັນຊີ', 'Sign up', 'สมัครบัญชี')),
          (
            AuthMode.recovery,
            context.tr('ກູ້ບັນຊີ', 'Recover account', 'กู้บัญชี'),
          ),
          (AuthMode.passkey, context.tr('ພາສຄີ', 'Passkey', 'พาสคีย์')),
          if (_mode == AuthMode.verify)
            (
              AuthMode.verify,
              context.tr('ຢືນຢັນຕົວຕົນ', 'Verify identity', 'ยืนยันตัวตน'),
            ),
        ],
        value: _mode,
        onChange: _switch,
      ),
      PosTextField(
        label: context.tr('ອີເມວຕົວຢ່າງ', 'Sample email', 'อีเมลตัวอย่าง'),
        controller: _email,
        focusNode: _emailFocus,
        keyboardType: TextInputType.emailAddress,
        onChanged: (_) => setState(() => _result = null),
      ),
      if (withPassword) ...[
        PosTextField(
          label: context.tr(
            'ລະຫັດຜ່ານຕົວຢ່າງ',
            'Sample password',
            'รหัสผ่านตัวอย่าง',
          ),
          controller: _password,
          obscureText: true,
          onChanged: (_) => setState(() {}),
        ),
        PosButton(
          context.tr(
            'ໃສ່ລະຫັດຕົວຢ່າງ',
            'Fill sample password',
            'กรอกรหัสผ่านตัวอย่าง',
          ),
          kind: PosButtonKind.tertiary,
          onPressed: () => setState(() => _password.text = samplePassword),
        ),
      ],
      if (_mode == AuthMode.recovery && _result != null)
        PosButton(
          context.tr(
            'ເປີດການຕັ້ງລະຫັດໃໝ່ຕົວຢ່າງ',
            'Open sample reset step',
            'เปิดขั้นตอนตั้งรหัสใหม่ตัวอย่าง',
          ),
          kind: PosButtonKind.secondary,
          onPressed: () => _switch(AuthMode.reset),
        ),
      if (_mode == AuthMode.reset)
        Text(
          context.tr(
            'ກວດລະຫັດຈາກອີເມວຕົວຢ່າງກ່ອນຕັ້ງລະຫັດໃໝ່.',
            'Verify the sample email code before setting a new password.',
            'ยืนยันรหัสจากอีเมลตัวอย่างก่อนตั้งรหัสผ่านใหม่',
          ),
        ),
      if (_mode == AuthMode.verify || _mode == AuthMode.reset) ...[
        Text(
          context.tr(
            'ລະຫັດຢືນຢັນອີເມວ / MFA ຕົວຢ່າງ: 246810',
            'Sample email / MFA code: 246810',
            'รหัสยืนยันอีเมล / MFA ตัวอย่าง: 246810',
          ),
        ),
        PosTextField(
          label: context.tr('ລະຫັດຢືນຢັນ', 'Verification code', 'รหัสยืนยัน'),
          controller: _code,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          onChanged: (_) => setState(() {}),
        ),
      ],
      if (_result case final result?)
        Semantics(
          liveRegion: true,
          child: PosStatusChip(
            result,
            _verified || _mode == AuthMode.recovery
                ? PosTone.info
                : PosTone.warning,
          ),
        ),
      PreviewApply(switch (_mode) {
        AuthMode.recovery => context.tr(
          'ເບິ່ງອີເມວກູ້ບັນຊີ',
          'Preview recovery email',
          'ดูตัวอย่างอีเมลกู้บัญชี',
        ),
        AuthMode.passkey => context.tr(
          'ທົດລອງພາສຄີ',
          'Preview passkey prompt',
          'ดูตัวอย่างการยืนยันด้วยพาสคีย์',
        ),
        AuthMode.verify ||
        AuthMode.reset => context.tr('ກວດລະຫັດ', 'Check code', 'ตรวจสอบรหัส'),
        _ => context.tr(
          'ດຳເນີນການຕົວຢ່າງ',
          'Continue sample',
          'ดำเนินการตัวอย่าง',
        ),
      }, onPressed: ready && _attempts < 3 && !_verified ? submit : null),
      if (_attempts >= 3 || _verified)
        PosButton(
          context.tr(
            'ເລີ່ມຕົວຢ່າງໃໝ່',
            'Reset sample sign-in',
            'เริ่มตัวอย่างการเข้าสู่ระบบใหม่',
          ),
          kind: PosButtonKind.secondary,
          onPressed: () => setState(() {
            _attempts = 0;
            _verified = false;
            _switch(AuthMode.signIn);
            _emailFocus.requestFocus();
          }),
        ),
    ]);
  }
}

class ActivationPreview extends StatefulWidget {
  const ActivationPreview({super.key});
  @override
  State<ActivationPreview> createState() => _ActivationPreviewState();
}

class _ActivationPreviewState extends State<ActivationPreview> {
  bool _qr = false;
  bool _expired = false;
  bool _used = false;
  bool _invalid = false;
  final _code = TextEditingController();
  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PreviewStack([
    PreviewValue(
      context.tr('ອອກຄຳເຊີນໂດຍ', 'Invitation issued by', 'ผู้ส่งคำเชิญ'),
      context.tr(
        'ເຈົ້າຂອງ · ສາຂາວຽງຈັນ',
        'Owner · Vientiane branch',
        'เจ้าของ · สาขาเวียงจันทน์',
      ),
    ),
    PreviewValue(
      context.tr('ບົດບາດທີ່ກຳນົດ', 'Assigned role', 'บทบาทที่กำหนด'),
      context.tr('ພະນັກງານ', 'Staff', 'พนักงาน'),
    ),
    PreviewChoices(
      label: context.tr('ວິທີເປີດໃຊ້', 'Activation method', 'วิธีเปิดใช้งาน'),
      options: [
        (false, context.tr('ລະຫັດເຊີນ', 'Invite code', 'รหัสเชิญ')),
        (true, 'QR'),
      ],
      value: _qr,
      onChange: (value) => setState(() {
        _qr = value;
        _invalid = false;
      }),
    ),
    if (_qr)
      Align(
        alignment: Alignment.centerLeft,
        child: Image.asset(
          'assets/preview/activation.png',
          package: 'pos_design_system',
          width: 156,
          height: 156,
          semanticLabel: context.tr(
            'QR ຄຳເຊີນຕົວຢ່າງ',
            'Sample invitation QR',
            'คิวอาร์คำเชิญตัวอย่าง',
          ),
        ),
      )
    else ...[
      Text(
        context.tr(
          'ລະຫັດຕົວຢ່າງ: 246810',
          'Sample code: 246810',
          'รหัสตัวอย่าง: 246810',
        ),
      ),
      PosTextField(
        label: context.tr(
          'ລະຫັດເຊີນຕົວຢ່າງ',
          'Sample invite code',
          'รหัสเชิญตัวอย่าง',
        ),
        controller: _code,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
        onChanged: (_) => setState(() => _invalid = false),
      ),
    ],
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        context.tr(
          'ຈຳລອງລະຫັດໝົດອາຍຸ',
          'Simulate expired invitation',
          'จำลองคำเชิญหมดอายุ',
        ),
      ),
      value: _expired,
      onChanged: _used ? null : (value) => setState(() => _expired = value),
    ),
    Semantics(
      liveRegion: true,
      child: PosStatusChip(
        _expired
            ? context.tr('ຄຳເຊີນໝົດອາຍຸ', 'Invitation expired', 'คำเชิญหมดอายุ')
            : _used
            ? context.tr(
                'ໃຊ້ຄຳເຊີນຕົວຢ່າງແລ້ວ',
                'Sample invitation used',
                'ใช้คำเชิญตัวอย่างแล้ว',
              )
            : _invalid
            ? context.tr(
                'ລະຫັດເຊີນບໍ່ຖືກ',
                'Incorrect invitation code',
                'รหัสเชิญไม่ถูกต้อง',
              )
            : context.tr(
                'ໃຊ້ໄດ້ຄັ້ງດຽວ · 15 ນາທີ',
                'One-time invitation · 15 minutes',
                'ใช้ได้ครั้งเดียว · 15 นาที',
              ),
        _expired || _invalid ? PosTone.warning : PosTone.info,
      ),
    ),
    PreviewApply(
      _qr
          ? context.tr(
              'ຈຳລອງການສະແກນ',
              'Simulate QR scan',
              'จำลองการสแกนคิวอาร์',
            )
          : context.tr('ກວດລະຫັດເຊີນ', 'Check invite code', 'ตรวจสอบรหัสเชิญ'),
      onPressed: _expired || _used || (!_qr && _code.text.length != 6)
          ? null
          : () => setState(() {
              _used = _qr || _code.text == '246810';
              _invalid = !_used;
            }),
    ),
  ]);
}

class PinPreview extends StatefulWidget {
  const PinPreview({super.key});
  @override
  State<PinPreview> createState() => _PinPreviewState();
}

class _PinPreviewState extends State<PinPreview> {
  int _attempts = 0;
  bool _unlocked = false;
  @override
  Widget build(BuildContext context) => PreviewStack([
    PreviewValue(
      context.tr('ບັນຊີ', 'Assigned identity', 'บัญชีที่กำหนด'),
      context.tr('ນ້ອຍ · ພະນັກງານ', 'Noi · Staff', 'น้อย · พนักงาน'),
    ),
    Text(
      context.tr(
        'PIN ຕົວຢ່າງ: 246810',
        'Sample PIN: 246810',
        'PIN ตัวอย่าง: 246810',
      ),
    ),
    if (GalleryConnection.offlineOf(context))
      PosStatusChip(
        context.tr(
          'ສິດອອບລາຍຕົວຢ່າງ · ເຫຼືອ 30 ນາທີ',
          'Sample offline grant · 30 min remaining',
          'สิทธิ์ออฟไลน์ตัวอย่าง · เหลือ 30 นาที',
        ),
        PosTone.info,
      ),
    if (_unlocked)
      Semantics(
        liveRegion: true,
        child: PosStatusChip(
          context.tr(
            'ປົດລັອກຕົວຢ່າງແລ້ວ',
            'Sample PIN unlocked',
            'ปลดล็อก PIN ตัวอย่างแล้ว',
          ),
          PosTone.success,
        ),
      )
    else
      Align(
        alignment: Alignment.centerLeft,
        child: PosPinPad(
          rateLimited: _attempts >= 3,
          onComplete: (pin) => setState(() {
            _unlocked = pin == '246810';
            if (!_unlocked) _attempts++;
          }),
        ),
      ),
    if (_attempts > 0 && !_unlocked)
      Semantics(
        liveRegion: true,
        child: Text(
          context.tr(
            'PIN ບໍ່ຖືກ · ລອງ $_attempts ຄັ້ງ',
            'Incorrect sample PIN · $_attempts attempts',
            'PIN ตัวอย่างไม่ถูกต้อง · ลอง $_attempts ครั้ง',
          ),
        ),
      ),
  ]);
}
