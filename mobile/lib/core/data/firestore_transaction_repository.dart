import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../config/server_clock.dart';
import 'app_database.dart' show CheckoutLine;
import 'sync/firestore_schema.dart';
import 'transaction_repository.dart';

/// Sumber transaksi cloud langsung via Firestore dengan sinkronisasi real-time
/// (`snapshots()`) per toko aktif agar nota langsung muncul lintas perangkat.
class FirestoreTransactionRepository implements TransactionRepository {
  FirestoreTransactionRepository({
    required this.firestore,
    required this.resolveStoreId,
    this.onChanged,
    this.cacheTtl = const Duration(seconds: 15),
    DateTime Function()? now,
  }) : _now = now ?? ServerClock.now;

  static const int _streamLimit = 300;

  final FirebaseFirestore firestore;
  final String? Function() resolveStoreId;
  final void Function()? onChanged;
  final Duration cacheTtl;
  final DateTime Function() _now;

  final Map<String, ({List<TransactionRecord> records, DateTime expiresAt})>
      _periodCache = {};

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _subscription;
  String? _listeningStoreId;
  List<TransactionRecord>? _liveRecent;
  int _rawDocCount = 0;
  bool _hasLiveSnapshot = false;
  Object? _lastStreamError;
  Completer<List<TransactionRecord>>? _initialLoad;
  bool _disposed = false;

  void invalidateCache() {
    _periodCache.clear();
  }

  /// Memulai atau memperbarui listener real-time Firestore untuk [storeId].
  void syncStore(String? storeId) {
    if (_disposed) return;
    final cleanId = storeId?.trim();
    if (cleanId == null || cleanId.isEmpty) {
      stopSync();
      return;
    }
    if (_listeningStoreId == cleanId && _subscription != null) return;
    _startListener(cleanId);
  }

  void stopSync() {
    unawaited(_subscription?.cancel());
    _subscription = null;
    _listeningStoreId = null;
    _liveRecent = null;
    _rawDocCount = 0;
    _hasLiveSnapshot = false;
    _lastStreamError = null;
    final pending = _initialLoad;
    if (pending != null && !pending.isCompleted) {
      pending.complete(const []);
    }
    _initialLoad = null;
    invalidateCache();
  }

  void _startListener(String storeId) {
    unawaited(_subscription?.cancel());
    _subscription = null;
    _listeningStoreId = storeId;
    _liveRecent = null;
    _rawDocCount = 0;
    _hasLiveSnapshot = false;
    _lastStreamError = null;
    invalidateCache();
    final completer = Completer<List<TransactionRecord>>();
    _initialLoad = completer;

    _subscription = firestore
        .collection(FirestoreSchema.transactionsPath(storeId))
        .orderBy('createdAt', descending: true)
        .limit(_streamLimit)
        .snapshots()
        .listen(
          (snap) {
            if (_disposed || _listeningStoreId != storeId) return;
            _rawDocCount = snap.docs.length;
            final records = _parseSnapshot(snap);
            _liveRecent = records;
            _hasLiveSnapshot = true;
            _lastStreamError = null;
            invalidateCache();
            if (!completer.isCompleted) {
              completer.complete(records);
            }
            onChanged?.call();
          },
          onError: (Object error) {
            if (_disposed || _listeningStoreId != storeId) return;
            _lastStreamError = error;
            _hasLiveSnapshot = false;
            if (!completer.isCompleted) {
              completer.completeError(error);
            }
          },
        );
  }

  List<TransactionRecord> _parseSnapshot(
    QuerySnapshot<Map<String, dynamic>> snap,
  ) {
    final records = <TransactionRecord>[];
    for (final doc in snap.docs) {
      final raw = doc.data();
      if (raw['deletedAt'] != null) continue;
      final data = raw['createdAt'] == null
          ? {...raw, 'createdAt': Timestamp.fromDate(_now())}
          : raw;
      try {
        records.add(FirestoreSchema.transactionFromDocument(doc.id, data));
      } catch (_) {}
    }
    return List<TransactionRecord>.unmodifiable(records);
  }

