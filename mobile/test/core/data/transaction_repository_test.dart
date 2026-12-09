import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ryangunshop/core/data/app_database.dart';
import 'package:ryangunshop/core/data/transaction_repository.dart';

void main() {
  late AppDatabase database;
  late TransactionRepository repository;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    repository = TransactionRepository(database);
  });

  tearDown(() => database.close());

  test('repository checkout dan membaca nota terbaru', () async {
    await database.saveProduct(
      ProductsCompanion.insert(
        id: 'p-1',
        barcode: const Value('8990001'),
        name: 'Air Mineral',
        salePrice: 4000,
        stock: 2,
        updatedAt: DateTime(2026, 1, 1),
      ),
    );

    await repository.checkout(
      transactionId: 'TRX-0001',
      paymentMethod: 'cash',
      totalAmount: 4000,
      cashReceived: 5000,
      changeAmount: 1000,
      lines: const [
        CheckoutLine(
          productId: 'p-1',
          quantity: 1,
          unitPrice: 4000,
          subtotal: 4000,
        ),
      ],
    );

    final records = await repository.listRecent();
    expect(records, hasLength(1));
    expect(records.single.id, 'TRX-0001');
    expect(records.single.changeAmount, 1000);
    expect(records.single.itemCount, 1);
    expect(records.single.summaryTitle, 'Air Mineral');
    final summary = await repository.summaryForDay(DateTime.now());
    expect(summary.total, 4000);
    expect(summary.count, 1);

    await repository.deleteTransaction('TRX-0001', restoreStock: true);
    expect(await repository.findById('TRX-0001'), isNull);
    expect(await repository.listRecent(), isEmpty);
    expect((await database.listProducts()).single.stock, 2);
  });

  test('deleteTransaction tanpa restoreStock tidak mengubah stok', () async {
    await database.saveProduct(
      ProductsCompanion.insert(
        id: 'p-2',
        name: 'Kopi',
        salePrice: 5000,
        stock: 5,
        updatedAt: DateTime(2026, 1, 1),
      ),
    );
    await repository.checkout(
      transactionId: 'TRX-0002',
      paymentMethod: 'cash',
      totalAmount: 10000,
      cashReceived: 10000,
      changeAmount: 0,
      lines: const [
        CheckoutLine(
          productId: 'p-2',
          quantity: 2,
          unitPrice: 5000,
          subtotal: 10000,
        ),
      ],
    );
    expect((await database.listProducts()).single.stock, 3);
    await repository.deleteTransaction('TRX-0002', restoreStock: false);
    expect(await repository.findById('TRX-0002'), isNull);
    expect((await database.listProducts()).single.stock, 3);
  });
}
