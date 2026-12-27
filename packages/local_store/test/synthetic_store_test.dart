import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_local_store/pos_local_store.dart';

const tenant = '10000000-0000-4000-8000-000000000001';
const storeId = '10000000-0000-4000-8000-000000000002';
const userA = '10000000-0000-4000-8000-000000000003';
const userB = '10000000-0000-4000-8000-000000000004';
const draft = '10000000-0000-4000-8000-000000000005';
const line = '10000000-0000-4000-8000-000000000006';
const ticket = '10000000-0000-4000-8000-000000000007';
const option = '00000000-0000-4000-8000-000000000004';

void main() {
  late Directory dir;
  late File database;
  late SyntheticLocalStore store;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pos-local-fixture-');
    database = File('${dir.path}/local.sqlite');
    store = SyntheticLocalStore.open(
      database,
      LocalScope(tenant, storeId, userA),
    );
  });

  tearDown(() async {
    await store.close();
    await dir.delete(recursive: true);
  });

  test(
    '157 and 5000 products with Lao/Thai/English and exact SKU search',
    () async {
      await store.seedCatalog(157);
      expect(await store.search(''), hasLength(157));
      expect(await store.search('ກາເຟ'), hasLength(53));
      expect(await store.search('กาแฟ'), hasLength(53));
      expect(await store.search('COFFEE'), hasLength(53));
      expect((await store.search('fixture-0000')).single.available, isFalse);
      await store.seedCatalog(5000);
      expect(await store.search(''), hasLength(5000));
      expect(await store.search('coffee'), hasLength(1667));
      expect((await store.search('FIXTURE-4999')).single.sku, 'FIXTURE-4999');
    },
  );

  test(
    'durable scoped draft, modifier snapshot, and checked quantity',
    () async {
      await store.seedCatalog(157);
      await store.createDraft(draft);
      final product = (await store.search('fixture-0010')).single;
      await store.setDraftTarget(draft, ticketId: ticket);
      await store.addLine(
        draftId: draft,
        lineId: line,
        productId: product.id,
        quantity: 2,
        optionId: option,
        note: 'synthetic note',
      );
      expect(await store.totalLak(draft), 32000);
      await store.setQuantity(draft, line, 3);
      expect(await store.totalLak(draft), 48000);
      await expectLater(
        store.setQuantity(draft, line, 100),
        throwsArgumentError,
      );
      await store.close();
      store = SyntheticLocalStore.open(
        database,
        LocalScope(tenant, storeId, userA),
      );
      await store.ensureCatalog(157);
      await store.resumeOrCreateDraft(draft);
      final saved = (await store.draftLines(draft)).single;
      expect(saved.quantity, 3);
      expect(saved.totalLak, 48000);
      expect(saved.unitModifierLak, 5000);
      expect(saved.note, 'synthetic note');
      expect(saved.modifierSnapshot, contains('Milk'));
      await store.seedCatalog(5000);
      expect(await store.totalLak(draft), 48000);
      await store.setQuantity(draft, line, 0);
      expect(await store.draftLines(draft), isEmpty);
    },
  );

  test('other user cannot load or retarget the first user draft', () async {
    await store.seedCatalog(157);
    await store.createDraft(draft);
    final product = (await store.search('fixture-0001')).single;
    await store.addLine(
      draftId: draft,
      lineId: line,
      productId: product.id,
      quantity: 1,
    );
    await store.close();
    store = SyntheticLocalStore.open(
      database,
      LocalScope(tenant, storeId, userB),
    );
    expect(await store.search(''), isEmpty);
    expect(await store.draftLines(draft), isEmpty);
    await expectLater(
      store.setDraftTarget(draft, newName: 'wrong scope'),
      throwsStateError,
    );
    await store.seedCatalog(157);
    await store.createDraft(draft);
    expect(await store.draftLines(draft), isEmpty);
    await store.close();
    store = SyntheticLocalStore.open(
      database,
      LocalScope(tenant, storeId, userA),
    );
    expect(await store.totalLak(draft), product.priceLak);
  });

  test('sold-out and foreign option rejected without draft change', () async {
    await store.seedCatalog(157);
    await store.createDraft(draft);
    final unavailable = (await store.search('fixture-0000')).single;
    final regular = (await store.search('fixture-0001')).single;
    await expectLater(
      store.addLine(
        draftId: draft,
        lineId: line,
        productId: unavailable.id,
        quantity: 1,
      ),
      throwsStateError,
    );
    await expectLater(
      store.addLine(
        draftId: draft,
        lineId: line,
        productId: regular.id,
        quantity: 1,
        optionId: option,
      ),
      throwsStateError,
    );
    expect(await store.draftLines(draft), isEmpty);
  });
}
