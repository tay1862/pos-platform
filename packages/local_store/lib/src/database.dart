import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

part 'database.g.dart';

/// Internal database for synthetic FND-03 only. The public store binds one
/// scope; do not export unrestricted generated tables through the app API.
@DriftDatabase(include: {'schema.drift'})
class LocalDatabase extends _$LocalDatabase {
  LocalDatabase(super.executor);

  factory LocalDatabase.open(File file) => LocalDatabase(
    NativeDatabase.createInBackground(
      file,
      setup: (db) {
        db.execute('PRAGMA foreign_keys=ON');
        db.execute('PRAGMA journal_mode=WAL');
        db.execute('PRAGMA synchronous=FULL');
      },
    ),
  );

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => transaction(() => m.createAll()),
    onUpgrade: (m, from, to) async {
      throw StateError(
        'Local schema migration $from to $to is not implemented',
      );
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys=ON');
      final row = await customSelect('PRAGMA foreign_keys').getSingle();
      if (row.read<int>('foreign_keys') != 1) {
        throw StateError('SQLite foreign-key enforcement is unavailable');
      }
    },
  );
}
