import 'package:material_ui/material_ui.dart';
import 'package:pos_localization/pos_localization.dart';

import 'components.dart';
import 'preview_widgets.dart';
import 'tokens.dart';
import 'sales.dart';

const previewStations = [
  (lo: 'ຄົວ', en: 'Kitchen', th: 'ครัว'),
  (lo: 'ບານ້ຳ', en: 'Bar', th: 'บาร์เครื่องดื่ม'),
  (lo: 'ຄາເຟ່', en: 'Cafe', th: 'คาเฟ่'),
];
const counterLabel = (lo: 'ຈຸດຮັບເງິນ', en: 'Counter', th: 'เคาน์เตอร์');
const ticketNames = ['Sala 05 · #0125', 'VIP · #0126', 'Takeaway · #0127'];
const ticketTotals = [130000, 85000, 45000];

class TicketWorkflowPreview extends StatefulWidget {
  const TicketWorkflowPreview(this.id, {super.key});
  final String id;
  @override
  State<TicketWorkflowPreview> createState() => _TicketWorkflowPreviewState();
}

class _TicketWorkflowPreviewState extends State<TicketWorkflowPreview> {
  int _source = 0;
  int _target = 1;
  int _cancelCount = 1;
  final _units = <int>{};
  String _newName = '';
  bool _done = false;
  bool _move = false;
  int _moveTo = 1;
  bool _started = false;
  bool _ready = false;
  bool _busy = false;
  bool _retried = false;

  @override
  Widget build(BuildContext context) => switch (widget.id) {
    'S08' => _merge(context),
    'S09' => _split(context),
    'S10' => _cancel(context),
    'S11' => _handoff(context),
    'S12' => _sync(context),
    _ => _rename(context),
  };

  Widget _rename(BuildContext context) => PreviewStack([
    PreviewValue(
      context.tr('ບິນປັດຈຸບັນ', 'Current ticket', 'บิลปัจจุบัน'),
      ticketNames.first,
    ),
    PreviewValue(context.tr('ສະບັບບິນ', 'Ticket version', 'เวอร์ชันบิล'), '3'),
    PreviewChoices(
      label: context.tr('ການປ່ຽນແປງ', 'Ticket action', 'การดำเนินการกับบิล'),
      options: [
        (false, context.tr('ປ່ຽນຊື່', 'Rename', 'เปลี่ยนชื่อ')),
        (true, context.tr('ຍ້າຍບິນ', 'Move', 'ย้ายบิล')),
      ],
      value: _move,
      onChange: (value) => setState(() {
        _move = value;
        _done = false;
      }),
    ),
    if (_move) ...[
      PreviewChoices(
        label: context.tr('ຊື່ຈຸດໃໝ່', 'Destination label', 'ป้ายชื่อปลายทาง'),
        options: [
          (1, context.tr('ລະບຽງ', 'Terrace', 'ระเบียง')),
          (2, context.tr('ໜ້າຮ້ານ', 'Front counter', 'เคาน์เตอร์หน้าร้าน')),
        ],
        value: _moveTo,
        onChange: (value) => setState(() {
          _moveTo = value;
          _done = false;
        }),
      ),
      Text(
        context.tr(
          'ຍ້າຍປ້າຍຊື່ໃນສາຂາດຽວກັນ · ເລກບິນເດີມ',
          'Move the label within the same branch · ticket ID stays the same',
          'ย้ายป้ายชื่อภายในสาขาเดียวกัน · ใช้เลขบิลเดิม',
        ),
      ),
    ] else
      PosTextField(
        label: context.tr('ຊື່ບິນໃໝ່', 'New ticket name', 'ชื่อบิลใหม่'),
        onChanged: (s) => setState(() {
          _newName = s.trim();
          _done = false;
        }),
      ),
    if (_done)
      PosStatusChip(
        _move
            ? context.tr(
                'ກວດການຍ້າຍແລ້ວ',
                'Move preview reviewed',
                'ตรวจสอบการย้ายตัวอย่างแล้ว',
              )
            : '${context.tr('ຊື່ບິນຫຼັງປ່ຽນ', 'Renamed sample ticket', 'บิลตัวอย่างหลังเปลี่ยนชื่อ')} · $_newName',
        PosTone.info,
      ),
    PreviewApply(
      _move
          ? context.tr('ກວດການຍ້າຍ', 'Review move', 'ตรวจสอบการย้าย')
          : context.tr('ກວດຊື່ໃໝ່', 'Review rename', 'ตรวจสอบชื่อใหม่'),
      onPressed: (!_move && _newName.isEmpty) || _done
          ? null
          : () => setState(() => _done = true),
    ),
  ]);

