import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_localization/pos_localization.dart';

import 'components.dart';
import 'operations_preview.dart';
import 'preview_widgets.dart';
import 'sales.dart';
import 'tokens.dart';

class ImportPreview extends StatefulWidget {
  const ImportPreview({super.key});
  @override
  State<ImportPreview> createState() => _ImportPreviewState();
}

class _ImportPreviewState extends State<ImportPreview> {
  bool _loaded = false;
  bool _validated = false;
  bool _applied = false;
  bool _skipInvalid = false;
  final _columns = [0, 0, 0];

  @override
  Widget build(BuildContext context) {
    final fields = [
      'SKU',
      context.tr('ຊື່ສິນຄ້າ', 'Product name', 'ชื่อสินค้า'),
      context.tr('ລາຄາ · ກີບ', 'Price · LAK', 'ราคา · กีบ'),
    ];
    const headers = ['item_code', 'item_name', 'retail_price'];
    final correct = _columns.indexed.every((entry) => entry.$1 == entry.$2);
    return PreviewStack([
      PreviewHeading(
        context.tr(
          'ນຳເຂົ້າລາຍການສິນຄ້າ',
          'Catalog import',
          'นำเข้ารายการสินค้า',
        ),
      ),
      if (!_loaded)
        PosButton(
          context.tr(
            'ໃຊ້ໄຟລ໌ CSV ຕົວຢ່າງ',
            'Load sample CSV',
            'โหลด CSV ตัวอย่าง',
          ),
          icon: LucideIcons.fileSpreadsheet,
          onPressed: () => setState(() => _loaded = true),
        )
      else ...[
        PreviewValue(
          'catalog-sample.csv',
          context.tr('3 ແຖວ', '3 rows', '3 แถว'),
        ),
        for (final (i, field) in fields.indexed)
          PreviewChoices(
            label: field,
            options: [
              for (final (column, name) in headers.indexed) (column, name),
            ],
            value: _columns[i],
            onChange: (value) => setState(() {
              _columns[i] = value;
              _validated = false;
              _applied = false;
            }),
          ),
        if (!correct)
          PosStatusChip(
            context.tr(
              'ໃຫ້ຈັບຄູ່ຖັນລະຫັດ, ຊື່ ແລະລາຄາ',
              'Map the SKU, name and price columns',
              'จับคู่คอลัมน์รหัส ชื่อ และราคา',
            ),
            PosTone.warning,
          ),
        PosButton(
          context.tr('ກວດຂໍ້ມູນ', 'Validate sample rows', 'ตรวจสอบแถวตัวอย่าง'),
          onPressed: correct ? () => setState(() => _validated = true) : null,
        ),
        if (_validated) ...[
          PosPanel(
            child: PreviewStack([
              PreviewValue(
                'KV-100 · ${context.label(menu.first.name)}',
                context.lak(45000),
              ),
              PreviewValue(
                'KV-101 · ${context.label(menu[1].name)}',
                context.lak(25000),
              ),
              PosStatusChip(
                context.tr(
                  'ແຖວ 3 · ລາຄາບໍ່ຖືກ',
                  'Row 3 · invalid price',
                  'แถว 3 · ราคาไม่ถูกต้อง',
                ),
                PosTone.warning,
              ),
            ]),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _skipInvalid,
            title: Text(
              context.tr(
                'ຂ້າມແຖວທີ່ລາຄາບໍ່ຖືກ',
                'Skip the invalid row',
                'ข้ามแถวที่ราคาไม่ถูกต้อง',
              ),
            ),
            onChanged: (v) => setState(() {
              _skipInvalid = v ?? false;
              _applied = false;
            }),
          ),
          PreviewApply(
            context.tr(
              'ຢືນຢັນ 2 ແຖວຕົວຢ່າງ',
              'Confirm 2 sample rows',
              'ยืนยัน 2 แถวตัวอย่าง',
            ),
            onPressed: !_skipInvalid || _applied
                ? null
                : () => setState(() => _applied = true),
          ),
          if (_applied)
            PosStatusChip(
              context.tr(
                'ກວດການນຳເຂົ້າຕົວຢ່າງແລ້ວ',
                'Sample import reviewed',
                'ตรวจสอบการนำเข้าตัวอย่างแล้ว',
              ),
              PosTone.success,
            ),
        ],
      ],
      const Divider(),
      PosButton(
        context.tr(
          'ເບິ່ງຄໍລຳສົ່ງອອກ',
          'Preview export columns',
          'ดูคอลัมน์ที่จะส่งออก',
        ),
        kind: PosButtonKind.secondary,
        onPressed: () => posBottomSheet<void>(
          context,
          context.tr('ໂຄງສ້າງ CSV', 'CSV columns', 'คอลัมน์ CSV'),
          (_) => PreviewStack([for (final field in fields) Text(field)]),
        ),
      ),
    ]);
  }
}

