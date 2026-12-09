import 'dart:async';

import 'package:flutter/widgets.dart';

import '../config/server_clock.dart';
import '../data/app_database.dart';
import '../data/cart_draft_repository.dart';
import '../data/drift_product_repository.dart';
import '../data/in_memory_product_repository.dart';
import '../data/in_memory_transaction_repository.dart';
import '../data/product_repository.dart';
import '../data/product_record.dart';
import '../data/sync/sync_queue.dart';
import '../data/sync/cloud_read_through.dart';
import '../data/transaction_repository.dart';
import '../../features/checkout/model/cart_item.dart';
import '../../features/checkout/view_model/cart_view_model.dart';
import '../../features/auth/model/user_account.dart';
import '../../features/auth/model/store_info.dart';
import '../data/auth_repository.dart';
import '../data/drift_auth_repository.dart';
import '../data/in_memory_auth_repository.dart';
import 'completed_transaction.dart';
import 'user_role.dart';

/// Keadaan sesi yang dipakai lintas fitur, misalnya peran pengguna.
///
/// Dipisahkan dari fitur agar denah, pengaturan, dan kasir membaca peran dari satu
/// sumber yang sama.
class AppSession extends ChangeNotifier {
  AppSession({
    this.database,
    this.syncQueue,
    this.cloudReadThrough,
    AuthRepository? authRepository,
    this.productRepositoryOverride,
    this.transactionRepositoryOverride,
    this.onStoreActivated,
    this.onInvalidateRemoteCaches,
    this.requireActiveStoreForCloud = false,
    this.nonBlockingCloudRead = false,
    this.allowStoreCacheReset = false,
  }) : _inMemoryProducts = InMemoryProductRepository([]),
       cart = CartViewModel(withSampleItems: false),
       _todayRevenue = 0,
       _todayTransactionCount = 0,
       _lowStockCount = 0,
       _recentTransactions = [] {
    _authRepository =
        authRepository ??
        (database != null
            ? DriftAuthRepository(database!)
            : InMemoryAuthRepository());
    _inMemoryTransactions = InMemoryTransactionRepository(
      productRepository: _inMemoryProducts,
    );
    unawaited(restoreAuthSession());
    if (database != null) {
      cart.addListener(_onCartChanged);
      unawaited(loadLocalCart());
      _dataSubscription = database!
          .customSelect(
            'SELECT 1',
            readsFrom: {
              database!.products,
              database!.transactions,
              database!.transactionItems,
            },
          )
          .watch()
          .listen((_) {
            if (_disposed) return;
            dataRevision++;
            _summaryDirty = true;
            unawaited(loadLocalSummary(refreshCloud: false));
          }, onError: (Object _) {});
    }
  }

  final AppDatabase? database;
  late final AuthRepository _authRepository;

  AuthRepository get authRepository => _authRepository;

  UserAccount? _currentUser;
  StoreInfo? _currentStore;
  bool _authReady = false;
  String? _authRecoveryError;
  int _authRevision = 0;
  Future<void>? _authRestoreFuture;

  UserAccount? get currentUser => _currentUser;
  StoreInfo? get currentStore => _currentStore;
  String? get activeStoreId => _currentUser?.activeStoreId;
  bool get isAuthenticated => _currentUser != null;
  bool get isAuthReady => _authReady;
  String? get authRecoveryError => _authRecoveryError;

  void clearAuthRecoveryError() {
    if (_authRecoveryError == null) return;
    _authRecoveryError = null;
    notifyListeners();
  }

  bool get isOwner => _currentUser?.isOwner ?? (_role == UserRole.owner);
  bool get isCashier => _currentUser?.isCashier ?? (_role == UserRole.cashier);
  bool get isCashierLinkedToStore =>
      isCashier && (_currentUser?.hasActiveStore ?? false);

