import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pos_localization/pos_localization.dart';

import 'tokens.dart';

enum PosButtonKind { primary, secondary, tertiary, destructive }

class PosButton extends StatelessWidget {
  const PosButton(
    this.label, {
    super.key,
    this.onPressed,
    this.icon,
    this.busy = false,
    this.kind = PosButtonKind.primary,
    this.height = PosLayout.target,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool busy;
  final PosButtonKind kind;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final action = busy ? null : onPressed;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (busy || icon != null) ...[
          if (busy)
            const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(icon, size: 18),
          const SizedBox(width: PosSpace.sm),
        ],
        Flexible(child: Text(label)),
      ],
    );
    final style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(PosLayout.target, height)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(
          horizontal: PosCompact.controlPadding,
          vertical: PosSpace.sm,
        ),
      ),
      shape: const WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.all(PosLayout.r8)),
      ),
      animationDuration: PosLayout.motion(context, PosLayout.press),
    );
    final widget = switch (kind) {
      PosButtonKind.primary => FilledButton(
        onPressed: action,
        style: style,
        child: content,
      ),
      PosButtonKind.secondary => OutlinedButton(
        onPressed: action,
        style: style,
        child: content,
      ),
      PosButtonKind.tertiary => TextButton(
        onPressed: action,
        style: style,
        child: content,
      ),
      PosButtonKind.destructive => FilledButton(
        onPressed: action,
        style: style.copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.disabled) ? null : colors.error,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? null
                : (colors.brightness == Brightness.dark
                      ? const Color(0xFF111513)
                      : Colors.white),
          ),
        ),
        child: content,
      ),
    };
    return Semantics(liveRegion: busy, child: widget);
  }
}

class PosIconButton extends StatelessWidget {
  const PosIconButton(
    this.icon,
    this.label, {
    super.key,
    this.onPressed,
    this.kind = PosButtonKind.tertiary,
    this.busy = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final PosButtonKind kind;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final progress = busy
        ? context.tr('ກຳລັງເຮັດວຽກ', 'In progress', 'กำลังดำเนินการ')
        : null;
    final action = busy ? null : onPressed;
    final glyph = busy
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(icon, size: PosCompact.icon);
    const target = BoxConstraints(
      minWidth: PosLayout.target,
      minHeight: PosLayout.target,
    );
    return Semantics(
      liveRegion: busy,
      label: progress,
      child: switch (kind) {
        PosButtonKind.primary => IconButton.filled(
          tooltip: label,
          onPressed: action,
          icon: glyph,
          constraints: target,
        ),
        PosButtonKind.secondary => IconButton.outlined(
          tooltip: label,
          onPressed: action,
          icon: glyph,
          constraints: target,
        ),
        PosButtonKind.tertiary => IconButton(
          tooltip: label,
          onPressed: action,
          icon: glyph,
          constraints: target,
        ),
        PosButtonKind.destructive => IconButton.filled(
          tooltip: label,
          onPressed: action,
          icon: glyph,
          constraints: target,
          style: IconButton.styleFrom(
            backgroundColor: colors.error,
            foregroundColor: colors.brightness == Brightness.dark
                ? const Color(0xFF111513)
                : Colors.white,
          ),
        ),
      },
    );
  }
}

class PosPanel extends StatelessWidget {
  const PosPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(PosCompact.panel),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(PosLayout.r12),
        side: BorderSide(
          color: colors.outlineVariant,
          width: PosCompact.hairline,
        ),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

class PosStatusChip extends StatelessWidget {
  const PosStatusChip(this.label, this.tone, {super.key, this.icon});
  final String label;
  final PosTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Color(tone.fill),
      borderRadius: const BorderRadius.all(PosLayout.r8),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: PosSpace.sm,
        vertical: PosSpace.xs,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon ?? tone.icon, size: 15, color: Color(tone.ink)),
          const SizedBox(width: PosSpace.xs),
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelSmall!
                  .copyWith(color: Color(tone.ink)),
            ),
          ),
        ],
      ),
    ),
  );
}

enum PosSync { pending, committed, stale, conflict }

class PosSyncIndicator extends StatelessWidget {
  const PosSyncIndicator(this.state, {super.key, this.lastUpdated});
  final PosSync state;
  final String? lastUpdated;

