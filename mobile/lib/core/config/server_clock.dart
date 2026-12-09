import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;

/// Jam terpusat berbasis waktu server agar aplikasi tidak bergantung pada jam
/// perangkat pengguna yang bisa keliru atau diubah manual.
abstract final class ServerClock {
  static final Stopwatch _stopwatch = Stopwatch();
  static DateTime? _anchorServerUtc;
  static DateTime? _testOverride;
  static Future<DateTime?>? _inFlightHttpSync;
  static Future<DateTime?>? _inFlightFirestoreSync;

  /// Menandakan apakah jam sudah pernah disinkronkan dengan server.
  static bool get isSynced => _testOverride != null || _anchorServerUtc != null;

  /// Waktu terkini berdasarkan offset server (dalam zona waktu lokal toko).
  static DateTime now() {
    final testNow = _testOverride;
    if (testNow != null) return testNow;
    final anchor = _anchorServerUtc;
    if (anchor == null) return DateTime.now();
    return anchor.add(_stopwatch.elapsed).toLocal();
  }

  /// Menetapkan titik acuan waktu server UTC menggunakan stopwatch monotonik
  /// sehingga perubahan jam perangkat tidak menggeser waktu berjalan.
  static void anchor(DateTime serverTime) {
    _anchorServerUtc = serverTime.toUtc();
    _stopwatch
      ..reset()
      ..start();
  }

  /// Menyinkronkan jam server lewat header HTTP `Date` (tersedia sebelum login
  /// pada perangkat native).
  static Future<DateTime?> syncFromHttp({
    http.Client? client,
    Duration timeout = const Duration(seconds: 5),
  }) {
    if (kIsWeb) return Future<DateTime?>.value(_anchorServerUtc);
    return _inFlightHttpSync ??= _syncFromHttpImpl(
      client: client,
      timeout: timeout,
    ).whenComplete(() => _inFlightHttpSync = null);
  }

  static Future<DateTime?> _syncFromHttpImpl({
    http.Client? client,
    required Duration timeout,
  }) async {
    final ownClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      final response = await httpClient
          .head(Uri.parse('https://firestore.googleapis.com/'))
          .timeout(timeout);
      final rawDate = response.headers['date'];
      final parsed = rawDate == null ? null : parseHttpDate(rawDate);
      if (parsed != null) {
        anchor(parsed);
        return parsed.toLocal();
      }
    } catch (_) {
      // Abaikan bila belum ada jaringan; akan disinkronkan ulang saat online.
    } finally {
      if (ownClient) httpClient.close();
    }
    return null;
  }

  /// Menyinkronkan jam langsung ke server Firestore lewat dokumen `meta/server_clock`.
  static Future<DateTime?> syncWithFirestore(
    FirebaseFirestore firestore,
    String storeId, {
    Duration timeout = const Duration(seconds: 6),
  }) {
    final cleanStoreId = storeId.trim();
    if (cleanStoreId.isEmpty || cleanStoreId.contains('/')) {
      return Future<DateTime?>.value(null);
    }
    return _inFlightFirestoreSync ??= _syncWithFirestoreImpl(
      firestore,
      cleanStoreId,
      timeout: timeout,
    ).whenComplete(() => _inFlightFirestoreSync = null);
  }

  static Future<DateTime?> _syncWithFirestoreImpl(
    FirebaseFirestore firestore,
    String storeId, {
    required Duration timeout,
  }) async {
    try {
      final ref = firestore.doc('stores/$storeId/meta/server_clock');
      await ref
          .set({'updatedAt': FieldValue.serverTimestamp()})
          .timeout(timeout);
      final snap = await ref
          .get(const GetOptions(source: Source.server))
          .timeout(timeout);
      final ts = snap.data()?['updatedAt'];
      if (ts is Timestamp) {
        final serverTime = ts.toDate();
        anchor(serverTime);
        return serverTime.toLocal();
      }
    } catch (_) {
      // Fallback ke sync HTTP jika belum bisa menulis meta toko.
      return syncFromHttp(timeout: timeout);
    }
    return null;
  }

  /// Mengurai format tanggal HTTP IMF-fixdate (`Wed, 21 Oct 2015 07:28:00 GMT`)
  /// secara murni tanpa `dart:io` agar kompatibel dengan Android dan Web.
  @visibleForTesting
  static DateTime? parseHttpDate(String header) {
    final match = RegExp(
      r'^[A-Za-z]{3},\s+(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})\s+GMT$',
    ).firstMatch(header.trim());
    if (match == null) return null;
    const months = {
      'jan': 1,
      'feb': 2,
      'mar': 3,
      'apr': 4,
      'may': 5,
      'jun': 6,
      'jul': 7,
      'aug': 8,
      'sep': 9,
      'oct': 10,
      'nov': 11,
      'dec': 12,
    };
    final day = int.tryParse(match.group(1)!);
    final month = months[match.group(2)!.toLowerCase()];
    final year = int.tryParse(match.group(3)!);
    final hour = int.tryParse(match.group(4)!);
    final minute = int.tryParse(match.group(5)!);
    final second = int.tryParse(match.group(6)!);
    if (day == null ||
        month == null ||
        year == null ||
        hour == null ||
        minute == null ||
        second == null) {
      return null;
    }
    return DateTime.utc(year, month, day, hour, minute, second);
  }

  @visibleForTesting
  static void setForTesting(DateTime serverTime) {
    _testOverride = serverTime;
  }

  @visibleForTesting
  static void resetForTesting() {
    _testOverride = null;
    _anchorServerUtc = null;
    _stopwatch
      ..stop()
      ..reset();
  }
}
