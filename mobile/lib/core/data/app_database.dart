import 'package:drift/drift.dart';

import 'sync/firestore_schema.dart';

export 'connection/database_connection.dart' show openAppDatabase;

part 'app_database.g.dart';

class StoreScopeBlockedException implements Exception {
  const StoreScopeBlockedException(this.message);

  final String message;

  @override
  String toString() => message;
}

class Products extends Table {
  TextColumn get id => text()();
  TextColumn get barcode => text().nullable().unique()();
  TextColumn get name => text()();
  IntColumn get salePrice => integer()();
  IntColumn get costPrice => integer().withDefault(const Constant(0))();
  IntColumn get stock => integer()();
  TextColumn get category => text().withDefault(const Constant('Lainnya'))();
  TextColumn get unit => text().withDefault(const Constant('pcs'))();
  TextColumn get fixtureId => text().withDefault(const Constant(''))();
  TextColumn get locationLabel =>
      text().withDefault(const Constant('Belum ditentukan'))();
  IntColumn get lowStockThreshold => integer().withDefault(const Constant(5))();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class Transactions extends Table {
  TextColumn get id => text()();
  DateTimeColumn get createdAt => dateTime()();
  IntColumn get totalAmount => integer()();
  IntColumn get discountAmount => integer().withDefault(const Constant(0))();
  TextColumn get paymentMethod => text()();
  IntColumn get cashReceived => integer().nullable()();
  IntColumn get changeAmount => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class TransactionItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get transactionId => text()();
  TextColumn get productId => text()();
  TextColumn get productName => text()();
  IntColumn get quantity => integer()();
  IntColumn get unitPrice => integer()();
  IntColumn get subtotal => integer()();
}

class CartDrafts extends Table {
  IntColumn get id => integer()();
  IntColumn get discount => integer()();
  TextColumn get note => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class CartDraftItems extends Table {
  TextColumn get productId => text()();
  TextColumn get productName => text()();
  IntColumn get unitPrice => integer()();
  IntColumn get quantity => integer()();
  TextColumn get unit => text()();
  IntColumn get position => integer()();

  @override
  Set<Column<Object>> get primaryKey => {productId};
}

/// Antrean tulis yang menunggu dikirim ke Firestore.
///
/// Disimpan di SQLite agar tidak hilang saat aplikasi ditutup atau perangkat
/// kehabisan baterai. Isi [payload] adalah JSON dokumen tujuan.
class SyncOutboxEntries extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get entity => text()();
  TextColumn get entityId => text()();
  TextColumn get operation => text()();
  TextColumn get payload => text()();
  DateTimeColumn get createdAt => dateTime()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
}

/// Satu layout lokal. Revisi ini bukan versi/konfirmasi server Firestore.
@DataClassName('MonitorLayoutRow')
class MonitorLayouts extends Table {
  TextColumn get id => text()();
  TextColumn get payload => text()();
  IntColumn get revision => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(
  tables: [
    Products,
    Transactions,
    TransactionItems,
    CartDrafts,
    CartDraftItems,
    SyncOutboxEntries,
    MonitorLayouts,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  int localWriteRevision = 0;
  int activeLocalWrites = 0;

  Future<T> localWrite<T>(Future<T> Function() action) async {
    localWriteRevision++;
    activeLocalWrites++;
    try {
      return await transaction(action);
    } finally {
      activeLocalWrites--;
      localWriteRevision++;
    }
  }

  @override
  int get schemaVersion => 8;

  Future<void> _createAuthTables() async {
    await customStatement('''
      CREATE TABLE IF NOT EXISTS app_users (
        id TEXT PRIMARY KEY,
        email TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        password_hash TEXT NOT NULL,
        salt TEXT NOT NULL,
        role TEXT NOT NULL,
        active_store_id TEXT,
        created_at TEXT NOT NULL
      );
    ''');
    await customStatement('''
      CREATE TABLE IF NOT EXISTS app_stores (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        owner_id TEXT NOT NULL,
        address TEXT,
        created_at TEXT NOT NULL
      );
    ''');
    await customStatement('''
      CREATE TABLE IF NOT EXISTS app_store_memberships (
        id TEXT PRIMARY KEY,
        store_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        role TEXT NOT NULL,
        joined_at TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1
      );
    ''');
    await customStatement('''
      CREATE TABLE IF NOT EXISTS app_cashier_invitations (
        id TEXT PRIMARY KEY,
        store_id TEXT NOT NULL,
        store_name TEXT NOT NULL,
        owner_id TEXT NOT NULL,
        owner_email TEXT NOT NULL,
        cashier_email TEXT NOT NULL,
        status TEXT NOT NULL,
        created_at TEXT NOT NULL,
        responded_at TEXT
      );
    ''');
    await customStatement('''
      CREATE TABLE IF NOT EXISTS app_active_sessions (
        id INTEGER PRIMARY KEY,
        user_id TEXT NOT NULL,
        logged_in_at TEXT NOT NULL
      );
    ''');
  }

  // Versi 1 di branch ini memiliki dua bentuk: hanya products, atau seluruh
  // tabel transaksi. Periksa tabel sebelum membuatnya agar kedua bentuk aman.
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      await _createAuthTables();
    },
    onUpgrade: (m, from, to) async {
      await transaction(() async {
        var createdTransactions = false;
        if (from < 2) {
          final existing = await customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table'",
          ).get();
          final names = existing.map((row) => row.read<String>('name')).toSet();
          if (!names.contains('transactions')) {
            await m.createTable(transactions);
            createdTransactions = true;
          }
          if (!names.contains('transaction_items')) {
            await m.createTable(transactionItems);
          }
        }
        if (from < 3 && !createdTransactions) {
          await m.addColumn(transactions, transactions.discountAmount);
        }
        if (from < 4) {
          await m.alterTable(
            TableMigration(
              products,
              newColumns: [
                products.costPrice,
                products.category,
                products.unit,
                products.fixtureId,
                products.locationLabel,
                products.lowStockThreshold,
              ],
            ),
          );
        }
        if (from < 5) {
          await m.createTable(cartDrafts);
          await m.createTable(cartDraftItems);
        }
        if (from < 6) {
          await m.createTable(syncOutboxEntries);
        }
        if (from < 7) {
          await m.createTable(monitorLayouts);
        }
        if (from < 8) {
          await _createAuthTables();
        }
      });
    },
  );