  @override
  Widget build(BuildContext context) {
    final (label, tone, icon) = switch (state) {
      PosSync.pending => (
        context.tr('ລໍຖ້າສົ່ງ', 'Pending', 'รอส่ง'),
        PosTone.info,
        LucideIcons.cloudUpload,
      ),
      PosSync.committed => (
        context.tr('ຢືນຢັນແລ້ວ', 'Confirmed', 'ยืนยันแล้ว'),
        PosTone.success,
        LucideIcons.circleCheck,
      ),
      PosSync.stale => (
        context.tr('ອອບລາຍ', 'Offline', 'ออฟไลน์'),
        PosTone.warning,
        LucideIcons.cloudOff,
      ),
      PosSync.conflict => (
        context.tr('ຕ້ອງກວດຄືນ', 'Review needed', 'ต้องตรวจสอบ'),
        PosTone.danger,
        LucideIcons.circleAlert,
      ),
    };
    return Semantics(
      liveRegion: true,
      child: Wrap(
        spacing: PosSpace.sm,
        runSpacing: PosSpace.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          PosStatusChip(label, tone, icon: icon),
          if (lastUpdated case final time?) Text(time),
        ],
      ),
    );
  }
}

class PosTextField extends StatelessWidget {
  const PosTextField({
    super.key,
    required this.label,
    this.controller,
    this.onChanged,
    this.validator,
    this.keyboardType,
    this.inputFormatters,
    this.focusNode,
    this.obscureText = false,
    this.initialValue,
    this.readOnly = false,
  });
  final String label;
  final String? initialValue;
  final bool obscureText, readOnly;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final FormFieldValidator<String>? validator;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    initialValue: initialValue,
    obscureText: obscureText,
    readOnly: readOnly,
    autocorrect: !obscureText,
    enableSuggestions: !obscureText,
    onChanged: onChanged,
    validator: validator,
    keyboardType: keyboardType,
    inputFormatters: inputFormatters,
    focusNode: focusNode,
    decoration: InputDecoration(labelText: label),
  );
}

class PosSearchBar extends StatelessWidget {
  const PosSearchBar({
    super.key,
    required this.controller,
    required this.label,
    required this.onChanged,
    this.focusNode,
  });
  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) => TextField(
          controller: controller,
          onChanged: onChanged,
          focusNode: focusNode,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            labelText: label,
            prefixIcon: const Icon(LucideIcons.search, size: 20),
            suffixIcon: value.text.isEmpty
                ? null
                : PosIconButton(
                    LucideIcons.x,
                    context.tr('ລ້າງການຄົ້ນຫາ', 'Clear search', 'ล้างการค้นหา'),
                    onPressed: () {
                      controller.clear();
                      onChanged('');
                    },
                  ),
          ),
        ),
      );
}

class PosQuantityStepper extends StatelessWidget {
  const PosQuantityStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 1,
    this.max = 99,
  });
  final int value, min, max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      PosIconButton(
        LucideIcons.minus,
        context.tr('ຫຼຸດຈຳນວນ', 'Decrease quantity', 'ลดจำนวน'),
        onPressed: value > min ? () => onChanged(value - 1) : null,
      ),
      Semantics(
        liveRegion: true,
        label: context.tr('ຈຳນວນ', 'Quantity', 'จำนวน'),
        child: Text('$value'),
      ),
      PosIconButton(
        LucideIcons.plus,
        context.tr('ເພີ່ມຈຳນວນ', 'Increase quantity', 'เพิ่มจำนวน'),
        onPressed: value < max ? () => onChanged(value + 1) : null,
      ),
    ],
  );
}

class PosCartBar extends StatelessWidget {
  const PosCartBar({
    super.key,
    required this.count,
    required this.total,
    required this.onPressed,
  });
  final int count, total;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => PosPanel(
    padding: const EdgeInsets.symmetric(
      horizontal: PosCompact.panel,
      vertical: PosCompact.gap,
    ),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: PosCompact.gap,
      runSpacing: PosCompact.gap,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr(
                '$count ລາຍການ',
                count == 1 ? '1 item' : '$count items',
                '$count รายการ',
              ),
            ),
            Text(
              context.lak(total),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ],
        ),
        PosButton(
          context.tr('ເບິ່ງກະຕ່າ', 'View cart', 'ดูตะกร้า'),
          icon: LucideIcons.shoppingBag,
          height: PosLayout.send,
          onPressed: onPressed,
        ),
      ],
    ),
  );
}