class ReportsPreview extends StatefulWidget {
  const ReportsPreview({super.key, this.transactions = false});
  final bool transactions;
  @override
  State<ReportsPreview> createState() => _ReportsPreviewState();
}

class _ReportsPreviewState extends State<ReportsPreview> {
  int _view = 0;
  int _branch = 0;
  bool _week = false;
  int _type = 0;

  @override
  Widget build(BuildContext context) {
    final sales = context.tr('ຍອດຂາຍ', 'Sales', 'ยอดขาย');
    final tenders = context.tr('ວິທີຊຳລະ', 'Tenders', 'วิธีชำระ');
    final shifts = context.tr('ກະວຽກ', 'Shifts', 'กะงาน');
    final branch = context.tr('ສາຂາ', 'Branch', 'สาขา');
    final amount = (_week ? 7 : 1) * (_branch == 0 ? 840000 : 430000);
    final label = context.tr(
      'ແຫຼ່ງຂໍ້ມູນ',
      'Reconciliation source',
      'แหล่งข้อมูลกระทบยอด',
    );
    final views = widget.transactions
        ? [
            sales,
            tenders,
            shifts,
            context.tr('ທຸລະກຳ', 'Transactions', 'ธุรกรรม'),
          ]
        : [sales, context.tr('ສິນຄ້າ', 'Products', 'สินค้า'), tenders, shifts];
    final content = [
      PreviewChoices(
        label: branch,
        options: [
          (0, context.tr('ວຽງຈັນ', 'Vientiane', 'เวียงจันทน์')),
          (1, context.tr('ປາກເຊ', 'Pakse', 'ปากเซ')),
        ],
        value: _branch,
        onChange: (v) => setState(() => _branch = v),
      ),
      PreviewChoices(
        label: context.tr('ຊ່ວງວັນທີ', 'Date range', 'ช่วงวันที่'),
        options: const [(false, '27/12/26'), (true, '21–27/12/26')],
        value: _week,
        onChange: (v) => setState(() => _week = v),
      ),
      PreviewChoices(
        label: context.tr('ປະເພດລາຍງານ', 'Report breakdown', 'ประเภทรายงาน'),
        options: [for (final (i, view) in views.indexed) (i, view)],
        value: _view,
        onChange: (v) => setState(() => _view = v),
      ),
      PosPanel(
        child: PreviewStack([
          PreviewHeading(views[_view]),
          if (widget.transactions && _view == 3) ...[
            PreviewChoices(
              label: context.tr(
                'ປະເພດທຸລະກຳ',
                'Transaction type',
                'ประเภทธุรกรรม',
              ),
              options: [
                (0, sales),
                (1, context.tr('ຄືນເງິນ', 'Refund', 'คืนเงิน')),
              ],
              value: _type,
              onChange: (v) => setState(() => _type = v),
            ),
            PreviewValue(
              _type == 0 ? '#R-0042' : '#RF-0003',
              context.lak(_type == 0 ? 130000 : -25000),
            ),
          ] else if (views[_view] == tenders) ...[
            PreviewValue(
              context.tr('ເງິນສົດ', 'Cash', 'เงินสด'),
              context.lak(amount ~/ 2),
            ),
            PreviewValue(
              context.tr('ເງິນໂອນ', 'Transfer', 'เงินโอน'),
              context.lak(amount - amount ~/ 2),
            ),
          ] else if (views[_view] == shifts) ...[
            const PreviewValue('VTE-01 · AM', '08:00–14:00'),
            PreviewValue(
              context.tr('ຜົນຕ່າງປິດກະ', 'Closing variance', 'ผลต่างปิดกะ'),
              context.lak(-5000),
            ),
          ] else if (_view == 1) ...[
            PreviewValue(
              context.label(menu[0].name),
              '18 × ${context.lak(45000)}',
            ),
            PreviewValue(
              context.label(menu[1].name),
              '9 × ${context.lak(25000)}',
            ),
          ] else ...[
            PreviewValue(
              context.tr('ຍອດຂາຍລວມ', 'Net sales', 'ยอดขายสุทธิ'),
              context.lak(amount),
              strong: true,
            ),
            SampleBars(
              values: [
                (context.tr('ເຊົ້າ', 'Morning', 'เช้า'), amount ~/ 2),
                (context.tr('ບ່າຍ', 'Afternoon', 'บ่าย'), amount - amount ~/ 2),
              ],
              scale: amount,
            ),
          ],
          PreviewValue(label, _view == 0 ? 'VTE-SALES-27' : 'VTE-LEDGER-27'),
          if (widget.transactions)
            PosButton(
              context.tr(
                'ເບິ່ງຕົວຢ່າງສົ່ງອອກ',
                'Preview report export',
                'ดูตัวอย่างการส่งออกรายงาน',
              ),
              kind: PosButtonKind.secondary,
              onPressed: () =>
                  previewMessage(context, context.label(previewOnly)),
            ),
        ]),
      ),
    ];
    return widget.transactions
        ? PreviewStack(content)
        : ListView.separated(
            itemCount: content.length,
            itemBuilder: (_, i) => content[i],
            separatorBuilder: (_, _) => const SizedBox(height: PosSpace.md),
          );
  }
}

