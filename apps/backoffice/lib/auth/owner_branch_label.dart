import 'package:material_ui/material_ui.dart';
import 'package:pos_localization/pos_localization.dart';

import 'owner_business_catalog.dart';
import 'owner_gateway.dart';

/// The parent keys this label by the Owner and the confirmed store.
class OwnerBranchLabel extends StatefulWidget {
  const OwnerBranchLabel({
    super.key,
    required this.store,
    required this.reader,
  });

  final StoreRef store;
  final OwnerStoreProfileReader? reader;

  @override
  State<OwnerBranchLabel> createState() => _OwnerBranchLabelState();
}

class _OwnerBranchLabelState extends State<OwnerBranchLabel> {
  late final _name = widget.reader?.readSelectedStoreName(widget.store);

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _name,
    builder: (context, snapshot) {
      final storeId = widget.store.storeId;
      final text = switch (snapshot) {
        AsyncSnapshot(data: final name?) => context.tr(
          'ສາຂາທີ່ເລືອກ · $name',
          'Selected branch · $name',
          'สาขาที่เลือก · $name',
        ),
        AsyncSnapshot(connectionState: ConnectionState.waiting) => context.tr(
          'ກຳລັງໂຫຼດຊື່ສາຂາ',
          'Loading branch name',
          'กำลังโหลดชื่อสาขา',
        ),
        _ => context.tr(
          'ລະຫັດສາຂາທີ່ເລືອກ · $storeId',
          'Selected branch ID · $storeId',
          'รหัสสาขาที่เลือก · $storeId',
        ),
      };
      return Semantics(liveRegion: true, child: Text(text));
    },
  );
}