class PosEmptyState extends StatelessWidget {
  const PosEmptyState(
    this.title,
    this.detail, {
    super.key,
    this.icon = LucideIcons.inbox,
    this.action,
  });
  final String title, detail;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) => PosPanel(
    child: Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: PosSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 30, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: PosSpace.md),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(detail, textAlign: TextAlign.center),
            if (action case final button?) ...[
              const SizedBox(height: PosSpace.lg),
              button,
            ],
          ],
        ),
      ),
    ),
  );
}

class PosErrorState extends StatelessWidget {
  const PosErrorState({
    super.key,
    required this.reference,
    required this.retry,
  });
  final String reference;
  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => PosEmptyState(
    context.tr('ໂຫຼດບໍ່ສຳເລັດ', 'Could not load', 'โหลดไม่สำเร็จ'),
    context.tr(
      'ລອງໃໝ່ · $reference',
      'Try again · $reference',
      'ลองอีกครั้ง · $reference',
    ),
    icon: LucideIcons.circleAlert,
    action: PosButton(
      context.tr('ລອງໃໝ່', 'Retry', 'ลองใหม่'),
      onPressed: retry,
    ),
  );
}

class GalleryConnection extends InheritedWidget {
  const GalleryConnection({
    super.key,
    required this.offline,
    required super.child,
  });
  final bool offline;

  static bool offlineOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<GalleryConnection>()
          ?.offline ??
      false;

  @override
  bool updateShouldNotify(GalleryConnection oldWidget) =>
      offline != oldWidget.offline;
}

String offlineExplanation(BuildContext context) => context.tr(
  'ອອບລາຍ · ເບິ່ງໄດ້ຢ່າງດຽວ',
  'Offline · Read only',
  'ออฟไลน์ · ดูได้อย่างเดียว',
);

Future<T?> posBottomSheet<T>(
  BuildContext context,
  String title,
  WidgetBuilder builder,
) {
  final offline = GalleryConnection.offlineOf(context);
  return showModalBottomSheet<T>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: PosLayout.sheet,
            reverseDuration: PosLayout.sheet,
          ),
    builder: (context) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          PosSpace.xl,
          0,
          PosSpace.xl,
          PosSpace.xl + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            const SizedBox(height: PosSpace.lg),
            GalleryConnection(
              offline: offline,
              child: Builder(builder: builder),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<String?> posConfirmDialog(
  BuildContext context,
  String title, {
  bool destructive = false,
  bool mutating = false,
}) {
  final blocked =
      (destructive || mutating) && GalleryConnection.offlineOf(context);
  return showDialog<String>(
    context: context,
    builder: (context) {
      final form = GlobalKey<FormState>();
      var reason = '';
      return AlertDialog(
        title: Text(title),
        content: blocked
            ? Text(offlineExplanation(context))
            : destructive
            ? Form(
                key: form,
                child: PosTextField(
                  label: context.tr('ເຫດຜົນ', 'Reason', 'เหตุผล'),
                  onChanged: (value) => reason = value.trim(),
                  validator: (value) => (value ?? '').trim().isEmpty
                      ? context.tr('ປ້ອນເຫດຜົນ', 'Enter a reason', 'ระบุเหตุผล')
                      : null,
                ),
              )
            : Text(
                context.tr(
                  'ຕົວຢ່າງເທົ່ານັ້ນ',
                  'Preview only',
                  'ตัวอย่างเท่านั้น',
                ),
              ),
        actions: [
          PosButton(
            context.tr('ຍົກເລີກ', 'Cancel', 'ยกเลิก'),
            kind: PosButtonKind.tertiary,
            onPressed: () => Navigator.pop(context),
          ),
          PosButton(
            context.tr('ຢືນຢັນ', 'Confirm', 'ยืนยัน'),
            kind: destructive
                ? PosButtonKind.destructive
                : PosButtonKind.primary,
            onPressed: blocked
                ? null
                : () {
                    if (!destructive || form.currentState!.validate()) {
                      Navigator.pop(context, reason);
                    }
                  },
          ),
        ],
      );
    },
  );
}

class PosTicketCard extends StatelessWidget {
  const PosTicketCard({
    super.key,
    required this.name,
    required this.id,
    required this.age,
    required this.production,
    this.payment,
    this.onTap,
  });
  final String name, id, age;
  final Widget production;
  final Widget? payment;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => PosPanel(
    padding: EdgeInsets.zero,
    child: InkWell(
      onTap: onTap,
      borderRadius: const BorderRadius.all(PosLayout.r12),
      child: Padding(
        padding: const EdgeInsets.all(PosSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: Theme.of(context).textTheme.titleLarge),
            Text('#$id · $age'),
            const SizedBox(height: PosSpace.sm),
            Wrap(
              spacing: PosSpace.sm,
              runSpacing: PosSpace.sm,
              children: [production, ?payment],
            ),
          ],
        ),
      ),
    ),
  );
}