class SampleBars extends StatelessWidget {
  const SampleBars({super.key, required this.values, required this.scale});
  final List<(String, int)> values;
  final int scale;
  @override
  Widget build(BuildContext context) => PreviewStack([
    for (final (label, amount) in values) ...[
      PreviewValue(label, context.lak(amount)),
      ExcludeSemantics(
        child: LinearProgressIndicator(
          value: amount / scale,
          minHeight: PosSpace.sm,
        ),
      ),
    ],
    PreviewValue(context.lak(0), context.lak(scale)),
  ]);
}

class ApprovalsPreview extends StatefulWidget {
  const ApprovalsPreview({super.key, this.embedded = false});
  final bool embedded;
  @override
  State<ApprovalsPreview> createState() => _ApprovalsPreviewState();
}

class _ApprovalsPreviewState extends State<ApprovalsPreview> {
  String? _decision;
  @override
  Widget build(BuildContext context) {
    final approve = context.tr('ອະນຸມັດ', 'Approve', 'อนุมัติ');
    final deny = context.tr('ບໍ່ອະນຸມັດ', 'Deny', 'ไม่อนุมัติ');
    final child = PosPanel(
      child: PreviewStack([
        PreviewHeading(
          context.tr(
            'ຄຳຂໍຍົກເລີກລາຍການ',
            'Item cancellation request',
            'คำขอยกเลิกรายการ',
          ),
        ),
        PreviewValue(
          'Sala 05 · #0125',
          '2 × ${context.label(menu.first.name)}',
        ),
        PreviewValue(
          context.tr('ຮອບ 2 · ສະບັບ', 'Round 2 · Version', 'รอบ 2 · เวอร์ชัน'),
          '3',
        ),
        PreviewValue(
          context.tr('ເຫດຜົນ', 'Reason', 'เหตุผล'),
          context.tr(
            'ລູກຄ້າປ່ຽນລາຍການ',
            'Guest changed the order',
            'ลูกค้าเปลี่ยนรายการ',
          ),
        ),
        for (final decision in [approve, deny])
          PreviewApply(
            decision,
            destructive: decision == deny,
            onPressed: _decision != null
                ? null
                : () async {
                    final reason = await posConfirmDialog(
                      context,
                      '$decision · #0125 · v3',
                      mutating: true,
                      destructive: decision == deny,
                    );
                    if (mounted && reason != null) {
                      setState(() => _decision = decision);
                    }
                  },
          ),
        if (_decision case final decision?)
          PosStatusChip(decision, PosTone.info),
      ]),
    );
    return widget.embedded ? child : ListView(children: [child]);
  }
}

