import 'package:cloud_firestore/cloud_firestore.dart';

import 'app_database.dart' show CheckoutLine;
import 'sync/firestore_schema.dart';
import 'transaction_repository.dart';

/// Sumber transaksi cloud langsung via Firestore dengan cache sesi singkat
/// (dipakai pada platform tanpa SQLite seperti Web agar navigasi tetap instan).
class FirestoreTransactionRepository implements TransactionRepository {
  FirestoreTransactionRepository({
    required this.firestore,
    required this.resolveStoreId,
    this.onChanged,
    this.cacheTtl = const Duration(seconds: 15),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final FirebaseFirestore firestore;
  final String? Function() resolveStoreId;
  final void Function()? onChanged;
  final Duration cacheTtl;
  final DateTime Function() _now;

  final Map<String, ({List<TransactionRecord> records, DateTime expiresAt})>
      _periodCache = {};
  final Map<int, ({String storeId, List<TransactionRecord> records, DateTime expiresAt})>
      _recentCache = {};

  void invalidateCache() {
    _periodCache.clear();
    _recentCache.clear();
  }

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
  }) async {
    if (transactionId.trim().isEmpty || lines.isEmpty) {
      throw ArgumentError('Nomor nota dan barang wajib diisi');
    }
    if (paymentMethod != 'cash') {
      throw ArgumentError.value(
        paymentMethod,
        'paymentMethod',
        'Hanya tunai yang didukung',
      );
    }
    final resolvedCash = cashReceived ?? totalAmount;
    final resolvedChange = changeAmount ?? (resolvedCash - totalAmount);
    final subtotal = lines.fold<int>(0, (total, line) => total + line.subtotal);
    if (totalAmount <= 0 ||
        discountAmount < 0 ||
        discountAmount >= subtotal ||
        totalAmount != subtotal - discountAmount ||
        resolvedCash < totalAmount ||
        resolvedChange != resolvedCash - totalAmount ||
        lines.map((line) => line.productId).toSet().length != lines.length ||
        lines.any(
          (line) =>
              line.productId.isEmpty ||
              line.quantity <= 0 ||
              line.unitPrice <= 0 ||
              line.subtotal != line.quantity * line.unitPrice,
        )) {
      throw ArgumentError('Rincian transaksi tunai tidak valid');
    }

    final storeId = _requireStoreId();
    final txRef = firestore.doc(
      FirestoreSchema.transactionPath(storeId, transactionId),
    );
    final now = DateTime.now();

    await firestore.runTransaction((tx) async {
      final existingTx = await tx.get(txRef);
      if (existingTx.exists) return;

      final productRefs = [
        for (final line in lines)
          firestore.doc(FirestoreSchema.productPath(storeId, line.productId)),
      ];
      final productDocs = await Future.wait(productRefs.map(tx.get));

      final soldItems = <SoldItem>[];
      final stockUpdates = <DocumentReference<Map<String, dynamic>>, int>{};

      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final doc = productDocs[i];
        if (!doc.exists) {
          throw StateError('Produk tidak ditemukan: ${line.productId}');
        }
        final data = doc.data()!;
        if (data['deletedAt'] != null) {
          throw StateError('Produk sudah dihapus: ${data['name']}');
        }
        final product = FirestoreSchema.productFromDocument(doc.id, data);
        if (product.salePrice != line.unitPrice) {
          throw StateError('Harga produk berubah: ${product.name}');
        }
        if (product.stock < line.quantity) {
          throw StateError('Stok produk tidak mencukupi: ${product.name}');
        }
        stockUpdates[doc.reference] = product.stock - line.quantity;
        soldItems.add(
          SoldItem(
            productId: product.id,
            productName: product.name,
            quantity: line.quantity,
            unitPrice: line.unitPrice,
            subtotal: line.subtotal,
          ),
        );
      }

      for (final entry in stockUpdates.entries) {
        tx.update(entry.key, {
          'stock': entry.value,
          'updatedAt': Timestamp.fromDate(now),
        });
      }

      final title = soldItems.length == 1
          ? soldItems.first.productName
          : '${soldItems.first.productName} (+${soldItems.length - 1} item)';
      final itemCount = soldItems.fold<int>(0, (total, it) => total + it.quantity);
      final record = TransactionRecord(
        id: transactionId,
        createdAt: now,
        totalAmount: totalAmount,
        discountAmount: discountAmount,
        paymentMethod: paymentMethod,
        cashReceived: resolvedCash,
        changeAmount: resolvedChange,
        itemCount: itemCount,
        summaryTitle: title,
      );
      tx.set(
        txRef,
        FirestoreSchema.withFirestoreTimestamps(
          FirestoreSchema.transactionDocument(record, soldItems),
        ),
      );
    });

    invalidateCache();
    onChanged?.call();
  }

  @override
  Future<TransactionRecord?> findById(String id) async {
    final storeId = resolveStoreId();
    if (storeId == null || storeId.isEmpty) return null;
    final doc = await firestore
        .doc(FirestoreSchema.transactionPath(storeId, id))
        .get();
    final data = doc.data();
    if (!doc.exists || data == null) return null;
    return FirestoreSchema.transactionFromDocument(doc.id, data);
  }

  @override
  Future<List<TransactionRecord>> listRecent({int limit = 20}) async {
    final storeId = resolveStoreId();
    if (storeId == null || storeId.isEmpty) return const [];
    final cached = _recentCache[limit];
    if (cached != null &&
        cached.storeId == storeId &&
        _now().isBefore(cached.expiresAt)) {
      return cached.records;
    }
    final snap = await firestore
        .collection(FirestoreSchema.transactionsPath(storeId))
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .get();
    final records = List<TransactionRecord>.unmodifiable([
      for (final doc in snap.docs)
        FirestoreSchema.transactionFromDocument(doc.id, doc.data()),
    ]);
    _recentCache[limit] = (
      storeId: storeId,
      records: records,
      expiresAt: _now().add(cacheTtl),
    );
    return records;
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
    final storeId = resolveStoreId();
    if (storeId == null || storeId.isEmpty) return const [];
    final cacheKey =
        '$storeId:${start.millisecondsSinceEpoch}:${endExclusive.millisecondsSinceEpoch}';
    final cached = _periodCache[cacheKey];
    if (cached != null && _now().isBefore(cached.expiresAt)) {
      return cached.records;
    }
    final snap = await firestore
        .collection(FirestoreSchema.transactionsPath(storeId))
        .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
        .where('createdAt', isLessThan: Timestamp.fromDate(endExclusive))
        .orderBy('createdAt', descending: true)
        .get();
    final records = List<TransactionRecord>.unmodifiable([
      for (final doc in snap.docs)
        FirestoreSchema.transactionFromDocument(doc.id, doc.data()),
    ]);
    _periodCache[cacheKey] = (
      records: records,
      expiresAt: _now().add(cacheTtl),
    );
    return records;
  }

  @override
  Future<DailySalesSummary> summaryForDay(DateTime day) async {
    final matching = await listForDay(day);
    final total = matching.fold<int>(0, (acc, tx) => acc + tx.totalAmount);
    return DailySalesSummary(total: total, count: matching.length);
  }

  String _requireStoreId() {
    final storeId = resolveStoreId();
    if (storeId == null || storeId.trim().isEmpty) {
      throw StateError('Belum ada toko aktif untuk mencatat transaksi.');
    }
    return storeId;
  }
}
