import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_localization/pos_localization.dart';

import 'components.dart';
import 'preview_widgets.dart';
import 'tokens.dart';
import 'sales.dart';

final sampleReceipts = [
  (id: 'R-0042', ticket: 'Sala 05', total: 130000, cash: 80000),
  (id: 'R-0041', ticket: 'VIP', total: 85000, cash: 85000),
];
typedef SampleReceipt = ({String id, String ticket, int total, int cash});

class ReceiptHistoryPreview extends StatefulWidget {
  const ReceiptHistoryPreview({
    super.key,
    required this.granted,
    this.owner = false,
    this.embedded = false,
  });
  final bool granted, owner, embedded;
  @override
  State<ReceiptHistoryPreview> createState() => _ReceiptHistoryPreviewState();
}

class _ReceiptHistoryPreviewState extends State<ReceiptHistoryPreview> {
  final _query = TextEditingController();
  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.granted) {
      return PosEmptyState(
        context.tr(
          'ບໍ່ມີສິດເບິ່ງໃບຮັບເງິນ',
          'Receipt access denied',
          'ไม่มีสิทธิ์ดูใบเสร็จ',
        ),
        context.tr(
          'ຂໍສິດຈາກເຈົ້າຂອງຮ້ານ',
          'An owner can grant receipt access.',
          'เจ้าของร้านสามารถอนุญาตให้ดูใบเสร็จได้',
        ),
        icon: LucideIcons.lock,
      );
    }
    final query = _query.text.trim().toLowerCase();
    final matches = sampleReceipts.where(
      (r) => '${r.id} ${r.ticket}'.toLowerCase().contains(query),
    );
    final children = [
      PosSearchBar(
        controller: _query,
        label: context.tr('ຄົ້ນຫາໃບຮັບເງິນ', 'Search receipts', 'ค้นหาใบเสร็จ'),
        onChanged: (_) => setState(() {}),
      ),
      if (matches.isEmpty)
        PosEmptyState(
          context.tr('ບໍ່ພົບໃບຮັບເງິນ', 'No receipts found', 'ไม่พบใบเสร็จ'),
          context.tr(
            'ລອງຄົ້ນຫາດ້ວຍເລກໃບຮັບເງິນ',
            'Try a receipt number.',
            'ลองค้นหาด้วยเลขที่ใบเสร็จ',
          ),
        ),
      for (final r in matches)
        PosPanel(
          padding: EdgeInsets.zero,
          child: ListTile(
            minTileHeight: PosLayout.target,
            title: Text('#${r.id} · ${r.ticket}'),
            subtitle: Text('${context.lak(r.total)} · 27/12/2026'),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => posBottomSheet<void>(
              context,
              '#${r.id}',
              (_) =>
                  FinancePreview('F05-detail', receipt: r, owner: widget.owner),
            ),
          ),
        ),
    ];
    return widget.embedded
        ? PreviewStack(children)
        : ListView.separated(
            itemCount: children.length,
            itemBuilder: (_, index) => children[index],
            separatorBuilder: (_, _) => const SizedBox(height: PosSpace.md),
          );
  }
}

class FinancePreview extends StatefulWidget {
  const FinancePreview(this.id, {super.key, this.receipt, this.owner = false});
  final String id;
  final SampleReceipt? receipt;
  final bool owner;
  @override
  State<FinancePreview> createState() => _FinancePreviewState();
}