class AdminDetailsPreview extends StatefulWidget {
  const AdminDetailsPreview(this.id, {super.key});
  final String id;
  @override
  State<AdminDetailsPreview> createState() => _AdminDetailsPreviewState();
}

class _AdminDetailsPreviewState extends State<AdminDetailsPreview> {
  int _selected = 0;
  bool _toggle = false;
  bool _awake = false;
  bool _reverseModifiers = false;
  bool _recorded = false;
  String _name = '';
  @override
  Widget build(BuildContext context) {
    final kitchen = context.label(previewStations[0]);
    final bar = context.label(previewStations[1]);
    final location = context.tr(
      'ສາຂາວຽງຈັນ',
      'Vientiane branch',
      'สาขาเวียงจันทน์',
    );
    final review = context.tr(
      'ກວດການຕັ້ງຄ່າຕົວຢ່າງ',
      'Review sample settings',
      'ตรวจสอบการตั้งค่าตัวอย่าง',
    );
    Widget choose(String title, List<String> labels) => PreviewChoices(
      label: title,
      options: [for (final (index, label) in labels.indexed) (index, label)],
      value: _selected,
      onChange: (v) => setState(() {
        _selected = v;
        _recorded = false;
      }),
    );
    Widget toggle(String title) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      value: _toggle,
      onChanged: (value) => setState(() {
        _toggle = value;
        _recorded = false;
      }),
    );
    final items = switch (widget.id) {
      'A03' => <Widget>[
        PosTextField(
          label: context.tr(
            'ຊື່ຮ້ານຕົວຢ່າງ',
            'Sample business name',
            'ชื่อธุรกิจตัวอย่าง',
          ),
          onChanged: (value) => setState(() {
            _name = value.trim();
            _recorded = false;
          }),
        ),
        PosTextField(
          label: context.tr('ສາຂາທຳອິດ', 'First store', 'สาขาแรก'),
          initialValue: location,
        ),
        PosTextField(
          label: context.tr(
            'ຈຸດຮັບເງິນທຳອິດ',
            'First register',
            'จุดรับชำระเงินแรก',
          ),
          initialValue: 'VTE-01',
        ),
        PreviewValue(
          context.tr(
            'ເຂດເວລາ ແລະສະກຸນເງິນ',
            'Time zone and currency',
            'เขตเวลาและสกุลเงิน',
          ),
          'Asia/Vientiane · LAK',
        ),
      ],
      'A06' => <Widget>[
        PreviewValue(
          context.tr(
            'ສາຂາທີ່ໄດ້ຮັບສິດ',
            'Assigned store',
            'สาขาที่ได้รับสิทธิ์',
          ),
          location,
        ),
        choose(
          context.tr(
            'ຈຸດທີ່ໄດ້ຮັບສິດ',
            'Assigned station',
            'สถานีที่ได้รับสิทธิ์',
          ),
          [kitchen, bar],
        ),
        PreviewValue(
          context.tr('ຈຸດຮັບເງິນ', 'Register', 'จุดรับชำระเงิน'),
          'VTE-01',
        ),
      ],
      'K04' => <Widget>[
        choose(
          context.tr(
            'ຈຸດທີ່ໄດ້ຮັບສິດ',
            'Assigned station',
            'สถานีที่ได้รับสิทธิ์',
          ),
          [kitchen, bar],
        ),
        toggle(
          context.tr('ສຽງແຈ້ງເຕືອນ', 'Order sound', 'เสียงแจ้งเตือนออเดอร์'),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _awake,
          title: Text(
            context.tr(
              'ເປີດໜ້າຈໍໄວ້',
              'Keep screen awake',
              'เปิดหน้าจอค้างไว้',
            ),
          ),
          onChanged: (value) => setState(() {
            _awake = value;
            _recorded = false;
          }),
        ),
        const PreviewValue('KDS-01', '14:32'),
        PosStatusChip(
          context.tr(
            'ໃຊ້ປ້າຍເຕືອນເມື່ອສຽງປິດ',
            'Visual alert when sound is off',
            'ใช้การแจ้งเตือนแบบภาพเมื่อปิดเสียง',
          ),
          PosTone.info,
        ),
      ],
      'O03' => <Widget>[
        PreviewValue(
          kitchen,
          context.tr(
            '2 ລາຍການກຳລັງກຽມ',
            '2 jobs preparing',
            'กำลังเตรียม 2 งาน',
          ),
        ),
        PreviewValue(
          bar,
          context.tr('1 ລາຍການພ້ອມ', '1 job ready', 'พร้อม 1 งาน'),
        ),
        PosStatusChip(
          context.tr(
            'KDS-01 · ອອບລາຍ · 14:28',
            'KDS-01 · Offline · 14:28',
            'KDS-01 · ออฟไลน์ · 14:28',
          ),
          PosTone.warning,
        ),
        PosStatusChip(
          context.tr(
            'PR-01 · ຜົນພິມບໍ່ແນ່ນອນ · 14:32',
            'PR-01 · Print outcome unknown · 14:32',
            'PR-01 · ไม่ทราบผลการพิมพ์ · 14:32',
          ),
          PosTone.info,
        ),
      ],
      'B04' => <Widget>[
        choose(context.tr('ໝວດສິນຄ້າ', 'Category', 'หมวดหมู่'), [
          context.label(MenuGroup.food.label),
          context.label(MenuGroup.drinks.label),
        ]),
        PreviewValue(
          context.tr('ກຸ່ມຕົວເລືອກ', 'Modifier group', 'กลุ่มตัวเลือก'),
          _selected == 0
              ? context.tr('ຄວາມເຜັດ', 'Spice level', 'ระดับความเผ็ด')
              : context.tr('ຄວາມຫວານ', 'Sweetness', 'ระดับความหวาน'),
        ),
        PreviewValue(
          context.tr('ຈຳນວນເລືອກ', 'Selection limits', 'จำนวนที่เลือกได้'),
          '1–2',
        ),
        toggle(
          context.tr(
            'ໃຫ້ເລືອກຢ່າງໜ້ອຍໜຶ່ງ',
            'Require one choice',
            'ต้องเลือกอย่างน้อยหนึ่งรายการ',
          ),
        ),
        PreviewValue(
          context.tr('ລຳດັບຕົວເລືອກ', 'Option order', 'ลำดับตัวเลือก'),
          _reverseModifiers
              ? context.tr('ພິເສດ, ປົກກະຕິ', 'Extra, Regular', 'พิเศษ, ปกติ')
              : context.tr('ປົກກະຕິ, ພິເສດ', 'Regular, Extra', 'ปกติ, พิเศษ'),
        ),
        PosButton(
          context.tr('ສະຫຼັບລຳດັບ', 'Swap option order', 'สลับลำดับตัวเลือก'),
          kind: PosButtonKind.secondary,
          onPressed: () => setState(() {
            _reverseModifiers = !_reverseModifiers;
            _recorded = false;
          }),
        ),
      ],
      'B05' => <Widget>[
        choose(context.tr('ຈຸດກຽມອາຫານ', 'Station', 'สถานี'), [kitchen, bar]),
        PreviewValue(
          context.tr(
            'ຕົວຢ່າງສິນຄ້າທີ່ສົ່ງເຂົ້າຈຸດ',
            'Sample routed item',
            'สินค้าตัวอย่างที่ส่งเข้าจุด',
          ),
          context.label(menu[_selected == 0 ? 0 : 2].name),
        ),
        PreviewValue(
          context.tr(
            'ຜູ້ຮັບຜິດຊອບ',
            'Assigned employee',
            'พนักงานที่รับผิดชอบ',
          ),
          _selected == 0 ? 'Dao' : 'Noy',
        ),
        toggle(
          context.tr('ເປີດໃຊ້ຈຸດກຽມອາຫານ', 'Enable station', 'เปิดใช้สถานี'),
        ),
      ],
      'B06' => <Widget>[
        choose(context.tr('ພະນັກງານ', 'Employee', 'พนักงาน'), ['Noi', 'Dao']),
        PreviewValue(
          context.tr('ບົດບາດ', 'Role', 'บทบาท'),
          _selected == 0 ? context.tr('ພະນັກງານ', 'Staff', 'พนักงาน') : kitchen,
        ),
        PreviewValue(
          context.tr('ສິດຕາມສາຂາ', 'Store scope', 'ขอบเขตสาขา'),
          location,
        ),
        if (_selected == 0)
          toggle(
            context.tr(
              'ສິດເບິ່ງໃບຮັບເງິນ',
              'Receipt permission',
              'สิทธิ์ดูใบเสร็จ',
            ),
          )
        else
          PreviewValue(
            context.tr('ສິດຕາມຈຸດ', 'Station scope', 'ขอบเขตสถานี'),
            kitchen,
          ),
      ],
      'B07' => <Widget>[
        choose(context.tr('ອຸປະກອນ', 'Device', 'อุปกรณ์'), [
          'VTE-01',
          'KDS-01',
        ]),
        PreviewValue(
          context.tr('ຜູກກັບຈຸດ', 'Assigned to', 'ผูกกับ'),
          _selected == 0 ? context.label(counterLabel) : kitchen,
        ),
        PreviewValue(
          context.tr('ພົບລ່າສຸດ', 'Last seen', 'พบล่าสุด'),
          _selected == 0 ? '14:32' : '14:28',
        ),
        toggle(
          context.tr(
            'ຖອນສິດອຸປະກອນໃນຕົວຢ່າງ',
            'Preview device revocation',
            'ดูตัวอย่างการเพิกถอนอุปกรณ์',
          ),
        ),
      ],
      'B11' => <Widget>[
        PreviewValue(context.tr('ສາຂາ', 'Store', 'สาขา'), location),
        PreviewValue(
          context.tr(
            'ເຂດເວລາ ແລະສະກຸນເງິນ',
            'Time zone and currency',
            'เขตเวลาและสกุลเงิน',
          ),
          'Asia/Vientiane · LAK',
        ),
        choose(
          context.tr(
            'ເວລາຕັດຍອດປະຈຳວັນ',
            'Business-day cutoff',
            'เวลาตัดรอบวันทำการ',
          ),
          ['00:00', '04:00'],
        ),
        PreviewValue(
          context.tr('ອາກອນ · ສະບັບ', 'Tax · version', 'ภาษี · เวอร์ชัน'),
          '0% · v3',
        ),
        toggle(
          context.tr(
            'ແຈ້ງເຕືອນບັນຫາການສົ່ງຂໍ້ມູນ',
            'Notify about sync alerts',
            'แจ้งเตือนปัญหาการซิงก์',
          ),
        ),
      ],
      'B12' => <Widget>[
        choose(context.tr('ປະເພດເຫດການ', 'Event filter', 'ตัวกรองเหตุการณ์'), [
          context.tr('ການເຂົ້າໃຊ້', 'Access', 'การเข้าถึง'),
          context.tr('ຄຳຂໍອະນຸມັດ', 'Approvals', 'การอนุมัติ'),
        ]),
        PreviewValue(
          _selected == 0 ? 'ACT-042 · VTE-01' : 'APR-012 · #0125',
          '27/12/2026 · 14:32',
        ),
        if (_selected == 1) const ApprovalsPreview(embedded: true),
      ],
      'B13' => <Widget>[
        PreviewValue(
          context.tr('ຈຸດຂາຍ', 'Point of sale', 'ระบบขายหน้าร้าน'),
          context.tr('ເປີດໃຊ້', 'Enabled', 'เปิดใช้งาน'),
        ),
        PreviewValue(
          context.tr('ຈໍຄົວ', 'Kitchen display', 'จอครัว'),
          context.tr('ເປີດໃຊ້', 'Enabled', 'เปิดใช้งาน'),
        ),
        PreviewValue(
          context.tr('ຈັດການແຜນ', 'Plan management', 'การจัดการแพ็กเกจ'),
          context.tr(
            'ຕົວຢ່າງສິດໃຊ້ງານ',
            'Sample entitlements',
            'สิทธิ์การใช้งานตัวอย่าง',
          ),
        ),
      ],
      'B14' => <Widget>[
        PreviewValue(
          context.tr('ສຳຮອງລ່າສຸດ', 'Last backup', 'สำรองข้อมูลล่าสุด'),
          '27/12/2026 · 02:00',
        ),
        PreviewValue(
          context.tr('ໄລຍະເກັບຂໍ້ມູນ', 'Retention', 'ระยะเวลาเก็บข้อมูล'),
          context.tr('30 ມື້', '30 days', '30 วัน'),
        ),
        choose(context.tr('ຂອບເຂດສົ່ງອອກ', 'Export scope', 'ขอบเขตการส่งออก'), [
          context.tr('ສິນຄ້າ', 'Catalog', 'แค็ตตาล็อก'),
          context.tr('ໃບຮັບເງິນ', 'Receipts', 'ใบเสร็จ'),
        ]),
        PosButton(
          context.tr(
            'ເບິ່ງຄຳຂໍຊ່ວຍເຫຼືອ',
            'Preview support request',
            'ดูตัวอย่างคำขอความช่วยเหลือ',
          ),
          kind: PosButtonKind.secondary,
          onPressed: () => posBottomSheet<void>(
            context,
            context.tr('ຄຳຂໍຕົວຢ່າງ', 'Sample support request', 'คำขอตัวอย่าง'),
            (_) => const PreviewValue('CASE-DEMO-03', 'VTE-01 · 27/12/2026'),
          ),
        ),
      ],
      _ => throw ArgumentError.value(widget.id),
    };
    final editable = const [
      'A03',
      'A06',
      'K04',
      'B04',
      'B05',
      'B06',
      'B07',
      'B11',
    ].contains(widget.id);
    return PreviewStack([
      ...items,
      if (editable)
        PreviewApply(
          review,
          onPressed: _recorded || (widget.id == 'A03' && _name.isEmpty)
              ? null
              : () => setState(() => _recorded = true),
        ),
      if (_recorded)
        PosStatusChip(
          context.tr(
            'ກວດຕົວຢ່າງແລ້ວ',
            'Preview reviewed',
            'ตรวจสอบตัวอย่างแล้ว',
          ),
          PosTone.info,
        ),
    ]);
  }
}