class PosPrinterCard extends StatelessWidget {
  const PosPrinterCard({
    super.key,
    required this.name,
    required this.profile,
    required this.route,
    required this.dispatcher,
    required this.lastSeen,
    required this.status,
    this.onReview,
  });
  final String name, profile, route, dispatcher, lastSeen;
  final Widget status;
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext context) => PosPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, style: Theme.of(context).textTheme.titleLarge),
        Text('$profile · $route'),
        Text('$dispatcher · $lastSeen'),
        const SizedBox(height: PosSpace.md),
        status,
        if (onReview != null)
          PosButton(
            context.tr('ກວດຄືນ', 'Review', 'ตรวจสอบ'),
            kind: PosButtonKind.tertiary,
            onPressed: onReview,
          ),
      ],
    ),
  );
}

class PosPinPad extends StatefulWidget {
  const PosPinPad({
    super.key,
    required this.onComplete,
    this.rateLimited = false,
  });
  final ValueChanged<String> onComplete;
  final bool rateLimited;

  @override
  State<PosPinPad> createState() => _PosPinPadState();
}

class _PosPinPadState extends State<PosPinPad> {
  String _digits = '';

  void _press(String digit) {
    if (widget.rateLimited) return;
    if (digit.isEmpty) {
      if (_digits.isNotEmpty) {
        setState(() => _digits = _digits.substring(0, _digits.length - 1));
      }
    } else if (_digits.length < 6) {
      setState(() => _digits += digit);
      if (_digits.length == 6) {
        widget.onComplete(_digits);
        setState(() => _digits = '');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Focus(
    onKeyEvent: (_, event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      final digit = event.character;
      if (digit != null && RegExp(r'^[0-9]$').hasMatch(digit)) {
        _press(digit);
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.backspace) {
        _press('');
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: Column(
      children: [
        Semantics(
          liveRegion: true,
          label: context.tr(
            '${_digits.length} ຈາກ 6 ຕົວເລກ',
            '${_digits.length} of 6 digits',
            '${_digits.length} จาก 6 หลัก',
          ),
          child: ExcludeSemantics(
            child: Text(
              List.generate(
                6,
                (i) => i < _digits.length ? '●' : '○',
              ).join('  '),
            ),
          ),
        ),
        const SizedBox(height: PosSpace.md),
        if (widget.rateLimited)
          PosStatusChip(
            context.tr('ລອງໃໝ່ພາຍຫຼັງ', 'Try again later', 'ลองใหม่ภายหลัง'),
            PosTone.warning,
          ),
        for (final row in ['123', '456', '789', ' 0⌫'])
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final digit in row.split(''))
                if (digit == ' ')
                  const SizedBox(width: 64)
                else
                  SizedBox(
                    width: 64,
                    child: digit == '⌫'
                        ? PosIconButton(
                            LucideIcons.delete,
                            context.tr('ລຶບຕົວເລກ', 'Delete digit', 'ลบตัวเลข'),
                            onPressed: widget.rateLimited
                                ? null
                                : () => _press(''),
                          )
                        : PosButton(
                            digit,
                            kind: PosButtonKind.tertiary,
                            onPressed: widget.rateLimited
                                ? null
                                : () => _press(digit),
                          ),
                  ),
            ],
          ),
      ],
    ),
  );
}
