import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../config/server_clock.dart';
import 'product_record.dart';
import 'product_repository.dart';
import 'sync/firestore_schema.dart';

/// Sumber produk cloud langsung via Firestore dengan sinkronisasi real-time
/// (`snapshots()`) per toko aktif agar perubahan cepat tersebar tanpa cache lokal.
class FirestoreProductRepository implements ProductRepository {
  FirestoreProductRepository({
    required this.firestore,
    required this.resolveStoreId,
    this.onChanged,
    this.cacheTtl = const Duration(seconds: 15),
    DateTime Function()? now,
  }) : _now = now ?? ServerClock.now;

  final FirebaseFirestore firestore;
  final String? Function() resolveStoreId;
  final void Function()? onChanged;
  final Duration cacheTtl;
  final DateTime Function() _now;

  String? _cachedStoreId;
  List<ProductRecord>? _cachedProducts;
  DateTime? _cacheExpiresAt;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _subscription;
  String? _listeningStoreId;
  Completer<List<ProductRecord>>? _initialLoad;
  bool _hasLiveSnapshot = false;
  Object? _lastStreamError;
  bool _disposed = false;

  bool _hasFreshCache(String storeId) =>
      _cachedStoreId == storeId &&
      _cachedProducts != null &&
      ((_hasLiveSnapshot && _listeningStoreId == storeId) ||
          (_cacheExpiresAt != null && _now().isBefore(_cacheExpiresAt!)));

  void invalidateCache() {
    _cachedStoreId = null;
    _cachedProducts = null;
    _cacheExpiresAt = null;
    _hasLiveSnapshot = false;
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
    _hasLiveSnapshot = false;
    _lastStreamError = null;
    final completer = Completer<List<ProductRecord>>();
    _initialLoad = completer;

    _subscription = firestore
        .collection(FirestoreSchema.productsPath(storeId))
        .snapshots()
        .listen(
          (snap) {
            if (_disposed || _listeningStoreId != storeId) return;
            final products = _parseSnapshot(snap);
            _cachedStoreId = storeId;
            _cachedProducts = products;
            _cacheExpiresAt = _now().add(cacheTtl);
            _hasLiveSnapshot = true;
            _lastStreamError = null;
            if (!completer.isCompleted) {
              completer.complete(products);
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

  List<ProductRecord> _parseSnapshot(
    QuerySnapshot<Map<String, dynamic>> snap,
  ) {
    final products = <ProductRecord>[];
    for (final doc in snap.docs) {
      final raw = doc.data();
      if (raw['deletedAt'] != null) continue;
      final data = raw['updatedAt'] == null
          ? {...raw, 'updatedAt': Timestamp.fromDate(_now())}
          : raw;
      try {
        products.add(FirestoreSchema.productFromDocument(doc.id, data));
      } catch (_) {}
    }
    products.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return List<ProductRecord>.unmodifiable(products);
  }

  @override
  Future<List<ProductRecord>> listProducts() async {
    final storeId = resolveStoreId();
    if (storeId == null || storeId.isEmpty) return const [];
    if (_hasFreshCache(storeId)) {
      return _cachedProducts!;
    }
    syncStore(storeId);
    final pending = _initialLoad;
    if (pending != null && !pending.isCompleted && _lastStreamError == null) {
      try {
        return await pending.future.timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
    final snap = await firestore
        .collection(FirestoreSchema.productsPath(storeId))
        .get(const GetOptions(source: Source.server));
    final frozen = _parseSnapshot(snap);
    _cachedStoreId = storeId;
    _cachedProducts = frozen;
    _cacheExpiresAt = _now().add(cacheTtl);
    return frozen;
  }

  @override
  Future<ProductRecord?> findByBarcode(String barcode) async {
    final storeId = resolveStoreId();
    final cleanBarcode = barcode.trim();
    if (storeId == null || storeId.isEmpty || cleanBarcode.isEmpty) return null;
    if (_hasFreshCache(storeId)) {
      for (final product in _cachedProducts!) {
        if (product.barcode == cleanBarcode) return product;
      }
      return null;
    }
    final snap = await firestore
        .collection(FirestoreSchema.productsPath(storeId))
        .where('barcode', isEqualTo: cleanBarcode)
        .get(const GetOptions(source: Source.server));
    for (final doc in snap.docs) {
      final raw = doc.data();
      if (raw['deletedAt'] != null) continue;
      final data = raw['updatedAt'] == null
          ? {...raw, 'updatedAt': Timestamp.fromDate(_now())}
          : raw;
      return FirestoreSchema.productFromDocument(doc.id, data);
    }
    return null;
  }

  @override
  Future<void> save(ProductRecord product) async {
    if (product.id.trim().isEmpty ||
        (product.barcode != null && product.barcode!.trim().isEmpty) ||
        product.name.trim().isEmpty ||
        product.salePrice <= 0 ||
        product.costPrice < 0 ||
        product.stock < 0 ||
        product.lowStockThreshold < 0 ||
        product.category.trim().isEmpty ||
        product.unit.trim().isEmpty ||
        product.locationLabel.trim().isEmpty) {
      throw ArgumentError('Data produk tidak valid');
    }
    final storeId = _requireStoreId();
    final payload = FirestoreSchema.withFirestoreTimestamps(
      FirestoreSchema.productDocument(product, updatedAt: _now()),
    );
    payload['updatedAt'] = FieldValue.serverTimestamp();
    await firestore
        .doc(FirestoreSchema.productPath(storeId, product.id))
        .set(payload, SetOptions(merge: true));
    onChanged?.call();
  }

  @override
  Future<void> delete(String id) async {
    final storeId = _requireStoreId();
    await firestore
        .doc(FirestoreSchema.productPath(storeId, id))
        .set({
          'schemaVersion': FirestoreSchema.version,
          'deletedAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
    onChanged?.call();
  }

  @override
  Future<void> seedIfEmpty(List<ProductRecord> starterRecords) async {
    final current = await listProducts();
    if (current.isEmpty) {
      for (final record in starterRecords) {
        await save(record);
      }
    }
  }

  String _requireStoreId() {
    final storeId = resolveStoreId();
    if (storeId == null || storeId.trim().isEmpty) {
      throw StateError('Belum ada toko aktif untuk menyimpan produk.');
    }
    return storeId;
  }

  void dispose() {
    _disposed = true;
    stopSync();
  }
}