  /// Antrean Firestore. Kosong berarti aplikasi berjalan lokal saja.
  final SyncQueue? syncQueue;
  final CloudReadThrough? cloudReadThrough;
  final ProductRepository? productRepositoryOverride;
  final TransactionRepository? transactionRepositoryOverride;
  final VoidCallback? onStoreActivated;
  final VoidCallback? onInvalidateRemoteCaches;
  final bool requireActiveStoreForCloud;
  final bool nonBlockingCloudRead;
  final bool allowStoreCacheReset;
  final InMemoryProductRepository _inMemoryProducts;
  late final InMemoryTransactionRepository _inMemoryTransactions;
  final CartViewModel cart;

  bool get _usesCloudDirectRepositories =>
      database == null &&
      (productRepositoryOverride != null ||
          transactionRepositoryOverride != null);

  bool get _canReadCloud =>
      !requireActiveStoreForCloud ||
      (activeStoreId != null && activeStoreId!.isNotEmpty);

  Future<void> Function()? get _beforeReadCallback {
    if (!_canReadCloud || cloudReadThrough == null) return null;
    return nonBlockingCloudRead
        ? cloudReadThrough!.scheduleRefresh
        : cloudReadThrough!.refresh;
  }

  ProductRepository get productRepository => database != null
      ? DriftProductRepository(
          database!,
          queue: syncQueue,
          beforeRead: _beforeReadCallback,
        )
      : (productRepositoryOverride ?? _inMemoryProducts);

  TransactionRepository get transactionRepository => database != null
      ? DriftTransactionRepository(
          database!,
          queue: syncQueue,
          beforeRead: _beforeReadCallback,
        )
      : (transactionRepositoryOverride ?? _inMemoryTransactions);

  /// Memicu pembaruan ringkasan dan UI setelah perubahan data cloud langsung.
  void notifyCloudDataChanged() {
    if (_disposed) return;
    dataRevision++;
    _summaryDirty = true;
    unawaited(loadLocalSummary(refreshCloud: false));
  }

  UserRole _role = UserRole.owner;

  int _todayRevenue;
  int _todayTransactionCount;
  int _lowStockCount;
  final List<CompletedTransaction> _recentTransactions;
  bool _disposed = false;
  int dataRevision = 0;
  StreamSubscription<Object?>? _dataSubscription;
  int _localLoadVersion = 0;
  bool _cartReady = false;
  bool _cartLoadFailed = false;
  bool _cartSaveFailed = false;
  bool _restoringCart = false;
  int _cartRevision = 0;
  Future<void>? _cartLoadFuture;
  Future<void> _cartWriteQueue = Future<void>.value();
  Future<void>? _summaryFuture;
  bool _summaryDirty = false;

  bool get isLocalCartReady => database == null || _cartReady;
  bool get isLocalCartLoadFailed => _cartLoadFailed;
  bool get isLocalCartSaveFailed => _cartSaveFailed;

  Future<void> loadLocalCart({bool force = false}) async {
    if (database == null || _disposed) {
      return;
    }
    if (_cartReady && !force) {
      return;
    }
    if (_cartLoadFuture != null) {
      await _cartLoadFuture;
      if (!force || _disposed) return;
    }
    final future = _readLocalCart();
    _cartLoadFuture = future;
    try {
      await future;
    } finally {
      if (identical(_cartLoadFuture, future)) {
        _cartLoadFuture = null;
      }
    }
  }

  Future<void> _readLocalCart() async {
    final revision = _cartRevision;
    try {
      final draft = await CartDraftRepository(database!).load();
      if (_disposed) return;
      if (_cartRevision == revision) {
        _restoringCart = true;
        try {
          cart.restoreDraft(
            [
              for (final item in draft.items)
                CartItem(
                  productId: item.productId,
                  productName: item.productName,
                  unitPrice: item.unitPrice,
                  quantity: item.quantity,
                  unit: item.unit,
                ),
            ],
            discount: draft.discount,
            note: draft.note,
          );
        } finally {
          _restoringCart = false;
        }
      }
      _cartReady = true;
      _cartLoadFailed = false;
      notifyListeners();
      if (_cartRevision != revision) _queueCartSave();
    } catch (_) {
      if (_disposed) return;
      _cartLoadFailed = true;
      notifyListeners();
    }
  }