class _FinancePreviewState extends State<FinancePreview> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  String _reason = '';
  bool _confirmed = false;
  bool _unknown = false;
  bool _copy = false;
  bool _blind = true;
  bool _cashIn = true;
  SampleReceipt get _receipt => widget.receipt ?? sampleReceipts.first;
  int? get _value => int.tryParse(_amount.text);

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _mark() => setState(() => _confirmed = true);

  Widget _amountField(String label) => PosTextField(
    label: label,
    controller: _amount,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(8),
    ],
    onChanged: (_) => setState(() => _confirmed = false),
  );

  Widget _receiptDocument(
    BuildContext context, {
    required bool bill,
  }) => PosPanel(
    child: PreviewStack([
      PreviewHeading(
        bill
            ? context.tr(
                'ໃບແຈ້ງຍອດ · ຍັງບໍ່ຊຳລະ',
                'Bill · Unpaid',
                'ใบแจ้งยอด · ยังไม่ชำระ',
              )
            : _copy
            ? context.tr('ສຳເນົາໃບຮັບເງິນ', 'Receipt copy', 'สำเนาใบเสร็จ')
            : context.tr('ໃບຮັບເງິນ', 'Receipt', 'ใบเสร็จ'),
      ),
      Text(bill ? '#0125 · Sala 05' : '#${_receipt.id} · ${_receipt.ticket}'),
      if (_receipt.total == 130000) ...[
        PreviewValue(
          '2 × ${context.label(menu.first.name)}',
          context.lak(90000),
        ),
        PreviewValue('2 × ${context.label(menu[5].name)}', context.lak(40000)),
      ] else
        PreviewValue(
          '1 × ${context.label(menu[3].name)}',
          context.lak(_receipt.total),
        ),
      PreviewValue(
        context.tr('ສ່ວນຫຼຸດ', 'Discount', 'ส่วนลด'),
        context.lak(0),
      ),
      PreviewValue(context.tr('ອາກອນ', 'Tax', 'ภาษี'), context.lak(0)),
      PreviewValue(
        context.tr('ຍອດລວມ', 'Total', 'ยอดรวม'),
        context.lak(_receipt.total),
        strong: true,
      ),
      if (!bill) ..._tenders(context),
    ]),
  );

  List<Widget> _tenders(BuildContext context) => [
    PreviewValue(
      context.tr('ເງິນສົດ', 'Cash', 'เงินสด'),
      context.lak(_receipt.cash),
    ),
    PreviewValue(
      context.tr('ເງິນໂອນ', 'Transfer', 'เงินโอน'),
      context.lak(_receipt.total - _receipt.cash),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final bill = widget.id == 'F01';
    final success = widget.id == 'F04';
    final offline = GalleryConnection.offlineOf(context);
    if (bill || success || widget.id == 'F05-detail') {
      return PreviewStack([
        if (success)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              context.tr(
                'ຈຳລອງຜົນຊຳລະບໍ່ແນ່ນອນ',
                'Simulate unknown payment outcome',
                'จำลองกรณีไม่ทราบผลการชำระ',
              ),
            ),
            value: _unknown,
            onChanged: (value) => setState(() => _unknown = value),
          ),
        if (_unknown)
          PosStatusChip(
            context.tr(
              'ກຳລັງກວດຜົນການຈ່າຍ — ຢ່າຮັບເງິນຊ້ຳ',
              'Checking payment outcome. Do not collect again.',
              'กำลังตรวจสอบผลการชำระ อย่ารับเงินซ้ำ',
            ),
            PosTone.warning,
          )
        else ...[
          if (success)
            PosStatusChip(
              context.tr(
                'ການຊຳລະຕົວຢ່າງສຳເລັດ',
                'Sample payment complete',
                'ชำระเงินตัวอย่างสำเร็จ',
              ),
              PosTone.success,
            ),
          _receiptDocument(context, bill: bill),
          PosButton(
            bill
                ? context.tr(
                    'ເບິ່ງຄິວພິມໃບແຈ້ງຍອດ',
                    'Preview bill print job',
                    'ดูตัวอย่างงานพิมพ์ใบแจ้งยอด',
                  )
                : success
                ? context.tr(
                    'ເບິ່ງຄິວພິມໃບຮັບເງິນ',
                    'Preview receipt print job',
                    'ดูตัวอย่างงานพิมพ์ใบเสร็จ',
                  )
                : context.tr(
                    'ພິມຊ້ຳແບບສຳເນົາ',
                    'Preview COPY reprint',
                    'ดูตัวอย่างการพิมพ์สำเนา',
                  ),
            icon: LucideIcons.printer,
            onPressed: () => setState(() {
              _confirmed = true;
              _copy = !bill && !success;
            }),
          ),
          if (_confirmed)
            Semantics(
              liveRegion: true,
              child: PosStatusChip(
                context.tr(
                  'ຄິວພິມຈຳລອງ · ບໍ່ມີໃບພິມຈິງ',
                  'Simulated print job · no physical output',
                  'งานพิมพ์จำลอง · ไม่ได้พิมพ์จริง',
                ),
                PosTone.info,
              ),
            ),
          if (_copy)
            PreviewValue(
              context.tr(
                'ບັນທຶກການພິມຊ້ຳຕົວຢ່າງ',
                'Sample reprint audit',
                'บันทึกการพิมพ์ซ้ำตัวอย่าง',
              ),
              'VTE-01 · COPY · #${_receipt.id} · 14:32',
            ),
          if (success)
            PosButton(
              context.tr('ສຳເລັດ', 'Finish', 'เสร็จแล้ว'),
              kind: PosButtonKind.secondary,
              onPressed: () => Navigator.maybePop(context),
            ),
          if (widget.owner && !bill && !success)
            PreviewApply(
              context.tr('ກວດການຄືນເງິນ', 'Review refund', 'ตรวจสอบการคืนเงิน'),
              onPressed: () => posBottomSheet<void>(
                context,
                context.tr('ຄືນເງິນ', 'Refund', 'คืนเงิน'),
                (_) => FinancePreview('F06', receipt: _receipt),
              ),
            ),
        ],
      ]);
    }

    if (widget.id == 'F02–03') {
      return PreviewStack([
        PreviewValue(
          context.tr('ບິນອໍເດີ', 'Ticket', 'บิลออเดอร์'),
          'Sala 05 · #0125',
        ),
        PreviewValue(
          context.tr(
            'ເລກທີໃບແຈ້ງຍອດ',
            'Sample quote version',
            'เวอร์ชันยอดชำระตัวอย่าง',
          ),
          '3',
        ),
        PosPaymentSelector(
          total: _receipt.total,
          onPreview: () => posBottomSheet<void>(
            context,
            context.tr(
              'ຜົນຊຳລະຕົວຢ່າງ',
              'Sample receipt outcome',
              'ผลการชำระตัวอย่าง',
            ),
            (_) => FinancePreview('F04', receipt: _receipt),
          ),
        ),
      ]);
    }

    if (widget.id == 'F06') {
      return PreviewStack([
        PreviewHeading(
          context.tr(
            'ຄືນເງິນຕາມວິທີຊຳລະເດີມ',
            'Refund to original tenders',
            'คืนเงินตามช่องทางเดิม',
          ),
        ),
        PreviewValue(
          context.tr('ໃບຮັບເງິນເດີມ', 'Original receipt', 'ใบเสร็จเดิม'),
          '#${_receipt.id}',
        ),
        ..._tenders(context),
        PreviewValue(
          context.tr('ຄືນທັງໝົດ', 'Full refund', 'คืนเงินเต็มจำนวน'),
          context.lak(_receipt.total),
          strong: true,
        ),
        if (_confirmed)
          PosStatusChip(
            context.tr(
              'ກວດການຄືນເງິນຕົວຢ່າງແລ້ວ',
              'Sample refund reviewed',
              'ตรวจสอบการคืนเงินตัวอย่างแล้ว',
            ),
            PosTone.info,
          )
        else
          PreviewApply(
            context.tr('ກວດການຄືນເງິນ', 'Review refund', 'ตรวจสอบการคืนเงิน'),
            destructive: true,
            onPressed: () async {
              final reason = await posConfirmDialog(
                context,
                context.tr(
                  'ຢືນຢັນຄືນເງິນໃນຖານະເຈົ້າຂອງ (ຕົວຢ່າງ)',
                  'Confirm owner refund preview',
                  'ยืนยันตัวอย่างการคืนเงินในฐานะเจ้าของ',
                ),
                destructive: true,
              );
              if (mounted && reason != null) _mark();
            },
          ),
      ]);
    }

    const expected = 500000;
    final close = widget.id == 'F09';
    final movement = widget.id == 'F08';
    final counted = _value;
    final variance = counted == null ? null : counted - expected;
    return Form(
      key: _form,
      child: PreviewStack([
        PreviewValue(
          context.tr('ເຄື່ອງຄິດເງິນ', 'Register', 'เครื่องคิดเงิน'),
          'VTE-01',
        ),
        PreviewValue(context.tr('ກະວຽກ', 'Shift', 'กะงาน'), 'VTE-2712-AM'),
        if (close)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _blind,
            title: Text(
              context.tr(
                'ຊ່ອນຍອດຄາດໄວ້ກ່ອນນັບ',
                'Blind cash count',
                'นับเงินสดโดยซ่อนยอดที่คาดไว้',
              ),
            ),
            onChanged: (value) => setState(() => _blind = value),
          ),
        if (movement)
          PreviewChoices(
            label: context.tr('ທິດທາງ', 'Direction', 'ทิศทาง'),
            options: [
              (true, context.tr('ນຳເຂົ້າ', 'Cash in', 'เงินสดเข้า')),
              (false, context.tr('ນຳອອກ', 'Cash out', 'เงินสดออก')),
            ],
            value: _cashIn,
            onChange: (v) => setState(() {
              _cashIn = v;
              _confirmed = false;
            }),
          ),
        _amountField(
          close
              ? context.tr(
                  'ເງິນສົດທີ່ນັບໄດ້',
                  'Counted cash',
                  'เงินสดที่นับได้',
                )
              : movement
              ? context.tr('ຈຳນວນເງິນ', 'Amount', 'จำนวนเงิน')
              : context.tr('ເງິນທອນເປີດກະ', 'Opening float', 'เงินทอนเปิดกะ'),
        ),
        if (movement)
          PosTextField(
            label: context.tr('ເຫດຜົນ', 'Reason', 'เหตุผล'),
            onChanged: (v) => setState(() {
              _reason = v.trim();
              _confirmed = false;
            }),
          ),
        if (close && (!_blind || _confirmed)) ...[
          PreviewValue(
            context.tr('ເງິນສົດທີ່ຄາດໄວ້', 'Expected cash', 'เงินสดที่คาดไว้'),
            context.lak(expected),
          ),
          if (variance case final int v)
            Semantics(
              liveRegion: true,
              child: PreviewValue(
                context.tr('ຜົນຕ່າງ', 'Variance', 'ผลต่าง'),
                '${v > 0 ? '+' : ''}${context.lak(v)}',
                strong: true,
              ),
            ),
        ],
        if (_confirmed && !close)
          PreviewValue(
            movement
                ? context.tr(
                    'ລາຍການເງິນສົດຕົວຢ່າງ',
                    'Sample cash entry',
                    'รายการเงินสดตัวอย่าง',
                  )
                : context.tr(
                    'ຍອດເປີດກະຕົວຢ່າງ',
                    'Sample opening balance',
                    'ยอดเปิดกะตัวอย่าง',
                  ),
            '${movement && !_cashIn ? '−' : ''}${context.lak(counted ?? 0)}',
          ),
        PreviewApply(
          close
              ? context.tr(
                  'ກວດຍອດປິດກະ',
                  'Review closing variance',
                  'ตรวจสอบผลต่างปิดกะ',
                )
              : context.tr(
                  'ກວດລາຍການຕົວຢ່າງ',
                  'Review sample entry',
                  'ตรวจสอบรายการตัวอย่าง',
                ),
          onPressed:
              counted == null || (movement && (counted == 0 || _reason.isEmpty))
              ? null
              : _mark,
        ),
        if (close && _confirmed)
          PosButton(
            context.tr(
              'ຢືນຢັນການກວດຕົວຢ່າງ',
              'Confirm close preview',
              'ยืนยันตัวอย่างปิดกะ',
            ),
            kind: PosButtonKind.secondary,
            onPressed: offline
                ? null
                : () => previewMessage(context, context.label(previewOnly)),
          ),
      ]),
    );
  }
}
