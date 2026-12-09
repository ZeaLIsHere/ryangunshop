import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/config/firebase_bootstrap.dart';
import '../core/config/server_clock.dart';
import '../core/data/app_database.dart';
import '../core/data/drift_auth_repository.dart';
import '../core/data/firebase_auth_repository.dart';
import '../core/data/firestore_product_repository.dart';
import '../core/data/firestore_transaction_repository.dart';
import '../core/data/sync/drift_sync_queue.dart';
import '../core/data/sync/cloud_read_through.dart';
import '../core/data/sync/firestore_sync_target.dart';
import '../core/data/sync/sync_engine.dart';
import '../core/data/sync/sync_queue.dart';
import '../core/session/app_session.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_spacing.dart';
import '../core/theme/app_theme.dart';
import 'routing/app_router.dart';

/// Akar aplikasi RyanGunshop.
class RyanGunshopApp extends StatefulWidget {
  const RyanGunshopApp({this.session, this.useLocalStorage = false, super.key});

  /// Sesi yang dipakai aplikasi. Bila kosong, aplikasi membuat sesinya sendiri.
  /// Pengujian dapat mengoper sesi agar keadaan awal mudah diatur.
  final AppSession? session;
  final bool useLocalStorage;

  @override
  State<RyanGunshopApp> createState() => _RyanGunshopAppState();
}

class _RyanGunshopAppState extends State<RyanGunshopApp> {
  late final AppDatabase? _database =
      widget.session == null && widget.useLocalStorage
      ? AppDatabase(openAppDatabase())
      : null;
  late final SyncQueue? _syncQueue =
      _database == null || !FirebaseBootstrap.storeSyncEnabled
      ? null
      : DriftSyncQueue(_database);
  late final SyncEngine? _syncEngine =
      _syncQueue == null || !FirebaseBootstrap.isReady
      ? null
      : SyncEngine(
          queue: _syncQueue,
          target: FirestoreSyncTarget(
            firestore: FirebaseFirestore.instance,
            storeId: FirebaseBootstrap.storeId,
            resolveStoreId: () => _session.activeStoreId,
          ),
        );
  late final CloudReadThrough? _cloudReadThrough =
      _database == null ||
          !FirebaseBootstrap.isReady ||
          !FirebaseBootstrap.storeSyncEnabled
      ? null
      : CloudReadThrough(
          database: _database,
          fetch: FirestoreReadSource(
            FirebaseFirestore.instance,
            storeId: FirebaseBootstrap.storeId,
            resolveStoreId: () => _session.activeStoreId,
          ).fetch,
        );
  late final FirestoreProductRepository? _remoteProducts =
      _database == null &&
          FirebaseBootstrap.isReady &&
          FirebaseBootstrap.storeSyncEnabled
      ? FirestoreProductRepository(
          firestore: FirebaseFirestore.instance,
          resolveStoreId: () => _session.activeStoreId,
          onChanged: () => _session.notifyCloudDataChanged(),
        )
      : null;
  late final FirestoreTransactionRepository? _remoteTransactions =
      _database == null &&
          FirebaseBootstrap.isReady &&
          FirebaseBootstrap.storeSyncEnabled
      ? FirestoreTransactionRepository(
          firestore: FirebaseFirestore.instance,
          resolveStoreId: () => _session.activeStoreId,
          onChanged: () => _session.notifyCloudDataChanged(),
        )
      : null;
  late final AppSession _session =
      widget.session ??
      AppSession(
        database: _database,
        syncQueue: _syncQueue,
        cloudReadThrough: _cloudReadThrough,
        authRepository: FirebaseBootstrap.isReady
            ? FirebaseAuthRepository(
                localCache: _database != null
                    ? DriftAuthRepository(_database)
                    : null,
                disableLocalCache: _database == null,
              )
            : null,
        productRepositoryOverride: _remoteProducts,
        transactionRepositoryOverride: _remoteTransactions,
        onStoreActivated: () {
          final storeId = _session.activeStoreId;
          if (storeId != null && FirebaseBootstrap.isReady) {
            unawaited(
              ServerClock.syncWithFirestore(
                FirebaseFirestore.instance,
                storeId,
              ),
            );
            _remoteProducts?.syncStore(storeId);
            _remoteTransactions?.syncStore(storeId);
          }
          if (_syncEngine != null && storeId != null) {
            unawaited(_syncEngine.flush());
          }
        },
        onInvalidateRemoteCaches: () {
          _remoteProducts?.invalidateCache();
          _remoteTransactions?.invalidateCache();
        },
        requireActiveStoreForCloud: true,
        nonBlockingCloudRead: true,
        allowStoreCacheReset: _syncEngine != null && _cloudReadThrough != null,
      );
  late final bool _ownsSession = widget.session == null;
  Timer? _syncTimer;

  @override
  void initState() {
    super.initState();
    _session.addListener(_refreshStartup);
    _session.loadLocalSummary();
    if (_syncEngine != null) {
      if (_session.activeStoreId != null) {
        unawaited(_syncEngine.flush());
      }
      _syncTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (!_session.isAuthenticated || _session.activeStoreId == null) return;
        unawaited(_syncEngine.flush());
        unawaited(_session.refreshCloud());
      });
    }
  }

  void _refreshStartup() {
    if (mounted) setState(() {});
    if (!_session.isAuthenticated || _session.activeStoreId == null) {
      _remoteProducts?.stopSync();
      _remoteTransactions?.stopSync();
    }
    if (_syncEngine != null &&
        _session.isAuthenticated &&
        _session.activeStoreId != null) {
      unawaited(_syncEngine.flush());
    }
  }

  @override
  void dispose() {
    _syncTimer?.cancel();
    _session.removeListener(_refreshStartup);
    _remoteProducts?.dispose();
    _remoteTransactions?.dispose();
    final database = _database;
    final pendingWrites = database == null
        ? null
        : Future.wait<void>([
            _session.finishLocalWrites(),
            if (_cloudReadThrough != null) _cloudReadThrough.finish(),
          ]).then<void>((_) {});
    _cloudReadThrough?.dispose();
    if (_ownsSession) {
      _session.dispose();
    }
    if (database != null) {
      unawaited(
        pendingWrites!.whenComplete(database.close).catchError((Object _) {}),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_session.isLocalCartReady) {
      return AppSessionScope(
        session: _session,
        child: MaterialApp(
          key: const ValueKey('local-storage-startup'),
          title: 'RyanGunshop',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          home: Scaffold(
            backgroundColor: AppColors.canvas,
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _session.isLocalCartLoadFailed
                        ? Icons.error_outline
                        : Icons.inventory_2_outlined,
                    color: _session.isLocalCartLoadFailed
                        ? AppColors.error
                        : AppColors.primary,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    _session.isLocalCartLoadFailed
                        ? 'Data keranjang gagal dimuat'
                        : 'Menyiapkan data kasir lokal',
                  ),
                  if (_session.isLocalCartLoadFailed)
                    TextButton.icon(
                      onPressed: _session.loadLocalCart,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Coba lagi'),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return AppSessionScope(
      session: _session,
      child: MaterialApp(
        key: const ValueKey('main-app'),
        title: 'RyanGunshop',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        initialRoute: AppRoutes.splash,
        onGenerateRoute: AppRouter.onGenerateRoute,
      ),
    );
  }
}