  void _onCartChanged() {
    if (_restoringCart || _disposed) return;
    _cartRevision++;
    if (_cartReady) _queueCartSave();
  }

  void _queueCartSave() {
    final draft = CartDraftSnapshot(
      items: [
        for (final item in cart.items)
          CartDraftLine(
            productId: item.productId,
            productName: item.productName,
            unitPrice: item.unitPrice,
            quantity: item.quantity,
            unit: item.unit,
          ),
      ],
      discount: cart.discount,
      note: cart.note,
    );
    final source = CartDraftRepository(database!);
    _cartWriteQueue = _cartWriteQueue
        .catchError((Object _) {})
        .then((_) => source.save(draft));
    unawaited(
      _cartWriteQueue.then(
        (_) {
          if (_disposed || !_cartSaveFailed) return;
          _cartSaveFailed = false;
          notifyListeners();
        },
        onError: (Object _, StackTrace _) {
          if (_disposed) return;
          _cartSaveFailed = true;
          notifyListeners();
        },
      ),
    );
  }

  Future<void> flushCartDraft() async {
    await loadLocalCart();
    if (database == null) return;
    if (!_cartReady) throw StateError('Draft keranjang gagal dimuat');
    await _cartWriteQueue;
  }

  Future<void> finishLocalWrites() async {
    final loading = _cartLoadFuture;
    if (loading != null) await loading;
    await _cartWriteQueue;
  }

  Future<void> refreshCloud({bool force = false}) async {
    if (!_canReadCloud) return;
    if (force) {
      onInvalidateRemoteCaches?.call();
      if (_usesCloudDirectRepositories) {
        dataRevision++;
        _summaryDirty = true;
        await loadLocalSummary(refreshCloud: true);
        return;
      }
    }
    await cloudReadThrough?.refresh(force: force);
  }

  Future<void> loadLocalSummary({bool refreshCloud = true}) {
    return _summaryFuture ??= _reloadSummary(refreshCloud: refreshCloud)
        .whenComplete(() => _summaryFuture = null);
  }

  Future<void> _reloadSummary({required bool refreshCloud}) async {
    do {
      _summaryDirty = false;
      await _loadSummary(refreshCloud: refreshCloud);
      refreshCloud = false;
    } while (_summaryDirty && !_disposed);
  }

  Future<void> _loadSummary({required bool refreshCloud}) async {
    if (_disposed) return;
    final source = !refreshCloud && database != null
        ? DriftTransactionRepository(database!)
        : transactionRepository;
    final products = !refreshCloud && database != null
        ? DriftProductRepository(database!)
        : productRepository;
    final version = ++_localLoadVersion;
    try {
      final results = await Future.wait<Object>([
        source.summaryForDay(ServerClock.now()),
        source.listRecent(limit: 20),
        products.listProducts(),
      ]);
      final today = results[0] as DailySalesSummary;
      final recent = results[1] as List<TransactionRecord>;
      final allProducts = results[2] as List<ProductRecord>;
      if (_disposed || version != _localLoadVersion) return;
      _todayRevenue = today.total;
      _todayTransactionCount = today.count;
      _lowStockCount = allProducts
          .where((p) => p.stock > 0 && p.stock <= p.lowStockThreshold)
          .length;
      _recentTransactions
        ..clear()
        ..addAll(
          recent.map(
            (row) {
              final localTime = row.createdAt.toLocal();
              return CompletedTransaction(
                id: row.id,
                timeLabel:
                    '${localTime.hour.toString().padLeft(2, '0')}:${localTime.minute.toString().padLeft(2, '0')} WIB',
                title: row.summaryTitle,
                amount: row.totalAmount,
                itemCount: row.itemCount,
                paymentMethod: row.paymentMethod == 'qris' ? 'QRIS' : 'Tunai',
              );
            },
          ),
        );
      notifyListeners();
    } catch (_) {
      // Data contoh tidak boleh ditampilkan sebagai pengganti data lokal.
    }
  }

