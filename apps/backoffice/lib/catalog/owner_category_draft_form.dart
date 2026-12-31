import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import 'owner_catalog_drafts.dart';

/// Reusable controlled form for one category. The caller owns the draft and
/// must retain it on failure. This widget cannot send or confirm a command.
/// A caller changing the selected record/business must explicitly replace its
/// draft (after handling any unsaved changes); never silently rebind it.
class OwnerCategoryDraftForm extends StatefulWidget {
  const OwnerCategoryDraftForm({
    super.key,
    required this.draft,
    required this.businessLabel,
    required this.onChanged,
  });

  final CategoryFormDraft draft;
  final String businessLabel;
  final ValueChanged<CategoryFormDraft> onChanged;

  @override
  State<OwnerCategoryDraftForm> createState() => _OwnerCategoryDraftFormState();
}

class _OwnerCategoryDraftFormState extends State<OwnerCategoryDraftForm> {
  late final _name = TextEditingController(text: widget.draft.name);
  late final _rank = TextEditingController(text: widget.draft.sortOrderText);

  @override
  void didUpdateWidget(OwnerCategoryDraftForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync(_name, widget.draft.name);
    _sync(_rank, widget.draft.sortOrderText);
  }

  void _sync(TextEditingController controller, String value) {
    if (controller.text != value) {
      controller.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _rank.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.draft;
    final preview = draft.preview();
    return PosPanel(
      child: Form(
        autovalidateMode: AutovalidateMode.always,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              draft.original == null
                  ? context.tr('ສ້າງໝວດໃໝ່', 'New category', 'สร้างหมวดใหม่')
                  : context.tr('ແກ້ໄຂໝວດ', 'Edit category', 'แก้ไขหมวด'),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(
              "${context.tr('ທຸລະກິດ: ', 'Business: ', 'ธุรกิจ: ')}${widget.businessLabel}",
              key: const ValueKey('category-draft-business'),
            ),
            Text(
              context.tr(
                'ແບບຮ່າງເທົ່ານັ້ນ · ຍັງບໍ່ໄດ້ບັນທຶກ',
                'Local draft only · not saved',
                'ฉบับร่างเท่านั้น · ยังไม่บันทึก',
              ),
            ),
            const SizedBox(height: PosSpace.md),
            PosTextField(
              key: const ValueKey('category-draft-name'),
              label: context.tr('ຊື່ໝວດ', 'Category name', 'ชื่อหมวด'),
              controller: _name,
              onChanged: (value) =>
                  widget.onChanged(draft.copyWith(name: value)),
              validator: (value) => catalogDraftName(value ?? '') == null
                  ? context.tr(
                      'ໃສ່ຊື່ທີ່ຖືກຕ້ອງ',
                      'Enter a valid name',
                      'กรอกชื่อที่ถูกต้อง',
                    )
                  : null,
            ),
            const SizedBox(height: PosSpace.md),
            PosTextField(
              key: const ValueKey('category-draft-rank'),
              label: context.tr('ລຳດັບ', 'Sort order', 'ลำดับ'),
              controller: _rank,
              keyboardType: const TextInputType.numberWithOptions(signed: true),
              onChanged: (value) =>
                  widget.onChanged(draft.copyWith(sortOrderText: value)),
              validator: (value) =>
                  catalogDraftCategoryOrder(value ?? '') == null
                  ? context.tr(
                      'ໃສ່ເລກຈຳນວນເຕັມ',
                      'Enter a valid whole number',
                      'กรอกจำนวนเต็มที่ถูกต้อง',
                    )
                  : null,
            ),
            const SizedBox(height: PosSpace.sm),
            CheckboxListTile(
              key: const ValueKey('category-draft-archive'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                context.tr(
                  'ເກັບເຂົ້າຄັງ',
                  'Archive category',
                  'เก็บหมวดเข้าคลัง',
                ),
              ),
              value: draft.archived,
              onChanged: (value) {
                if (value != null) {
                  widget.onChanged(draft.copyWith(archived: value));
                }
              },
            ),
            if (preview == null)
              Text(
                context.tr(
                  'ກວດຄ່າກ່ອນເບິ່ງການປ່ຽນແປງ',
                  'Correct the draft before previewing changes',
                  'ตรวจสอบฉบับร่างก่อนดูการเปลี่ยนแปลง',
                ),
                key: const ValueKey('category-draft-invalid'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              )
            else
              _preview(context, draft, preview),
          ],
        ),
      ),
    );
  }

  Widget _preview(
    BuildContext context,
    CategoryFormDraft draft,
    CategoryDraftPreview preview,
  ) {
    final before = draft.original;
    String status(bool archived) => archived
        ? context.tr('ເກັບເຂົ້າຄັງ', 'Archived', 'เก็บเข้าคลัง')
        : context.tr('ເປີດໃຊ້', 'Active', 'ใช้งาน');
    return Column(
      key: const ValueKey('category-draft-preview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        Text(
          context.tr('ການປ່ຽນແປງ', 'Proposed changes', 'การเปลี่ยนแปลงที่เสนอ'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (!preview.changed)
          Text(
            context.tr('ບໍ່ມີການປ່ຽນແປງ', 'No changes', 'ไม่มีการเปลี่ยนแปลง'),
          ),
        if (before != null) ...[
          Text(
            context.tr('ເດີມ', 'Before', 'ก่อนแก้ไข'),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          Text(
            '${before.name} · ${before.sortOrder} · ${status(before.archived)}',
          ),
        ],
        Text(
          context.tr('ໃໝ່', 'After', 'หลังแก้ไข'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        Text(
          '${preview.name} · ${preview.sortOrder} · ${status(preview.archived)}',
          key: const ValueKey('category-draft-after'),
        ),
        Text(
          "${context.tr('ສະບັບ: ', 'Version: ', 'เวอร์ชัน: ')}${draft.expectedVersion}",
        ),
      ],
    );
  }
}
