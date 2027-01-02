import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../auth/owner_gateway.dart';
import 'owner_employee_roster.dart';

class OwnerEmployeeRosterPanel extends StatefulWidget {
  const OwnerEmployeeRosterPanel({
    super.key,
    required this.scope,
    required this.reader,
  });

  final StoreRef scope;
  final OwnerEmployeeRosterReader reader;

  @override
  State<OwnerEmployeeRosterPanel> createState() =>
      _OwnerEmployeeRosterPanelState();
}

class _OwnerEmployeeRosterPanelState extends State<OwnerEmployeeRosterPanel> {
  bool _open = false;

  @override
  void didUpdateWidget(OwnerEmployeeRosterPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope ||
        !identical(oldWidget.reader, widget.reader)) {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: PosSpace.sm,
    children: [
      PosButton(
        _open
            ? context.tr(
                'ປິດລາຍຊື່ພະນັກງານ',
                'Close employees',
                'ปิดรายชื่อพนักงาน',
              )
            : context.tr('ພະນັກງານ', 'Employees', 'พนักงาน'),
        kind: PosButtonKind.secondary,
        icon: _open ? Icons.expand_less : Icons.people_outline,
        onPressed: () => setState(() => _open = !_open),
      ),
      if (_open) _EmployeePages(reader: widget.reader),
    ],
  );
}

class _EmployeePages extends StatefulWidget {
  const _EmployeePages({required this.reader});

  final OwnerEmployeeRosterReader reader;

  @override
  State<_EmployeePages> createState() => _EmployeePagesState();
}

class _EmployeePagesState extends State<_EmployeePages> {
  List<String?> _cursors = const [null];
  late Future<EmployeeRosterPage?> _page = _read(null);

  Future<EmployeeRosterPage?> _read(String? after) async {
    try {
      return await widget.reader.readEmployees(after: after);
    } catch (_) {
      return null;
    }
  }

  void _load(List<String?> cursors) {
    final page = _read(cursors.last);
    setState(() {
      _cursors = cursors;
      _page = page;
    });
  }

  @override
  Widget build(BuildContext context) {
    final title = context.tr(
      'ພະນັກງານຂອງສາຂາ · ອ່ານຢ່າງດຽວ',
      'Selected branch employees · Read only',
      'พนักงานของสาขา · อ่านอย่างเดียว',
    );
    return PosPanel(
      padding: const EdgeInsets.all(PosCompact.panel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PosSpace.sm,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          Text(
            context.tr(
              'ກວດການມອບໝາຍໃຫ້ສາຂາ ແລະ ສິດເຮັດວຽກປັດຈຸບັນແຍກຕ່າງຫາກ.',
              'Confirm current branch assignment and work permissions separately.',
              'ตรวจสอบการมอบหมายสาขาและสิทธิ์ทำงานปัจจุบันแยกต่างหาก',
            ),
          ),
          FutureBuilder<EmployeeRosterPage?>(
            future: _page,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return Semantics(
                  liveRegion: true,
                  label: context.tr(
                    'ກຳລັງໂຫຼດລາຍຊື່ພະນັກງານ',
                    'Loading employees',
                    'กำลังโหลดรายชื่อพนักงาน',
                  ),
                  child: const LinearProgressIndicator(),
                );
              }
              final page = snapshot.data;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: PosSpace.sm,
                children: [
                  if (page == null)
                    PosErrorState(
                      reference: title,
                      retry: () => _load(_cursors),
                    )
                  else ...[
                    _navigation(context, page.next),
                    if (page.rows.isEmpty)
                      Text(
                        context.tr(
                          'ບໍ່ມີພະນັກງານໃນໜ້ານີ້',
                          'No employees on this page',
                          'ไม่มีพนักงานในหน้านี้',
                        ),
                      )
                    else
                      for (final row in page.rows) _EmployeeRow(row),
                  ],
                  if (_cursors.length > 1)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: PosButton(
                        context.tr('ໜ້າທຳອິດ', 'First page', 'หน้าแรก'),
                        kind: PosButtonKind.tertiary,
                        onPressed: () => _load(const [null]),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _navigation(BuildContext context, String? next) {
    final number = _cursors.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: PosCompact.gap,
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            context.tr('ໜ້າ $number', 'Page $number', 'หน้า $number'),
          ),
        ),
        Wrap(
          spacing: PosSpace.sm,
          runSpacing: PosCompact.gap,
          children: [
            PosButton(
              context.tr('ໜ້າກ່ອນ', 'Previous', 'หน้าก่อน'),
              kind: PosButtonKind.secondary,
              onPressed: number > 1
                  ? () => _load(_cursors.sublist(0, number - 1))
                  : null,
            ),
            PosButton(
              context.tr('ໜ້າຕໍ່ໄປ', 'Next', 'หน้าถัดไป'),
              kind: PosButtonKind.secondary,
              onPressed: next == null ? null : () => _load([..._cursors, next]),
            ),
            PosButton(
              context.tr('ໂຫຼດຄືນ', 'Refresh', 'โหลดใหม่'),
              kind: PosButtonKind.secondary,
              onPressed: () => _load(_cursors),
            ),
          ],
        ),
      ],
    );
  }
}

class _EmployeeRow extends StatelessWidget {
  const _EmployeeRow(this.row);

  final EmployeeRosterRow row;

  @override
  Widget build(BuildContext context) {
    final role = switch (row.role) {
      EmployeeRosterRole.staff => context.tr('ພະນັກງານ', 'Staff', 'พนักงาน'),
      EmployeeRosterRole.kitchen => context.tr('ຄົວ', 'Kitchen', 'ครัว'),
    };
    final status = switch (row.status) {
      EmployeeRosterStatus.active => context.tr(
        'ເປີດໃຊ້',
        'Active',
        'เปิดใช้งาน',
      ),
      EmployeeRosterStatus.inactive => context.tr(
        'ປິດໃຊ້',
        'Inactive',
        'ปิดใช้งาน',
      ),
      EmployeeRosterStatus.revoked => context.tr(
        'ຖືກຖອນສິດ',
        'Revoked',
        'ถูกเพิกถอน',
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(row.displayName, style: Theme.of(context).textTheme.titleSmall),
        Text(context.tr('ໜ້າທີ່: $role', 'Role: $role', 'หน้าที่: $role')),
        Text(
          context.tr(
            'ສະຖານະສະມາຊິກ: $status',
            'Membership status: $status',
            'สถานะสมาชิก: $status',
          ),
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
    );
  }
}
