import 'package:drift/drift.dart';

import 'app_database.dart';
import 'product_record.dart';
import 'sync/firestore_schema.dart';
import 'sync/outbox.dart';
import 'sync/sync_queue.dart';

class TransactionItemSnapshot {
  const TransactionItemSnapshot({
    required this.productId,
    required this.productName,
    required this.quantity,
    required this.unitPrice,
    required this.subtotal,
  });

  final String productId;
  final String productName;
  final int quantity;
  final int unitPrice;
  final int subtotal;
}

class TransactionRecord {
  const TransactionRecord({
    required this.id,
    required this.createdAt,
    required this.totalAmount,
    required this.discountAmount,
    required this.paymentMethod,
    this.cashReceived,
    this.changeAmount,
    this.itemCount = 0,
    this.summaryTitle = 'Nota tunai',
    this.items = const [],
  });

  final String id;
  final DateTime createdAt;
  final int totalAmount;
  final int discountAmount;
  final String paymentMethod;
  final int? cashReceived;
  final int? changeAmount;
  final int itemCount;
  final String summaryTitle;
  final List<TransactionItemSnapshot> items;
}

class DailySalesSummary {
  const DailySalesSummary({required this.total, required this.count});

  final int total;
  final int count;
}

abstract interface class TransactionRepository {
  factory TransactionRepository(
    AppDatabase database, {
    SyncQueue? queue,
    Future<void> Function()? beforeRead,
  }) = DriftTransactionRepository;

  Future<void> checkout({
    required String transactionId,
    required String paymentMethod,
    required int totalAmount,
    required List<CheckoutLine> lines,
    int discountAmount = 0,
    int? cashReceived,
    int? changeAmount,
    bool clearCartDraft = true,
  });

  Future<TransactionRecord?> findById(String id);

  Future<void> deleteTransaction(String id, {bool restoreStock = true});

  Future<List<TransactionRecord>> listRecent({int limit = 20});

  /// Semua nota pada [tengah malam, tengah malam berikutnya) waktu perangkat.
  Future<List<TransactionRecord>> listForDay(DateTime day);

  /// Seluruh nota pada [start, endExclusive), tanpa batas jumlah.
  Future<List<TransactionRecord>> listForPeriod(
    DateTime start,
    DateTime endExclusive,
  );

  Future<DailySalesSummary> summaryForDay(DateTime day);
}

class DriftTransactionRepository implements TransactionRepository {
  const DriftTransactionRepository(
    this.database, {
    this.queue,
    this.beforeRead,
  });

  final AppDatabase database;
  final SyncQueue? queue;
  final Future<void> Function()? beforeRead;

  @override
  Future<void> checkout({
    required String transactionId,
    required String paymentMethod,
    required int totalAmount,
    required List<CheckoutLine> lines,
    int discountAmount = 0,
    int? cashReceived,
    int? changeAmount,
    bool clearCartDraft = true,
  }) {
    final syncQueue = queue;
    return database.completeCheckout(
      transactionId: transactionId,
      paymentMethod: paymentMethod,
      totalAmount: totalAmount,
      discountAmount: discountAmount,
      lines: lines,
      cashReceived: cashReceived,
      changeAmount: changeAmount,
      clearCartDraft: clearCartDraft,
      afterWrite: syncQueue == null
          ? null
          : () => _enqueueTransaction(syncQueue, transactionId),
    );
  }

  @override
  Future<TransactionRecord?> findById(String id) async {
    await beforeRead?.call();
    final row = await (database.select(
      database.transactions,
    )..where((row) => row.id.equals(id))).getSingleOrNull();
    if (row == null) return null;
    final itemRows = await (database.select(
      database.transactionItems,
    )..where((item) => item.transactionId.equals(row.id))).get();
    final items = List<TransactionItemSnapshot>.unmodifiable([
      for (final item in itemRows)
        TransactionItemSnapshot(
          productId: item.productId,
          productName: item.productName,
          quantity: item.quantity,
          unitPrice: item.unitPrice,
          subtotal: item.subtotal,
        ),
    ]);
    final totalQty = items.fold<int>(0, (sum, item) => sum + item.quantity);
    final title = items.isEmpty
        ? 'Nota tunai'
        : (items.length == 1
              ? items.first.productName
              : '${items.first.productName} (+${items.length - 1} item)');
    return TransactionRecord(
      id: row.id,
      createdAt: row.createdAt,
      totalAmount: row.totalAmount,
      discountAmount: row.discountAmount,
      paymentMethod: row.paymentMethod,
      cashReceived: row.cashReceived,
      changeAmount: row.changeAmount,
      itemCount: totalQty,
      summaryTitle: title,
      items: items,
    );
  }

