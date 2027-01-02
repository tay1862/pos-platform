import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import 'owner_catalog_drafts.dart';

/// Controlled local-only group editor. The caller owns the draft and allocates
/// new option identities; the form never sends a command or persists anything.
class OwnerModifierDraftForm extends StatelessWidget {
  const OwnerModifierDraftForm({
    super.key,
    required this.draft,
    required this.businessLabel,
    required this.onChanged,
    required this.onAddOption,
  });

  final ModifierGroupFormDraft draft;
  final String businessLabel;
  final ValueChanged<ModifierGroupFormDraft> onChanged;
  final VoidCallback onAddOption;

  void _emit(ModifierGroupFormDraft? value) {
    if (value != null) onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final preview = draft.preview();
    final problems = draft.validate().map((issue) => issue.problem).toSet();
    final invalidRange = problems.contains(CatalogDraftProblem.selectionRange);
    final insufficientActiveOptions = problems.contains(
      CatalogDraftProblem.inactiveRequirement,
    );
    final invalidIdentities =
        problems.contains(CatalogDraftProblem.duplicateOption) ||
        problems.contains(CatalogDraftProblem.missingRetainedOption);
    return PosPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            draft.original == null
                ? context.tr(
                    'ກຸ່ມຕົວເລືອກໃໝ່',
                    'New modifier group',
                    'กลุ่มตัวเลือกใหม่',
                  )
                : context.tr(
                    'ແກ້ໄຂກຸ່ມຕົວເລືອກ',
                    'Edit modifier group',
                    'แก้ไขกลุ่มตัวเลือก',
                  ),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          Text(
            "${context.tr('ທຸລະກິດ: ', 'Business: ', 'ธุรกิจ: ')}$businessLabel",
          ),
          Text(
            context.tr(
              'ແບບຮ່າງເທົ່ານັ້ນ · ຍັງບໍ່ໄດ້ບັນທຶກ',
              'Local draft only · not saved',
              'ฉบับร่างเท่านั้น · ยังไม่บันทึก',
            ),
          ),
          const SizedBox(height: PosSpace.md),
          _ControlledDraftField(
            key: const ValueKey('modifier-group-name'),
            label: context.tr('ຊື່ກຸ່ມ', 'Group name', 'ชื่อกลุ่ม'),
            value: draft.name,
            onChanged: (value) => onChanged(draft.copyWith(name: value)),
            validator: (value) => catalogDraftName(value ?? '') == null
                ? _nameError(context)
                : null,
          ),
          const SizedBox(height: PosSpace.md),
          _ControlledDraftField(
            key: const ValueKey('modifier-group-min'),
            label: context.tr(
              'ເລືອກຕ່ຳສຸດ',
              'Minimum selections',
              'เลือกขั้นต่ำ',
            ),
            value: draft.minSelectText,
            onChanged: (value) =>
                onChanged(draft.copyWith(minSelectText: value)),
            validator: (value) =>
                catalogDraftSelectionCount(value ?? '') == null
                ? _countError(context)
                : null,
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: PosSpace.md),
          _ControlledDraftField(
            key: const ValueKey('modifier-group-max'),
            label: context.tr(
              'ເລືອກສູງສຸດ',
              'Maximum selections',
              'เลือกสูงสุด',
            ),
            value: draft.maxSelectText,
            onChanged: (value) =>
                onChanged(draft.copyWith(maxSelectText: value)),
            validator: (value) =>
                catalogDraftSelectionCount(value ?? '') == null
                ? _countError(context)
                : null,
            keyboardType: TextInputType.number,
          ),
          if (invalidRange || insufficientActiveOptions) ...[
            const SizedBox(height: PosSpace.sm),
            Semantics(
              key: const ValueKey('modifier-selection-errors'),
              container: true,
              liveRegion: true,
              child: DefaultTextStyle.merge(
                style: TextStyle(color: Theme.of(context).colorScheme.error),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: PosCompact.gap,
                  children: [
                    if (invalidRange)
                      Text(
                        context.tr(
                          'ຕ່ຳສຸດຕ້ອງບໍ່ເກີນສູງສຸດ ແລະສູງສຸດບໍ່ເກີນຈຳນວນຕົວເລືອກ',
                          'Minimum must not exceed maximum; maximum must not exceed option count',
                          'ขั้นต่ำต้องไม่เกินขั้นสูง และขั้นสูงต้องไม่เกินจำนวนตัวเลือก',
                        ),
                      ),
                    if (insufficientActiveOptions)
                      Text(
                        context.tr(
                          'ເປີດໃຊ້ຕົວເລືອກໃຫ້ພໍຕາມຈຳນວນຕ່ຳສຸດ',
                          'Enable enough options to meet the minimum',
                          'เปิดตัวเลือกให้พอสำหรับจำนวนขั้นต่ำ',
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: PosSpace.md),
          Text(
            context.tr('ຕົວເລືອກ', 'Options', 'ตัวเลือก'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (invalidIdentities)
            Text(
              context.tr(
                'ຕົວເລືອກຊ້ຳ ຫຼືຂາດຫາຍ · ກູ້ແບບຮ່າງເດີມກ່ອນແກ້ໄຂ',
                'Duplicate or missing option identity · restore the original draft before editing options',
                'รหัสตัวเลือกซ้ำหรือหาย · กู้คืนฉบับร่างเดิมก่อนแก้ไขตัวเลือก',
              ),
              key: const ValueKey('modifier-invalid-identities'),
            )
          else
            for (var i = 0; i < draft.options.length; i++) _option(context, i),
          const SizedBox(height: PosSpace.sm),
          PosButton(
            context.tr('ເພີ່ມຕົວເລືອກ', 'Add option', 'เพิ่มตัวเลือก'),
            key: const ValueKey('modifier-add-option'),
            kind: PosButtonKind.secondary,
            onPressed: invalidIdentities ? null : onAddOption,
          ),
          const SizedBox(height: PosSpace.sm),
          if (preview == null)
            Text(
              context.tr(
                'ກວດຊື່, ລາຄາ ແລະຈຳນວນທີ່ເລືອກ',
                'Correct names, prices and selection limits',
                'ตรวจสอบชื่อ ราคา และจำนวนที่เลือก',
              ),
              key: const ValueKey('modifier-draft-invalid'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            )
          else
            _preview(context, preview),
        ],
      ),
    );
  }

  String _nameError(BuildContext context) => context.tr(
    'ໃສ່ຊື່ທີ່ຖືກຕ້ອງ',
    'Enter a valid name',
    'กรอกชื่อที่ถูกต้อง',
  );
  String _countError(BuildContext context) => context.tr(
    'ໃສ່ເລກບໍ່ຕິດລົບ',
    'Enter a valid nonnegative integer',
    'กรอกจำนวนเต็มไม่ติดลบ',
  );
  String _priceError(BuildContext context) => context.tr(
    'ໃສ່ຈຳນວນກີບເຕັມ',
    'Enter a valid whole-kip amount',
    'กรอกจำนวนกีบเต็มที่ถูกต้อง',
  );

  Widget _option(BuildContext context, int index) {
    final item = draft.options[index];
    final retained =
        draft.original?.options.any((value) => value.id == item.id) ?? false;
    void replace(ModifierOptionFormDraft next) => onChanged(
      draft.copyWith(
        options: [
          for (final existing in draft.options)
            if (existing.id == item.id) next else existing,
        ],
      ),
    );
    return KeyedSubtree(
      key: ValueKey(('modifier-row', item.id)),
      child: Padding(
        padding: const EdgeInsets.only(top: PosSpace.sm),
        child: PosPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${index + 1}. ${retained ? context.tr('ຕົວເລືອກເດີມ', 'Existing option', 'ตัวเลือกเดิม') : context.tr('ຕົວເລືອກໃໝ່', 'New option', 'ตัวเลือกใหม่')}',
              ),
              const SizedBox(height: PosSpace.sm),
              _ControlledDraftField(
                key: ValueKey(('modifier-name', item.id)),
                label: context.tr('ຊື່ຕົວເລືອກ', 'Option name', 'ชื่อตัวเลือก'),
                value: item.name,
                onChanged: (value) => replace(item.copyWith(name: value)),
                validator: (value) => catalogDraftName(value ?? '') == null
                    ? _nameError(context)
                    : null,
              ),
              const SizedBox(height: PosSpace.sm),
              _ControlledDraftField(
                key: ValueKey(('modifier-price', item.id)),
                label: context.tr(
                  'ລາຄາເພີ່ມ/ຫຼຸດ (ກີບ)',
                  'Price change (LAK)',
                  'ราคาเพิ่ม/ลด (กีบ)',
                ),
                value: item.priceDeltaText,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                ),
                onChanged: (value) =>
                    replace(item.copyWith(priceDeltaText: value)),
                validator: (value) =>
                    catalogDraftOptionPrice(value ?? '') == null
                    ? _priceError(context)
                    : null,
              ),
              CheckboxListTile(
                key: ValueKey(('modifier-active', item.id)),
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('ເປີດໃຊ້', 'Active', 'ใช้งาน')),
                value: item.active,
                onChanged: (value) {
                  if (value != null) {
                    replace(item.copyWith(active: value));
                  }
                },
              ),
              Wrap(
                spacing: PosSpace.sm,
                runSpacing: PosCompact.gap,
                children: [
                  PosButton(
                    context.tr('ຂຶ້ນ', 'Move up', 'เลื่อนขึ้น'),
                    key: ValueKey(('modifier-up', item.id)),
                    kind: PosButtonKind.secondary,
                    onPressed: index == 0
                        ? null
                        : () => _emit(draft.moveOption(index, index - 1)),
                  ),
                  PosButton(
                    context.tr('ລົງ', 'Move down', 'เลื่อนลง'),
                    key: ValueKey(('modifier-down', item.id)),
                    kind: PosButtonKind.secondary,
                    onPressed: index == draft.options.length - 1
                        ? null
                        : () => _emit(draft.moveOption(index, index + 1)),
                  ),
                  if (!retained)
                    PosButton(
                      context.tr(
                        'ລົບຕົວເລືອກໃໝ່',
                        'Remove new option',
                        'ลบตัวเลือกใหม่',
                      ),
                      key: ValueKey(('modifier-remove', item.id)),
                      kind: PosButtonKind.tertiary,
                      onPressed: () => _emit(draft.removeNewOption(item.id)),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _preview(BuildContext context, ModifierDraftPreview preview) {
    String status(bool active) => active
        ? context.tr('ເປີດໃຊ້', 'Active', 'ใช้งาน')
        : context.tr('ປິດໃຊ້', 'Inactive', 'ปิดใช้งาน');
    final original = draft.original;
    String selection(String name, int min, int max) => '$name · $min–$max';
    return Column(
      key: const ValueKey('modifier-draft-preview'),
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
        if (original != null) ...[
          Text(
            context.tr('ເດີມ', 'Before', 'ก่อนแก้ไข'),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          Text(
            selection(original.name, original.minSelect, original.maxSelect),
          ),
          for (final option in original.options)
            Text(
              '${option.name} · ${context.lak(option.priceDeltaLak)} · ${status(option.active)}',
            ),
        ],
        Text(
          context.tr('ໃໝ່', 'After', 'หลังแก้ไข'),
          style: Theme.of(context).textTheme.labelLarge,
        ),
        Text(selection(preview.name, preview.minSelect, preview.maxSelect)),
        for (final option in preview.options)
          Text(
            '${option.name} · ${context.lak(option.priceDeltaLak)} · ${status(option.active)}',
            key: ValueKey(('modifier-preview-option', option.id)),
          ),
        Text(
          "${context.tr('ສະບັບ: ', 'Version: ', 'เวอร์ชัน: ')}${draft.expectedVersion}",
        ),
      ],
    );
  }
}

/// Stable row-keyed controllers preserve selection during local edits/reorder.
class _ControlledDraftField extends StatefulWidget {
  const _ControlledDraftField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    required this.validator,
    this.keyboardType,
  });
  final String label, value;
  final ValueChanged<String> onChanged;
  final FormFieldValidator<String> validator;
  final TextInputType? keyboardType;
  @override
  State<_ControlledDraftField> createState() => _ControlledDraftFieldState();
}

class _ControlledDraftFieldState extends State<_ControlledDraftField> {
  late final _controller = TextEditingController(text: widget.value);
  @override
  void didUpdateWidget(_ControlledDraftField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_controller.text != widget.value) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // Each field owns its validation Form below this controller state. An
  // external controlled-value replacement can notify that descendant Form
  // during didUpdateWidget without marking an ancestor Form during its build.
  // Cross-field and identity constraints are still checked by draft.preview.
  @override
  Widget build(BuildContext context) => Form(
    autovalidateMode: AutovalidateMode.always,
    child: PosTextField(
      label: widget.label,
      controller: _controller,
      onChanged: widget.onChanged,
      validator: widget.validator,
      keyboardType: widget.keyboardType,
    ),
  );
}
