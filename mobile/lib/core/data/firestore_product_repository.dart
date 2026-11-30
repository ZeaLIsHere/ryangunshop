import 'package:cloud_firestore/cloud_firestore.dart';

import 'product_record.dart';
import 'product_repository.dart';
import 'sync/firestore_schema.dart';

/// Sumber produk cloud langsung via Firestore dengan cache sesi singkat
/// (dipakai pada platform tanpa SQLite seperti Web agar navigasi tetap instan).
class FirestoreProductRepository implements ProductRepository {
  FirestoreProductRepository({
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

  String? _cachedStoreId;
  List<ProductRecord>? _cachedProducts;
  DateTime? _cacheExpiresAt;

  bool _hasFreshCache(String storeId) =>
      _cachedStoreId == storeId &&
      _cachedProducts != null &&
      _cacheExpiresAt != null &&
      _now().isBefore(_cacheExpiresAt!);

  void invalidateCache() {
    _cachedStoreId = null;
    _cachedProducts = null;
    _cacheExpiresAt = null;
  }

  @override
  Future<List<ProductRecord>> listProducts() async {
    final storeId = resolveStoreId();
    if (storeId == null || storeId.isEmpty) return const [];
    if (_hasFreshCache(storeId)) {
      return _cachedProducts!;
    }
    final snap = await firestore
        .collection(FirestoreSchema.productsPath(storeId))
        .get();
    final products = <ProductRecord>[];
    for (final doc in snap.docs) {
      final data = doc.data();
      if (data['deletedAt'] != null) continue;
      try {
        products.add(FirestoreSchema.productFromDocument(doc.id, data));
      } catch (_) {}
    }
    products.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    final frozen = List<ProductRecord>.unmodifiable(products);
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
        .get();
    for (final doc in snap.docs) {
      final data = doc.data();
      if (data['deletedAt'] != null) continue;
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
      FirestoreSchema.productDocument(product, updatedAt: DateTime.now()),
    );
    await firestore
        .doc(FirestoreSchema.productPath(storeId, product.id))
        .set(payload, SetOptions(merge: true));
    invalidateCache();
    onChanged?.call();
  }

  @override
  Future<void> delete(String id) async {
    final storeId = _requireStoreId();
    final payload = FirestoreSchema.withFirestoreTimestamps(
      FirestoreSchema.productDeletionDocument(deletedAt: DateTime.now()),
    );
    await firestore
        .doc(FirestoreSchema.productPath(storeId, id))
        .set(payload, SetOptions(merge: true));
    invalidateCache();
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
}