  UserRole get role => _role;
  int get todayRevenue => _todayRevenue;
  int get todayTransactionCount => _todayTransactionCount;
  int get lowStockCount => _lowStockCount;
  int get todayAverageRevenue => _todayTransactionCount > 0
      ? (_todayRevenue / _todayTransactionCount).round()
      : 0;
  List<CompletedTransaction> get recentTransactions =>
      List.unmodifiable(_recentTransactions);

  void recordTransaction({
    required int totalAmount,
    required List<CartItem> items,
    required String paymentMethod,
    int? cashReceived,
    int? changeAmount,
  }) {
    _todayRevenue += totalAmount;
    _todayTransactionCount += 1;
    final now = ServerClock.now();
    final timeStr =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')} WIB';
    final trxId = 'TRX-${9482 + _recentTransactions.length - 3}';
    final title = items.isNotEmpty
        ? (items.length == 1
              ? items.first.productName
              : '${items.first.productName} (+${items.length - 1} item)')
        : 'Pesanan Kasir';

    _recentTransactions.insert(
      0,
      CompletedTransaction(
        id: trxId,
        timeLabel: timeStr,
        title: title,
        amount: totalAmount,
        itemCount: items.fold(0, (sum, it) => sum + it.quantity),
        paymentMethod: paymentMethod,
      ),
    );
    notifyListeners();
  }

  /// Pintasan bagi fitur yang perlu tahu apakah mode edit denah boleh dibuka.
  bool get canEditFloorPlan => _role.canEditFloorPlan;

  void selectRole(UserRole role) {
    if (role == _role) {
      return;
    }
    _role = role;
    notifyListeners();
  }

  Future<void> ensureAuthRestored() {
    if (_authReady) return Future<void>.value();
    return _authRestoreFuture ?? restoreAuthSession();
  }

  Future<void> restoreAuthSession() {
    return _authRestoreFuture ??= _restoreAuthSessionImpl().whenComplete(() {
      _authRestoreFuture = null;
    });
  }