  Widget _merge(BuildContext context) {
    final choices = [for (final (id, name) in ticketNames.indexed) (id, name)];
    return PreviewStack([
      Text(
        context.tr(
          'ລວມໄດ້ສະເພາະບິນທີ່ຍັງບໍ່ຊຳລະໃນສາຂາດຽວກັນ.',
          'Only unpaid tickets from the same branch can be merged.',
          'รวมได้เฉพาะบิลที่ยังไม่ชำระจากสาขาเดียวกัน',
        ),
      ),
      PreviewChoices(
        label: context.tr('ບິນຕົ້ນທາງ', 'Source ticket', 'บิลต้นทาง'),
        options: choices,
        value: _source,
        onChange: (value) => setState(() {
          _source = value;
          if (_source == _target) _target = (_source + 1) % choices.length;
          _done = false;
        }),
      ),
      PreviewChoices(
        label: context.tr('ບິນປາຍທາງ', 'Target ticket', 'บิลปลายทาง'),
        options: choices.where((entry) => entry.$1 != _source).toList(),
        value: _target,
        onChange: (value) => setState(() {
          _target = value;
          _done = false;
        }),
      ),
      PosPanel(
        child: PreviewStack([
          PreviewValue(
            ticketNames[_source],
            context.lak(ticketTotals[_source]),
          ),
          PreviewValue(
            ticketNames[_target],
            context.lak(ticketTotals[_target]),
          ),
          PreviewValue(
            context.tr('ຍອດຫຼັງລວມ', 'Combined amount', 'ยอดหลังรวม'),
            context.lak(ticketTotals[_source] + ticketTotals[_target]),
            strong: true,
          ),
          Text(
            context.tr(
              'ຮອບເດີມ ແລະວຽກຄົວຍັງຢູ່ຄົບ.',
              'Existing rounds and kitchen jobs are retained.',
              'เก็บรอบออเดอร์และงานครัวเดิมไว้',
            ),
          ),
        ]),
      ),
      PreviewApply(
        context.tr(
          'ຢືນຢັນການລວມຕົວຢ່າງ',
          'Confirm merge preview',
          'ยืนยันตัวอย่างการรวมบิล',
        ),
        onPressed: _done ? null : () => setState(() => _done = true),
      ),
      if (_done)
        PosStatusChip(
          context.tr(
            'ກວດການລວມແລ້ວ',
            'Merge preview reviewed',
            'ตรวจสอบตัวอย่างการรวมแล้ว',
          ),
          PosTone.info,
        ),
    ]);
  }

