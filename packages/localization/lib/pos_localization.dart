import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

typedef PosCopy = ({String lo, String en, String th});

PosCopy copy(String lo, String en, String th) => (lo: lo, en: en, th: th);

class PosLocale {
  const PosLocale(this.locale);

  final Locale locale;

  static const supported = [Locale('lo'), Locale('en'), Locale('th')];
  static const delegates = [
    _PosDelegate(),
    ...GlobalMaterialLocalizations.delegates,
  ];

  static PosLocale of(BuildContext context) =>
      Localizations.of<PosLocale>(context, PosLocale)!;

  String text(PosCopy value) => switch (locale.languageCode) {
    'en' => value.en,
    'th' => value.th,
    _ => value.lo,
  };

  String lak(int value) {
    final number = NumberFormat.decimalPattern(locale.languageCode)
        .format(value);
    return '$number ${text(copy('₭', 'LAK', 'กีบ'))}';
  }
}

class _PosDelegate extends LocalizationsDelegate<PosLocale> {
  const _PosDelegate();
  @override
  bool isSupported(Locale locale) => PosLocale.supported.contains(locale);
  @override
  Future<PosLocale> load(Locale locale) async => PosLocale(locale);
  @override
  bool shouldReload(_PosDelegate old) => false;
}

extension PosText on BuildContext {
  String tr(String lo, String en, String th) =>
      PosLocale.of(this).text(copy(lo, en, th));
  String label(PosCopy value) => PosLocale.of(this).text(value);
  String lak(int value) => PosLocale.of(this).lak(value);
}