  Future<void> _restoreAuthSessionImpl() async {
    final revision = _authRevision;
    try {
      final user = await _authRepository.getCurrentUser();
      if (_disposed || _authRevision != revision) return;
      if (user != null) {
        if (user.activeStoreId != null) {
          if (database != null) {
            await _prepareStoreScope(user.activeStoreId);
          }
          final store = await _authRepository.getStore(user.activeStoreId!);
          if (_disposed || _authRevision != revision) return;
          _currentUser = user;
          _role = user.role;
          _currentStore = store;
          if (database != null || _usesCloudDirectRepositories) {
            dataRevision++;
            _summaryDirty = true;
            onStoreActivated?.call();
            unawaited(loadLocalSummary(refreshCloud: true));
          }
        } else {
          if (database != null) await finishLocalWrites();
          _currentUser = user;
          _role = user.role;
          _currentStore = null;
          _clearBusinessState();
        }
      } else {
        _currentStore = null;
      }
    } on StoreScopeBlockedException catch (error) {
      _authRecoveryError = error.message;
      try {
        await _authRepository.logout();
      } catch (_) {}
      _currentUser = null;
      _currentStore = null;
      _clearBusinessState();
    } on AuthException catch (error) {
      if (_authRevision == revision) {
        _authRecoveryError = error.message;
        _currentUser = null;
        _currentStore = null;
        _clearBusinessState();
      }
    } catch (_) {
      if (_authRevision == revision) {
        _currentUser = null;
        _currentStore = null;
        _clearBusinessState();
      }
    } finally {
      _authReady = true;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  Future<UserAccount> login(String email, String password) async {
    final user = await _authRepository.login(email: email, password: password);
    await _applyAuthenticatedUser(user);
    return user;
  }

  Future<UserAccount> registerOwner({
    required String name,
    required String email,
    required String password,
    required String storeName,
    String? storeAddress,
  }) async {
    final user = await _authRepository.registerOwner(
      name: name,
      email: email,
      password: password,
      storeName: storeName,
      storeAddress: storeAddress,
    );
    await _applyAuthenticatedUser(user);
    return user;
  }

  Future<UserAccount> registerCashier({
    required String name,
    required String email,
    required String password,
  }) async {
    final user = await _authRepository.registerCashier(
      name: name,
      email: email,
      password: password,
    );
    await _applyAuthenticatedUser(user);
    return user;
  }

  Future<void> logout() async {
    if (database != null) await finishLocalWrites();
    await _authRepository.logout();
    _authRevision++;
    _authReady = true;
    _currentUser = null;
    _currentStore = null;
    _clearBusinessState();
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> refreshCurrentUser() async {
    if (_currentUser == null) return;
    final updated = await _authRepository.getCurrentUser();
    if (updated != null) {
      await _applyAuthenticatedUser(updated);
    }
  }

  Future<void> _applyAuthenticatedUser(UserAccount user) async {
    StoreInfo? store;
    try {
      if (user.activeStoreId != null) {
        if (database != null) {
          await _prepareStoreScope(user.activeStoreId);
        }
        store = await _authRepository.getStore(user.activeStoreId!);
      } else {
        if (database != null) await finishLocalWrites();
        _clearBusinessState();
      }
    } catch (error) {
      try {
        await _authRepository.logout();
      } catch (_) {}
      _authRevision++;
      _authReady = true;
      _currentUser = null;
      _currentStore = null;
      _clearBusinessState();
      if (!_disposed) notifyListeners();
      if (error is StoreScopeBlockedException) {
        throw AuthException(error.message);
      }
      rethrow;
    }
    _authRevision++;
    _authReady = true;
    _authRecoveryError = null;
    _currentUser = user;
    _role = user.role;
    _currentStore = store;
    if (database != null || _usesCloudDirectRepositories) {
      dataRevision++;
      _summaryDirty = true;
      if (user.activeStoreId != null) {
        onStoreActivated?.call();
        unawaited(loadLocalSummary(refreshCloud: true));
      } else {
        unawaited(loadLocalSummary(refreshCloud: false));
      }
    }
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void> _prepareStoreScope(String? storeId) async {
    if (database == null || storeId == null) return;
    await finishLocalWrites();
    final changed = await database!.ensureStoreScope(
      storeId,
      allowCacheReset: allowStoreCacheReset,
      protectLegacyData: allowStoreCacheReset,
    );
    if (changed) {
      _clearBusinessState();
      onInvalidateRemoteCaches?.call();
    }
    await loadLocalCart(force: true);
  }

  void _clearBusinessState() {
    _localLoadVersion++;
    _todayRevenue = 0;
    _todayTransactionCount = 0;
    _lowStockCount = 0;
    _recentTransactions.clear();
    _restoringCart = true;
    try {
      cart.clearCart();
    } finally {
      _restoringCart = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_dataSubscription?.cancel());
    cart.removeListener(_onCartChanged);
    cart.dispose();
    super.dispose();
  }
}

/// Menyediakan [AppSession] untuk seluruh pohon widget.
///
/// Dipasang sekali di akar aplikasi, lalu dibaca dengan
/// `AppSessionScope.of(context)`.
class AppSessionScope extends InheritedNotifier<AppSession> {
  const AppSessionScope({
    required AppSession session,
    required super.child,
    super.key,
  }) : super(notifier: session);

  static AppSession? maybeOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppSessionScope>();
    return scope?.notifier;
  }

  static AppSession of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppSessionScope>();
    assert(scope != null, 'AppSessionScope belum dipasang di atas widget ini.');
    return scope!.notifier!;
  }
}