  Future<List<Product>> listProducts() => select(products).get();

  Future<Product?> findProductByBarcode(String barcode) => (select(
    products,
  )..where((row) => row.barcode.equals(barcode))).getSingleOrNull();

  Future<void> saveProduct(ProductsCompanion product) async {
    // Hanya ID yang boleh menyebabkan upsert; barcode milik produk lain harus
    // ditolak oleh constraint UNIQUE, bukan menimpa baris tersebut.
    await into(products).insert(
      product,
      onConflict: DoUpdate((_) => product, target: [products.id]),
    );
  }

  Future<int> deleteProduct(String id) =>
      (delete(products)..where((row) => row.id.equals(id))).go();

  Future<void> completeCheckout({
    required String transactionId,
    required String paymentMethod,
    required int totalAmount,
    required List<CheckoutLine> lines,
    int discountAmount = 0,
    int? cashReceived,
    int? changeAmount,
    Future<void> Function()? afterWrite,
    bool clearCartDraft = true,
  }) {
    if (transactionId.trim().isEmpty || lines.isEmpty) {
      throw ArgumentError('Nomor nota dan barang wajib diisi');
    }
    if (paymentMethod != 'cash') {
      throw ArgumentError.value(
        paymentMethod,
        'paymentMethod',
        'Hanya tunai yang terverifikasi secara lokal',
      );
    }
    if (cashReceived == null || cashReceived < 0 || totalAmount <= 0) {
      throw ArgumentError('Nominal tunai dan total harus valid');
    }
    final uniqueIds = lines.map((line) => line.productId).toSet();
    if (uniqueIds.length != lines.length ||
        lines.any(
          (line) =>
              line.productId.isEmpty ||
              line.quantity <= 0 ||
              line.unitPrice <= 0 ||
              line.subtotal != line.quantity * line.unitPrice,
        )) {
      throw ArgumentError('Rincian barang tidak valid atau berulang');
    }
    final subtotal = lines.fold<int>(0, (sum, line) => sum + line.subtotal);
    if (discountAmount < 0 ||
        discountAmount >= subtotal ||
        totalAmount != subtotal - discountAmount ||
        cashReceived < totalAmount ||
        changeAmount != cashReceived - totalAmount) {
      throw ArgumentError('Total atau kembalian tidak sesuai rincian');
    }
    return localWrite(() async {
      final checkedProducts = <String, Product>{};
      for (final line in lines) {
        final product = await (select(
          products,
        )..where((row) => row.id.equals(line.productId))).getSingle();
        if (product.salePrice != line.unitPrice) {
          throw StateError('Harga produk berubah: ${product.name}');
        }
        if (product.stock < line.quantity) {
          throw StateError('Stok produk tidak mencukupi: ${product.name}');
        }
        checkedProducts[line.productId] = product;
      }

      await into(transactions).insert(
        TransactionsCompanion.insert(
          id: transactionId,
          createdAt: DateTime.now(),
          totalAmount: totalAmount,
          discountAmount: Value(discountAmount),
          paymentMethod: paymentMethod,
          cashReceived: Value(cashReceived),
          changeAmount: Value(changeAmount),
        ),
      );

      for (final line in lines) {
        final product = checkedProducts[line.productId]!;
        await into(transactionItems).insert(
          TransactionItemsCompanion.insert(
            transactionId: transactionId,
            productId: line.productId,
            productName: product.name,
            quantity: line.quantity,
            unitPrice: line.unitPrice,
            subtotal: line.subtotal,
          ),
        );
        final changed =
            await (update(
              products,
            )..where((row) => row.id.equals(line.productId))).write(
              ProductsCompanion(
                stock: Value(product.stock - line.quantity),
                updatedAt: Value(DateTime.now()),
              ),
            );
        if (changed != 1) throw StateError('Gagal memperbarui stok');
      }
      // Antrean sinkronisasi ditulis di dalam transaksi yang sama supaya nota
      // tidak pernah tercatat lokal tanpa rencana pengiriman ke Firestore.
      await afterWrite?.call();
      if (clearCartDraft) {
        await delete(cartDraftItems).go();
        await delete(cartDrafts).go();
      }
    });
  }

