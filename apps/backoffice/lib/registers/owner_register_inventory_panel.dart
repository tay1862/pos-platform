import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../auth/owner_gateway.dart';
import 'owner_register_inventory.dart';

class OwnerRegisterInventoryPanel extends StatefulWidget {
  const OwnerRegisterInventoryPanel({
    super.key,
    required this.scope,
    required this.reader,
  });

  final StoreRef scope;
  final OwnerRegisterInventoryReader reader;

  @override
  State<OwnerRegisterInventoryPanel> createState() =>
      _OwnerRegisterInventoryPanelState();
}

class _OwnerRegisterInventoryPanelState
    extends State<OwnerRegisterInventoryPanel> {
  bool _open = false;

  @override
  void didUpdateWidget(OwnerRegisterInventoryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope ||
        !identical(oldWidget.reader, widget.reader)) {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OutlinedButton.icon(
        icon: Icon(_open ? Icons.expand_less : Icons.list_alt),
        onPressed: () => setState(() => _open = !_open),
        label: Text(
          _open
              ? context.tr(
                  'ປິດລາຍການຈຸດຂາຍ',
                  'Close registers',
                  'ปิดรายการจุดขาย',
                )
              : context.tr('ລາຍການຈຸດຂາຍ', 'Registers', 'รายการจุดขาย'),
        ),
      ),
      if (_open) ...[
        const SizedBox(height: PosSpace.sm),
        _RegisterInventory(reader: widget.reader),
      ],
    ],
  );
}

typedef _PageRequest = ({String? after, List<String?> previous});

class _RegisterInventory extends StatefulWidget {
  const _RegisterInventory({required this.reader});

  final OwnerRegisterInventoryReader reader;

  @override
  State<_RegisterInventory> createState() => _RegisterInventoryState();
}

class _RegisterInventoryState extends State<_RegisterInventory> {
  static const _historyLimit = 50;
  _PageRequest _position = (after: null, previous: const []);
  _PageRequest? _failed;
  RegisterInventoryPage? _page;
  bool _busy = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load(_position));
  }

  Future<void> _load(_PageRequest request) async {
    if (_busy) return;
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      final page = await widget.reader.readRegisters(after: request.after);
      if (!mounted || generation != _generation) return;
      setState(() {
        _page = page;
        _position = request;
        _busy = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _busy = false;
        _failed = request;
      });
    }
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  Widget _row(BuildContext context, RegisterInventoryRow row) => Padding(
    padding: const EdgeInsets.symmetric(vertical: PosSpace.sm),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(row.name, style: Theme.of(context).textTheme.titleMedium),
        Text(
          row.active
              ? context.tr(
                  'ສະຖານະ: ເປີດໃຊ້',
                  'Status: Active',
                  'สถานะ: เปิดใช้งาน',
                )
              : context.tr(
                  'ສະຖານະ: ປິດໃຊ້',
                  'Status: Inactive',
                  'สถานะ: ปิดใช้งาน',
                ),
        ),
        Text(
          context.tr('ລະຫັດ: ${row.id}', 'ID: ${row.id}', 'รหัส: ${row.id}'),
        ),
        Text(
          context.tr(
            'ເວີຊັນ: ${row.version}',
            'Version: ${row.version}',
            'เวอร์ชัน: ${row.version}',
          ),
        ),
        const Divider(),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final failed = _failed;
    final previous = _position.previous;
    final next = page?.next;
    final controlsEnabled = !_busy && failed == null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(PosSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr(
                'ຈຸດຂາຍຂອງສາຂາ · ອ່ານຢ່າງດຽວ',
                'Selected branch registers · Read only',
                'จุดขายของสาขา · อ่านอย่างเดียว',
              ),
            ),
            Text(
              context.tr(
                'ສະຖານະນີ້ແມ່ນການຕັ້ງຄ່າຈຸດຂາຍ ບໍ່ແມ່ນສະຖານະກະຂາຍ ຫຼື ອຸປະກອນ.',
                'Configured register status, not shift or device status.',
                'สถานะการตั้งค่าจุดขาย ไม่ใช่สถานะกะหรืออุปกรณ์',
              ),
            ),
            const SizedBox(height: PosSpace.md),
            if (_busy)
              const LinearProgressIndicator()
            else ...[
              if (failed != null) ...[
                PosErrorState(
                  reference: context.tr('ຈຸດຂາຍ', 'Registers', 'จุดขาย'),
                  retry: () => unawaited(_load(failed)),
                ),
                if (page != null)
                  TextButton(
                    onPressed: () => setState(() => _failed = null),
                    child: Text(
                      context.tr(
                        'ກັບຫາໜ້າທີ່ໂຫຼດຫຼ້າສຸດ',
                        'Back to last loaded page',
                        'กลับไปหน้าที่โหลดล่าสุด',
                      ),
                    ),
                  ),
              ] else if (page != null) ...[
                Text(
                  context.tr(
                    'ໜ້າ ${previous.length + 1} · ${page.items.length} ຈຸດຂາຍ',
                    'Page ${previous.length + 1} · ${page.items.length} registers',
                    'หน้า ${previous.length + 1} · ${page.items.length} จุดขาย',
                  ),
                ),
                if (next != null && previous.length >= _historyLimit)
                  Text(
                    context.tr(
                      'ຮອດຂອບເຂດໜ້າທີ່ເບິ່ງໄດ້; ໂຫຼດໜ້າທຳອິດໃໝ່.',
                      'Page navigation limit reached; reload the first page.',
                      'ถึงขีดจำกัดการเลื่อนหน้า ให้โหลดหน้าแรกใหม่',
                    ),
                  ),
                Wrap(
                  spacing: PosSpace.sm,
                  runSpacing: PosSpace.sm,
                  children: [
                    TextButton(
                      onPressed: controlsEnabled && previous.isNotEmpty
                          ? () => unawaited(
                              _load((
                                after: previous.last,
                                previous: previous.sublist(
                                  0,
                                  previous.length - 1,
                                ),
                              )),
                            )
                          : null,
                      child: Text(
                        context.tr('ໜ້າກ່ອນ', 'Previous', 'หน้าก่อน'),
                      ),
                    ),
                    TextButton(
                      onPressed:
                          controlsEnabled &&
                              next != null &&
                              previous.length < _historyLimit
                          ? () => unawaited(
                              _load((
                                after: next,
                                previous: [...previous, _position.after],
                              )),
                            )
                          : null,
                      child: Text(context.tr('ໜ້າຕໍ່ໄປ', 'Next', 'หน้าถัดไป')),
                    ),
                    TextButton(
                      onPressed: controlsEnabled
                          ? () => unawaited(_load(_position))
                          : null,
                      child: Text(
                        context.tr(
                          'ໂຫຼດຈຸດຂາຍຄືນ',
                          'Refresh registers',
                          'โหลดจุดขายใหม่',
                        ),
                      ),
                    ),
                    if (previous.isNotEmpty)
                      TextButton(
                        onPressed: controlsEnabled
                            ? () => unawaited(
                                _load((after: null, previous: const [])),
                              )
                            : null,
                        child: Text(
                          context.tr('ໜ້າທຳອິດ', 'First page', 'หน้าแรก'),
                        ),
                      ),
                  ],
                ),
                if (page.items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: PosSpace.md),
                    child: Text(
                      context.tr(
                        'ບໍ່ມີຈຸດຂາຍໃນໜ້ານີ້',
                        'No registers on this page',
                        'ไม่มีจุดขายในหน้านี้',
                      ),
                    ),
                  ),
                for (final row in page.items) _row(context, row),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