  @override
  Future<void> deleteTransaction(
    String id, {
    bool restoreStock = true,
  }) async {
    final syncQueue = queue;
    final deletedAt = DateTime.now();
    await database.deleteTransactionAndRestoreStock(
      id,
      restoreStock: restoreStock,
      afterWrite: syncQueue == null
          ? null
          : (restoredProducts) async {
              for (final product in restoredProducts) {
                await syncQueue.enqueue(
                  OutboxEntry(
                    entity: SyncEntityType.product,
                    entityId: product.id,
                    operation: SyncOperation.upsert,
                    payload: FirestoreSchema.productDocument(
                      ProductRecord(
                        id: product.id,
                        barcode: product.barcode,
                        name: product.name,
                        salePrice: product.salePrice,
                        costPrice: product.costPrice,
                        stock: product.stock,
                        category: product.category,
                        unit: product.unit,
                        fixtureId: product.fixtureId,
                        locationLabel: product.locationLabel,
                        lowStockThreshold: product.lowStockThreshold,
                      ),
                      updatedAt: product.updatedAt,
                    ),
                    createdAt: deletedAt,
                  ),
                );
              }
              await syncQueue.enqueue(
                OutboxEntry(
                  entity: SyncEntityType.transaction,
                  entityId: id,
                  operation: SyncOperation.delete,
                  payload: FirestoreSchema.transactionDeletionDocument(
                    deletedAt: deletedAt,
                  ),
                  createdAt: deletedAt,
                ),
              );
            },
    );
  }

  /// Menitipkan nota ke antrean Firestore di dalam transaksi SQLite yang sama.
  Future<void> _enqueueTransaction(
    SyncQueue syncQueue,
    String transactionId,
  ) async {
    final row = await (database.select(
      database.transactions,
    )..where((item) => item.id.equals(transactionId))).getSingle();
    final itemRows = await (database.select(
      database.transactionItems,
    )..where((item) => item.transactionId.equals(transactionId))).get();
    final items = [
      for (final item in itemRows)
        SoldItem(
          productId: item.productId,
          productName: item.productName,
          quantity: item.quantity,
          unitPrice: item.unitPrice,
          subtotal: item.subtotal,
        ),
    ];
    final record = TransactionRecord(
      id: row.id,
      createdAt: row.createdAt,
      totalAmount: row.totalAmount,
      discountAmount: row.discountAmount,
      paymentMethod: row.paymentMethod,
      cashReceived: row.cashReceived,
      changeAmount: row.changeAmount,
      itemCount: items.fold<int>(0, (sum, item) => sum + item.quantity),
      summaryTitle: _summaryTitle(items),
    );
    // Snapshot stok ikut outbox atomik, bukan dipotong ulang saat nota diimpor.
    for (final item in itemRows) {
      final product = await (database.select(
        database.products,
      )..where((p) => p.id.equals(item.productId))).getSingle();
      await syncQueue.enqueue(
        OutboxEntry(
          entity: SyncEntityType.product,
          entityId: product.id,
          operation: SyncOperation.upsert,
          payload: FirestoreSchema.productDocument(
            ProductRecord(
              id: product.id,
              barcode: product.barcode,
              name: product.name,
              salePrice: product.salePrice,
              costPrice: product.costPrice,
              stock: product.stock,
              category: product.category,
              unit: product.unit,
              fixtureId: product.fixtureId,
              locationLabel: product.locationLabel,
              lowStockThreshold: product.lowStockThreshold,
            ),
            updatedAt: product.updatedAt,
          ),
          createdAt: row.createdAt,
        ),
      );
    }
    await syncQueue.enqueue(
      OutboxEntry(
        entity: SyncEntityType.transaction,
        entityId: row.id,
        operation: SyncOperation.upsert,
        payload: {
          ...FirestoreSchema.transactionDocument(record, items),
          'stockQueued': true,
        },
        createdAt: row.createdAt,
      ),
    );
  }

  String _summaryTitle(List<SoldItem> items) {
    if (items.isEmpty) return 'Nota tunai';
    return items.length == 1
        ? items.first.productName
        : '${items.first.productName} (+${items.length - 1} item)';
  }