  Widget _split(BuildContext context) {
    final linePrices = [45000, 45000, 20000, 20000];
    final moving = _units.fold(0, (total, index) => total + linePrices[index]);
    return PreviewStack([
      PreviewValue(
        context.tr('ບິນຕົ້ນທາງ', 'Source ticket', 'บิลต้นทาง'),
        ticketNames.first,
      ),
      PreviewHeading(
        context.tr(
          'ເລືອກໜ່ວຍທີ່ຈະແຍກ',
          'Select individual units',
          'เลือกสินค้าแต่ละหน่วยที่จะแยก',
        ),
      ),
      for (final (index, price) in linePrices.indexed)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            '${context.label(menu[index < 2 ? 0 : 5].name)} · #${index + 1}',
          ),
          subtitle: Text(context.lak(price)),
          value: _units.contains(index),
          onChanged:
              _done ||
                  (!_units.contains(index) &&
                      _units.length == linePrices.length - 1)
              ? null
              : (selected) => setState(() {
                  if (selected ?? false) {
                    _units.add(index);
                  } else {
                    _units.remove(index);
                  }
                }),
        ),
      Text(
        context.tr(
          'ຕ້ອງເຫຼືອຢ່າງໜ້ອຍໜຶ່ງໜ່ວຍໃນບິນເດີມ.',
          'At least one unit must stay on the source ticket.',
          'ต้องเหลืออย่างน้อยหนึ่งหน่วยในบิลเดิม',
        ),
      ),
      PosTextField(
        label: context.tr('ຊື່ບິນໃໝ່', 'New ticket name', 'ชื่อบิลใหม่'),
        onChanged: (s) => setState(() {
          _newName = s.trim();
          _done = false;
        }),
      ),
      PosPanel(
        child: PreviewStack([
          PreviewValue(
            context.tr('ຍອດຍ້າຍໄປ', 'Amount to move', 'ยอดที่ย้าย'),
            context.lak(moving),
            strong: true,
          ),
          PreviewValue(
            context.tr(
              'ຍອດເຫຼືອໃນບິນເດີມ',
              'Remaining on source',
              'ยอดคงเหลือในบิลเดิม',
            ),
            context.lak(ticketTotals.first - moving),
          ),
        ]),
      ),
      PreviewApply(
        context.tr(
          'ຢືນຢັນການແຍກຕົວຢ່າງ',
          'Confirm split preview',
          'ยืนยันตัวอย่างการแยกบิล',
        ),
        onPressed: _units.isEmpty || _newName.isEmpty || _done
            ? null
            : () => setState(() => _done = true),
      ),
      if (_done)
        PosStatusChip(
          context.tr(
            'ກວດການແຍກແລ້ວ',
            'Split preview reviewed',
            'ตรวจสอบตัวอย่างการแยกแล้ว',
          ),
          PosTone.info,
        ),
    ]);
  }

  Widget _cancel(BuildContext context) => PreviewStack([
    PreviewValue(
      context.tr('ລາຍການຮອບ 2', 'Round 2 item', 'รายการรอบ 2'),
      context.label(menu.first.name),
    ),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      value: _started,
      title: Text(
        context.tr(
          'ຄົວເລີ່ມກຽມແລ້ວ',
          'Kitchen preparation started',
          'ครัวเริ่มเตรียมแล้ว',
        ),
      ),
      onChanged: (v) => setState(() {
        _started = v;
        _done = false;
      }),
    ),
    PosQuantityStepper(
      value: _cancelCount,
      min: 1,
      max: 2,
      onChanged: (value) => setState(() {
        _cancelCount = value;
        _done = false;
      }),
    ),
    if (_started)
      PosStatusChip(
        context.tr(
          'ຕ້ອງຂໍອະນຸມັດຈາກເຈົ້າຂອງ',
          'Owner approval required',
          'ต้องได้รับอนุมัติจากเจ้าของ',
        ),
        PosTone.warning,
      ),
    PreviewApply(
      _started
          ? context.tr(
              'ກວດຄຳຂໍອະນຸມັດ',
              'Review approval request',
              'ตรวจสอบคำขออนุมัติ',
            )
          : context.tr(
              'ກວດການຍົກເລີກ',
              'Review item cancellation',
              'ตรวจสอบการยกเลิกรายการ',
            ),
      destructive: true,
      onPressed: _done
          ? null
          : () async {
              final reason = await posConfirmDialog(
                context,
                context.tr(
                  'ເຫດຜົນຍົກເລີກ',
                  'Cancellation reason',
                  'เหตุผลในการยกเลิก',
                ),
                destructive: true,
              );
              if (mounted && reason != null) setState(() => _done = true);
            },
    ),
    if (_done)
      PosStatusChip(
        _started
            ? context.tr(
                'ຄຳຂໍຕົວຢ່າງລໍອະນຸມັດ',
                'Sample approval pending',
                'คำขอตัวอย่างรออนุมัติ',
              )
            : context.tr(
                'ກວດການຍົກເລີກແລ້ວ',
                'Cancellation preview reviewed',
                'ตรวจสอบตัวอย่างการยกเลิกแล้ว',
              ),
        PosTone.info,
      ),
  ]);

  Widget _handoff(BuildContext context) => PreviewStack([
    PreviewValue(ticketNames.first, '14:32'),
    Text('2 × ${context.label(menu.first.name)}'),
    PosStatusChip(
      _ready
          ? context.tr('ເສີບແລ້ວ', 'Served', 'เสิร์ฟแล้ว')
          : context.tr('ພ້ອມເສີບ', 'Ready to serve', 'พร้อมเสิร์ฟ'),
      PosTone.success,
    ),
    PreviewApply(
      context.tr(
        'ໝາຍວ່າເສີບແລ້ວ',
        'Mark sample served',
        'ทำเครื่องหมายว่าเสิร์ฟแล้ว',
      ),
      onPressed: _ready ? null : () => setState(() => _ready = true),
    ),
  ]);

  Widget _sync(BuildContext context) => PreviewStack([
    PosPanel(
      child: PreviewStack([
        PreviewValue(
          context.tr('ຮ່າງບິນ', 'Draft ticket', 'บิลฉบับร่าง'),
          '#LOCAL-03 · Sala 05',
        ),
        PosSyncIndicator(
          _retried ? PosSync.committed : PosSync.pending,
          lastUpdated: '14:32',
        ),
        if (GalleryConnection.offlineOf(context))
          PosStatusChip(offlineExplanation(context), PosTone.warning),
        PosButton(
          context.tr(
            'ລອງສົ່ງຮ່າງຕົວຢ່າງຄືນ',
            'Preview retry',
            'ลองส่งฉบับร่างตัวอย่างอีกครั้ง',
          ),
          busy: _busy,
          onPressed: _busy || _retried || GalleryConnection.offlineOf(context)
              ? null
              : () async {
                  setState(() => _busy = true);
                  await Future<void>.delayed(const Duration(milliseconds: 450));
                  if (mounted) {
                    setState(() {
                      _busy = false;
                      _retried = true;
                    });
                  }
                },
        ),
      ]),
    ),
    PosPanel(
      child: PreviewStack([
        PreviewValue(
          context.tr(
            'ສະບັບບິນຂັດແຍ້ງ',
            'Ticket version conflict',
            'เวอร์ชันบิลขัดแย้งกัน',
          ),
          '#0126 · 2 / 3',
        ),
        const PosSyncIndicator(PosSync.conflict),
        Text(
          context.tr(
            'ຮ່າງຍັງຢູ່ · ກວດຮອບຫຼ້າສຸດກ່ອນສົ່ງ.',
            'Draft retained. Review the latest round before sending.',
            'เก็บฉบับร่างไว้ ตรวจสอบออเดอร์รอบล่าสุดก่อนส่ง',
          ),
        ),
      ]),
    ),
  ]);
}

