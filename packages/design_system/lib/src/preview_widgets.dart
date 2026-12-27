import 'package:material_ui/material_ui.dart';

import 'components.dart';
import 'tokens.dart';

const previewOnly = (
  lo: 'ຂໍ້ມູນຕົວຢ່າງເທົ່ານັ້ນ',
  en: 'Sample data only',
  th: 'ข้อมูลตัวอย่างเท่านั้น',
);

class PreviewStack extends StatelessWidget {
  const PreviewStack(this.children, {super.key});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: PosSpace.md,
    children: children,
  );
}

class PreviewHeading extends StatelessWidget {
  const PreviewHeading(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(text, style: Theme.of(context).textTheme.titleLarge),
  );
}

class PreviewValue extends StatelessWidget {
  const PreviewValue(this.label, this.value, {super.key, this.strong = false});
  final String label, value;
  final bool strong;
  @override
  Widget build(BuildContext context) => Semantics(
    label: '$label, $value',
    child: ExcludeSemantics(
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: PosSpace.md,
        runSpacing: PosSpace.xs,
        children: [
          Text(label),
          Text(
            value,
            style: strong ? Theme.of(context).textTheme.titleMedium : null,
          ),
        ],
      ),
    ),
  );
}

class PreviewChoices<T> extends StatelessWidget {
  const PreviewChoices({
    super.key,
    required this.label,
    required this.options,
    required this.value,
    required this.onChange,
  });
  final String label;
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChange;
  @override
  Widget build(BuildContext context) => PreviewStack([
    Semantics(header: true, child: Text(label)),
    Wrap(
      spacing: PosSpace.sm,
      runSpacing: PosSpace.sm,
      children: [
        for (final (choice, text) in options)
          ChoiceChip(
            label: Text(text),
            selected: value == choice,
            onSelected: (_) => onChange(choice),
          ),
      ],
    ),
  ]);
}

class PreviewApply extends StatelessWidget {
  const PreviewApply(
    this.label, {
    super.key,
    this.onPressed,
    this.destructive = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool destructive;
  @override
  Widget build(BuildContext context) {
    final offline = GalleryConnection.offlineOf(context);
    return PreviewStack([
      if (offline) PosStatusChip(offlineExplanation(context), PosTone.warning),
      PosButton(
        label,
        kind: destructive ? PosButtonKind.destructive : PosButtonKind.primary,
        onPressed: offline ? null : onPressed,
      ),
    ]);
  }
}

void previewMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
}