  @override
  Future<List<TransactionRecord>> listRecent({int limit = 20}) async {
    await beforeRead?.call();
    final query = database.select(database.transactions)
      ..orderBy([(row) => OrderingTerm.desc(row.createdAt)])
      ..limit(limit);
    final rows = await query.get();
    if (rows.isEmpty) return const [];

    final transactionIds = rows.map((r) => r.id).toList();
    final itemsQuery = database.select(database.transactionItems)
      ..where((row) => row.transactionId.isIn(transactionIds));
    final allItems = await itemsQuery.get();

    final itemsByTrx = <String, List<TransactionItem>>{};
    for (final item in allItems) {
      itemsByTrx.putIfAbsent(item.transactionId, () => []).add(item);
    }

    return rows.map((row) {
      final items = itemsByTrx[row.id] ?? const [];
      final totalQty = items.fold<int>(0, (sum, it) => sum + it.quantity);
      final title = items.isEmpty
          ? 'Nota tunai'
          : (items.length == 1
                ? items.first.productName
                : '${items.first.productName} (+${items.length - 1} item)');

      return TransactionRecord(
        id: row.id,
        createdAt: row.createdAt,
        totalAmount: row.totalAmount,
        discountAmount: row.discountAmount,
        paymentMethod: row.paymentMethod,
        cashReceived: row.cashReceived,
        changeAmount: row.changeAmount,
        itemCount: totalQty,
        summaryTitle: title,
        items: List<TransactionItemSnapshot>.unmodifiable([
          for (final item in items)
            TransactionItemSnapshot(
              productId: item.productId,
              productName: item.productName,
              quantity: item.quantity,
              unitPrice: item.unitPrice,
              subtotal: item.subtotal,
            ),
        ]),
      );
    }).toList();
  }

  @override
  Future<List<TransactionRecord>> listForDay(DateTime day) {
    final local = day.toLocal();
    final start = DateTime(local.year, local.month, local.day);
    final end = DateTime(local.year, local.month, local.day + 1);
    return listForPeriod(start, end);
  }

  @override
  Future<List<TransactionRecord>> listForPeriod(
    DateTime start,
    DateTime endExclusive,
  ) async {
    if (!start.isBefore(endExclusive)) {
      throw ArgumentError('Rentang tanggal tidak valid');
    }
    await beforeRead?.call();
    final end = endExclusive;
    final transactions = database.transactions;
    final items = database.transactionItems;
    return database.transaction(() async {
      final rows =
          await (database.select(transactions)
                ..where(
                  (row) =>
                      row.createdAt.isBiggerOrEqualValue(start) &
                      row.createdAt.isSmallerThanValue(end),
                )
                ..orderBy([
                  (row) => OrderingTerm.desc(row.createdAt),
                  (row) => OrderingTerm.asc(row.id),
                ]))
              .get();
      // Join menghindari batas jumlah parameter SQLite pada hari yang ramai.
      final itemRows =
          await (database.select(items).join([
                  innerJoin(
                    transactions,
                    transactions.id.equalsExp(items.transactionId),
                  ),
                ])
                ..where(
                  transactions.createdAt.isBiggerOrEqualValue(start) &
                      transactions.createdAt.isSmallerThanValue(end),
                )
                ..orderBy([OrderingTerm.asc(items.id)]))
              .get();
      final grouped = <String, List<TransactionItemSnapshot>>{};
      for (final result in itemRows) {
        final item = result.readTable(items);
        grouped
            .putIfAbsent(item.transactionId, () => [])
            .add(
              TransactionItemSnapshot(
                productId: item.productId,
                productName: item.productName,
                quantity: item.quantity,
                unitPrice: item.unitPrice,
                subtotal: item.subtotal,
              ),
            );
      }
      return [
        for (final row in rows)
          TransactionRecord(
            id: row.id,
            createdAt: row.createdAt,
            totalAmount: row.totalAmount,
            discountAmount: row.discountAmount,
            paymentMethod: row.paymentMethod,
            cashReceived: row.cashReceived,
            changeAmount: row.changeAmount,
            items: List.unmodifiable(grouped[row.id] ?? const []),
            itemCount: (grouped[row.id] ?? const []).fold<int>(
              0,
              (sum, item) => sum + item.quantity,
            ),
            summaryTitle: grouped[row.id]?.firstOrNull?.productName ?? 'Nota',
          ),
      ];
    });
  }

  @override
  Future<DailySalesSummary> summaryForDay(DateTime day) async {
    await beforeRead?.call();
    final local = day.toLocal();
    final start = DateTime(local.year, local.month, local.day);
    final end = DateTime(local.year, local.month, local.day + 1);
    final row = await database
        .customSelect(
          'SELECT COUNT(*) AS note_count, COALESCE(SUM(total_amount), 0) AS total '
          'FROM transactions WHERE created_at >= ? AND created_at < ?',
          variables: [
            Variable.withInt(start.millisecondsSinceEpoch ~/ 1000),
            Variable.withInt(end.millisecondsSinceEpoch ~/ 1000),
          ],
        )
        .getSingle();
    return DailySalesSummary(
      total: row.read<int>('total'),
      count: row.read<int>('note_count'),
    );
  }
}