  bool _streamCoversPeriod(DateTime start) {
    if (!_hasLiveSnapshot || _liveRecent == null) return false;
    if (_rawDocCount < _streamLimit) return true;
    if (_liveRecent!.isEmpty) return true;
    return !_liveRecent!.last.createdAt.isAfter(start);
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
    final now = _now();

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
          'updatedAt': FieldValue.serverTimestamp(),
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
      final payload = FirestoreSchema.withFirestoreTimestamps(
        FirestoreSchema.transactionDocument(record, soldItems),
      );
      payload['createdAt'] = FieldValue.serverTimestamp();
      tx.set(txRef, payload);
    });

    invalidateCache();
    onChanged?.call();
  }

  @override
  Future<TransactionRecord?> findById(String id) async {
    final storeId = resolveStoreId();
    if (storeId == null || storeId.isEmpty) return null;
    if (_hasLiveSnapshot && _listeningStoreId == storeId && _liveRecent != null) {
      for (final record in _liveRecent!) {
        if (record.id == id) return record;
      }
      if (_rawDocCount < _streamLimit) return null;
    }
    final doc = await firestore
        .doc(FirestoreSchema.transactionPath(storeId, id))
        .get(const GetOptions(source: Source.server));
    final data = doc.data();
    if (!doc.exists || data == null || data['deletedAt'] != null) return null;
    final normalized = data['createdAt'] == null
        ? {...data, 'createdAt': Timestamp.fromDate(_now())}
        : data;
    return FirestoreSchema.transactionFromDocument(doc.id, normalized);
  }

  @override
  Future<void> deleteTransaction(
    String id, {
    bool restoreStock = true,
  }) async {
    final storeId = _requireStoreId();
    final txRef = firestore.doc(FirestoreSchema.transactionPath(storeId, id));

    await firestore.runTransaction((tx) async {
      final doc = await tx.get(txRef);
      final data = doc.data();
      if (!doc.exists || data == null || data['deletedAt'] != null) return;

      if (restoreStock) {
        final rawItems = data['items'];
        if (rawItems is List && rawItems.isNotEmpty) {
          final items = FirestoreSchema.soldItemsFromDocument(data);
          final prodRefs = [
            for (final item in items)
              firestore.doc(
                FirestoreSchema.productPath(storeId, item.productId),
              ),
          ];
          final prodDocs = await Future.wait(prodRefs.map(tx.get));
          for (var i = 0; i < items.length; i++) {
            final prodDoc = prodDocs[i];
            final prodData = prodDoc.data();
            if (!prodDoc.exists ||
                prodData == null ||
                prodData['deletedAt'] != null) {
              continue;
            }
            final product = FirestoreSchema.productFromDocument(
              prodDoc.id,
              prodData,
            );
            tx.update(prodDoc.reference, {
              'stock': product.stock + items[i].quantity,
              'updatedAt': FieldValue.serverTimestamp(),
            });
          }
        }
      }

      tx.set(
        txRef,
        {
          'schemaVersion': FirestoreSchema.version,
          'deletedAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    });

    invalidateCache();
    onChanged?.call();
  }

  @override
  Future<List<TransactionRecord>> listRecent({int limit = 20}) async {
    final storeId = resolveStoreId();
    if (storeId == null || storeId.isEmpty) return const [];
    if (_hasLiveSnapshot &&
        _listeningStoreId == storeId &&
        _liveRecent != null &&
        limit <= _streamLimit) {
      return _liveRecent!.take(limit).toList(growable: false);
    }
    syncStore(storeId);
    final pending = _initialLoad;
    if (pending != null &&
        !pending.isCompleted &&
        limit <= _streamLimit &&
        _lastStreamError == null) {
      try {
        final records = await pending.future.timeout(const Duration(seconds: 8));
        return records.take(limit).toList(growable: false);
      } catch (_) {}
    }
    final snap = await firestore
        .collection(FirestoreSchema.transactionsPath(storeId))
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .get(const GetOptions(source: Source.server));
    return _parseSnapshot(snap);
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

    syncStore(storeId);
    final pending = _initialLoad;
    if (pending != null && !pending.isCompleted && _lastStreamError == null) {
      try {
        await pending.future.timeout(const Duration(seconds: 8));
      } catch (_) {}
    }

    if (_listeningStoreId == storeId && _streamCoversPeriod(start)) {
      return List<TransactionRecord>.unmodifiable([
        for (final tx in _liveRecent!)
          if (!tx.createdAt.isBefore(start) && tx.createdAt.isBefore(endExclusive))
            tx,
      ]);
    }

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
        .get(const GetOptions(source: Source.server));
    final records = _parseSnapshot(snap);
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

  void dispose() {
    _disposed = true;
    stopSync();
  }
}