  /// Menghapus nota beserta baris itemnya secara atomik dan opsional mengembalikan stok.
  Future<List<Product>> deleteTransactionAndRestoreStock(
    String transactionId, {
    bool restoreStock = true,
    Future<void> Function(List<Product> restoredProducts)? afterWrite,
  }) {
    if (transactionId.trim().isEmpty) {
      throw ArgumentError('ID transaksi wajib diisi');
    }
    return localWrite(() async {
      final existing = await (select(
        transactions,
      )..where((row) => row.id.equals(transactionId))).getSingleOrNull();
      if (existing == null) return const <Product>[];

      final itemRows = await (select(
        transactionItems,
      )..where((row) => row.transactionId.equals(transactionId))).get();

      final restored = <Product>[];
      if (restoreStock) {
        final now = DateTime.now();
        for (final item in itemRows) {
          final product = await (select(
            products,
          )..where((row) => row.id.equals(item.productId))).getSingleOrNull();
          if (product == null) continue;
          final nextStock = product.stock + item.quantity;
          await (update(
            products,
          )..where((row) => row.id.equals(product.id))).write(
            ProductsCompanion(
              stock: Value(nextStock),
              updatedAt: Value(now),
            ),
          );
          final updated = await (select(
            products,
          )..where((row) => row.id.equals(product.id))).getSingle();
          restored.add(updated);
        }
      }

      await (delete(
        transactionItems,
      )..where((row) => row.transactionId.equals(transactionId))).go();
      await (delete(
        transactions,
      )..where((row) => row.id.equals(transactionId))).go();

      await afterWrite?.call(restored);
      return restored;
    });
  }

  /// Menjaga cache produk, nota, keranjang, dan layout lokal terisolasi per toko
  /// saat pengguna berpindah ke toko berbeda di perangkat yang sama.
  Future<bool> ensureStoreScope(
    String storeId, {
    bool allowCacheReset = false,
    bool protectLegacyData = true,
  }) async {
    final cleanId = storeId.trim();
    if (cleanId.isEmpty) throw ArgumentError.value(storeId, 'storeId');
    return localWrite(() async {
      await customStatement('''
        CREATE TABLE IF NOT EXISTS app_sync_scope (
          id INTEGER PRIMARY KEY,
          store_id TEXT NOT NULL
        );
      ''');
      final existing = await customSelect(
        'SELECT store_id FROM app_sync_scope WHERE id = 1',
      ).getSingleOrNull();
      final previousStoreId = existing?.read<String>('store_id');
      if (protectLegacyData &&
          previousStoreId == null &&
          cleanId != FirestoreSchema.defaultStoreId) {
        if (await _hasStoreData()) {
          throw const StoreScopeBlockedException(
            'Data lokal lama belum terikat ke toko. Cadangkan atau sinkronkan '
            'data toko lama sebelum masuk ke toko lain.',
          );
        }
      }
      if (previousStoreId != null && previousStoreId != cleanId) {
        final pending = await select(syncOutboxEntries).get();
        if (pending.isNotEmpty) {
          throw const StoreScopeBlockedException(
            'Perubahan toko sebelumnya belum tersinkron. Masuk kembali ke '
            'toko sebelumnya, lalu selesaikan sinkronisasi sebelum pindah.',
          );
        }
        if (!allowCacheReset && await _hasStoreData()) {
          throw const StoreScopeBlockedException(
            'Data toko lama hanya tersimpan di perangkat ini. '
            'Cadangkan data sebelum masuk ke toko lain.',
          );
        }
        if (allowCacheReset) {
          await delete(products).go();
          await delete(transactions).go();
          await delete(transactionItems).go();
          await delete(monitorLayouts).go();
          await delete(cartDraftItems).go();
          await delete(cartDrafts).go();
        }
      }
      await customStatement(
        'INSERT OR REPLACE INTO app_sync_scope (id, store_id) VALUES (1, ?)',
        [cleanId],
      );
      return previousStoreId != cleanId;
    });
  }

  Future<bool> _hasStoreData() async =>
      (await (select(products)..limit(1)).get()).isNotEmpty ||
      (await (select(transactions)..limit(1)).get()).isNotEmpty ||
      (await (select(transactionItems)..limit(1)).get()).isNotEmpty ||
      (await (select(monitorLayouts)..limit(1)).get()).isNotEmpty ||
      (await (select(cartDrafts)..limit(1)).get()).isNotEmpty ||
      (await (select(cartDraftItems)..limit(1)).get()).isNotEmpty ||
      (await (select(syncOutboxEntries)..limit(1)).get()).isNotEmpty;
}

class CheckoutLine {
  const CheckoutLine({
    required this.productId,
    required this.quantity,
    required this.unitPrice,
    required this.subtotal,
  });

  final String productId;
  final int quantity;
  final int unitPrice;
  final int subtotal;
}
