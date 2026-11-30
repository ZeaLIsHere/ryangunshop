import 'package:cloud_firestore/cloud_firestore.dart';

import 'firestore_schema.dart';
import 'outbox.dart';
import 'sync_engine.dart';
import 'monitor_sync.dart';

/// Penulis outbox ke Firestore.
///
/// Setiap entri menulis satu dokumen dengan ID yang sudah ditentukan perangkat
/// (`TRX-...` atau ID produk), sehingga pengiriman ulang setelah gangguan
/// jaringan tidak membuat nota ganda.
class FirestoreSyncTarget implements SyncTarget {
  FirestoreSyncTarget({
    required this.firestore,
    this.storeId = FirestoreSchema.defaultStoreId,
    this.resolveStoreId,
  });

  final FirebaseFirestore firestore;
  final String storeId;
  final String? Function()? resolveStoreId;

  String get _targetStoreId {
    if (resolveStoreId != null) {
      final resolved = resolveStoreId!();
      if (resolved == null || resolved.trim().isEmpty) {
        throw StateError('Belum ada toko aktif untuk sinkronisasi');
      }
      return resolved;
    }
    return storeId;
  }

  @override
  Future<void> apply(OutboxEntry entry) async {
    final targetStoreId = _targetStoreId;
    if (entry.entity == SyncEntityType.layout) {
      await writeMonitorLayout(firestore, targetStoreId, entry.payload);
      return;
    }
    final path = switch (entry.entity) {
      SyncEntityType.layout => throw StateError(
        'Layout ditangani secara atomik',
      ),
      SyncEntityType.product => FirestoreSchema.productPath(
        targetStoreId,
        entry.entityId,
      ),
      SyncEntityType.transaction => FirestoreSchema.transactionPath(
        targetStoreId,
        entry.entityId,
      ),
    };
    final document = firestore.doc(path);

    if (entry.operation == SyncOperation.delete) {
      // Penghapusan produk memakai *soft delete* supaya perangkat lain
      // membuang salinannya alih-alih menghidupkannya kembali.
      await document.set(
        FirestoreSchema.withFirestoreTimestamps(entry.payload),
        SetOptions(merge: true),
      );
      return;
    }

    if (entry.entity == SyncEntityType.product) {
      await firestore.runTransaction((tx) async {
        final current = await tx.get(document);
        final data = FirestoreSchema.withFirestoreTimestamps(entry.payload);
        final remote = current.data();
        // Operasi stok tertunda tidak boleh mengembalikan lokasi sebelum Monitor.
        // Baca produk yang sama, bukan koleksi layout, agar izin layout tidak
        // menjadi prasyarat unggah transaksi kasir.
        if (remote?['monitorLocationToken'] is String) {
          data['fixtureId'] = remote!['fixtureId'];
          data['locationLabel'] = remote['locationLabel'];
        }
        tx.set(document, data, SetOptions(merge: true));
      });
      return;
    }
    // Produk memakai merge agar perubahan stok dari perangkat lain tidak
    // menghapus bidang yang tidak dikirim. Nota ditulis utuh karena bersifat
    // catatan permanen.
    await document.set(
      FirestoreSchema.withFirestoreTimestamps(entry.payload),
      SetOptions(merge: entry.entity == SyncEntityType.product),
    );
  }
}