class PrinterWorkflowPreview extends StatefulWidget {
  const PrinterWorkflowPreview(this.id, {super.key});
  final String id;
  @override
  State<PrinterWorkflowPreview> createState() => _PrinterWorkflowPreviewState();
}

class _PrinterWorkflowPreviewState extends State<PrinterWorkflowPreview> {
  int _width = 80;
  int _route = 0;
  int _transport = 0;
  int _job = 0;
  bool _reviewed = false;
  bool _displaySlip = false;
  bool _copy = false;
  bool _fallback = false;

  @override
  Widget build(BuildContext context) {
    final unknown = context.tr('ບໍ່ແນ່ນອນ', 'Unknown', 'ไม่ทราบผล');
    final receipt = context.tr('ໃບຮັບເງິນ', 'Receipt', 'ใบเสร็จ');
    final kitchen = context.label(previewStations[0]);
    final bar = context.label(previewStations[1]);
    final counter = context.label(counterLabel);
    final names = [kitchen, bar, receipt];
    final label = context.tr('ຈຸດພິມ', 'Print route', 'เส้นทางการพิมพ์');
    final selectRoute = PreviewChoices(
      label: label,
      options: [for (final (index, name) in names.indexed) (index, name)],
      value: _route,
      onChange: (v) => setState(() {
        _route = v;
        _displaySlip = false;
      }),
    );
    if (widget.id == 'P01' || widget.id == 'B08') {
      return PreviewStack([
        PosPrinterCard(
          name: '$counter · PR-01',
          profile: 'LAN · 80 mm',
          route: receipt,
          dispatcher: 'VTE-01',
          lastSeen: '14:32',
          status: PosStatusChip(unknown, PosTone.warning),
          onReview: () => posBottomSheet<void>(
            context,
            context.tr('ຄິວພິມ', 'Print queue', 'คิวการพิมพ์'),
            (_) => const PrinterWorkflowPreview('P04'),
          ),
        ),
        PosPrinterCard(
          name: '$kitchen · PR-02',
          profile: 'LAN · 58 mm',
          route: kitchen,
          dispatcher: 'KDS-01',
          lastSeen: '14:28',
          status: PosStatusChip(
            context.tr('ອອບລາຍ', 'Offline', 'ออฟไลน์'),
            PosTone.warning,
          ),
        ),
        Wrap(
          spacing: PosSpace.sm,
          children: [
            for (final (id, title) in [
              (
                'P02',
                context.tr(
                  'ຕັ້ງຄ່າ',
                  'Setup and binding',
                  'การตั้งค่าและผูกอุปกรณ์',
                ),
              ),
              ('P03', context.tr('ເສັ້ນທາງ', 'Routes', 'เส้นทาง')),
            ])
              PosButton(
                title,
                kind: PosButtonKind.secondary,
                onPressed: () => posBottomSheet<void>(
                  context,
                  title,
                  (_) => PrinterWorkflowPreview(id),
                ),
              ),
          ],
        ),
      ]);
    }

    if (widget.id == 'P02') {
      return PreviewStack([
        PreviewValue(
          context.tr('ເຄື່ອງພິມ', 'Printer profile', 'โปรไฟล์เครื่องพิมพ์'),
          'PR-01',
        ),
        PreviewValue(
          context.tr(
            'ອຸປະກອນສົ່ງວຽກ',
            'Assigned dispatcher',
            'อุปกรณ์ส่งงานพิมพ์',
          ),
          'VTE-01',
        ),
        PreviewChoices(
          label: context.tr('ການເຊື່ອມຕໍ່', 'Transport', 'การเชื่อมต่อ'),
          options: const [(0, 'LAN'), (1, 'Bluetooth')],
          value: _transport,
          onChange: (v) => setState(() {
            _transport = v;
            _displaySlip = false;
          }),
        ),
        PreviewChoices(
          label: context.tr('ຄວາມກວ້າງເຈ້ຍ', 'Paper width', 'ความกว้างกระดาษ'),
          options: const [(58, '58 mm'), (80, '80 mm')],
          value: _width,
          onChange: (v) => setState(() {
            _width = v;
            _displaySlip = false;
          }),
        ),
        selectRoute,
        if (_transport != 0)
          PosStatusChip(
            context.tr(
              'ຕ້ອງກວດຮອງຮັບທີ່ອຸປະກອນ',
              'Verify capabilities on the device',
              'ตรวจสอบความสามารถบนอุปกรณ์',
            ),
            PosTone.warning,
          ),
        PreviewApply(
          context.tr(
            'ເບິ່ງໃບທົດສອບ',
            'Preview test slip',
            'ดูตัวอย่างสลิปทดสอบ',
          ),
          onPressed: _transport == 0
              ? () => setState(() => _displaySlip = true)
              : null,
        ),
        if (_displaySlip)
          PosPanel(
            child: PreviewStack([
              PreviewHeading(
                context.tr(
                  'ໃບທົດສອບ · ບໍ່ໄດ້ພິມ',
                  'Test slip · not printed',
                  'สลิปทดสอบ · ยังไม่ได้พิมพ์',
                ),
              ),
              PreviewValue('PR-01 · VTE-01', '${names[_route]} · $_width mm'),
            ]),
          ),
      ]);
    }

    if (widget.id == 'P03') {
      return PreviewStack([
        selectRoute,
        PreviewValue(
          context.tr(
            'ສິນຄ້າ / ປະເພດ',
            'Product / document type',
            'สินค้า / ประเภทเอกสาร',
          ),
          _route == 0
              ? context.label(menu.first.name)
              : _route == 1
              ? context.label(menu[2].name)
              : receipt,
        ),
        PreviewValue(
          context.tr('ປາຍທາງຫຼັກ', 'Primary destination', 'ปลายทางหลัก'),
          _route == 0 ? 'PR-02' : 'PR-01',
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _fallback,
          title: Text(
            context.tr(
              'ໃຊ້ຈຸດຮັບເງິນເປັນປາຍທາງສຳຮອງ',
              'Use counter as fallback',
              'ใช้เคาน์เตอร์เป็นปลายทางสำรอง',
            ),
          ),
          onChanged: _route == 2 ? null : (v) => setState(() => _fallback = v),
        ),
        PreviewValue(
          context.tr('ປາຍທາງສຳຮອງ', 'Fallback destination', 'ปลายทางสำรอง'),
          _fallback && _route != 2
              ? '$counter · PR-01'
              : context.tr('ບໍ່ມີ', 'None', 'ไม่มี'),
        ),
        PreviewApply(
          context.tr(
            'ກວດເສັ້ນທາງ',
            'Review routing preview',
            'ตรวจสอบตัวอย่างเส้นทาง',
          ),
          onPressed: () => previewMessage(context, context.label(previewOnly)),
        ),
      ]);
    }

    final states = [
      (context.tr('ລໍຖ້າ', 'Pending', 'รอดำเนินการ'), PosTone.info),
      (context.tr('ລົ້ມເຫຼວ', 'Failed', 'ล้มเหลว'), PosTone.danger),
      (context.tr('ຮັບວຽກແລ້ວ', 'Accepted', 'รับงานแล้ว'), PosTone.success),
      (unknown, PosTone.warning),
    ];
    return PreviewStack([
      PreviewValue(
        context.tr(
          'ອຸປະກອນສົ່ງວຽກດຽວ',
          'Single dispatcher',
          'อุปกรณ์ส่งงานเพียงเครื่องเดียว',
        ),
        'VTE-01',
      ),
      PreviewChoices(
        label: context.tr('ສະຖານະຄິວພິມ', 'Queue status', 'สถานะคิวการพิมพ์'),
        options: [for (final (i, state) in states.indexed) (i, state.$1)],
        value: _job,
        onChange: (v) => setState(() {
          _job = v;
          _reviewed = false;
          _copy = false;
        }),
      ),
      PosPanel(
        child: PreviewStack([
          PreviewValue('#P-004${_job + 1}', 'PR-01 · $receipt'),
          PosStatusChip(states[_job].$1, states[_job].$2),
          if (_job == 3) ...[
            Text(
              context.tr(
                'ໃຫ້ກວດໃບພິມກ່ອນສົ່ງວຽກຄືນ.',
                'Check physical output before retrying.',
                'ตรวจสอบกระดาษที่พิมพ์ก่อนลองส่งซ้ำ',
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _reviewed,
              title: Text(
                context.tr(
                  'ກວດແລ້ວໃນຕົວຢ່າງ',
                  'Manually reviewed in preview',
                  'ตรวจสอบด้วยตนเองในตัวอย่างแล้ว',
                ),
              ),
              onChanged: (v) => setState(() {
                _reviewed = v ?? false;
                _copy = false;
              }),
            ),
            PreviewApply(
              context.tr(
                'ເບິ່ງວຽກພິມສຳເນົາ',
                'Preview COPY job',
                'ดูตัวอย่างงานพิมพ์สำเนา',
              ),
              onPressed: _reviewed ? () => setState(() => _copy = true) : null,
            ),
          ],
          if (_job == 1)
            PreviewApply(
              context.tr(
                'ລອງວຽກຕົວຢ່າງຄືນ',
                'Preview failed job retry',
                'ลองงานที่ล้มเหลวอีกครั้งในตัวอย่าง',
              ),
              onPressed: () => setState(() => _job = 0),
            ),
          if (_copy)
            PosStatusChip(
              context.tr(
                'ສຳເນົາ · ຄິວຈຳລອງ',
                'COPY · simulated queue',
                'สำเนา · คิวจำลอง',
              ),
              PosTone.info,
            ),
        ]),
      ),
    ]);
  }
}
