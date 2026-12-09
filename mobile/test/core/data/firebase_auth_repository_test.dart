import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ryangunshop/core/config/firebase_bootstrap.dart';
import 'package:ryangunshop/core/data/app_database.dart';
import 'package:ryangunshop/core/data/auth_repository.dart';
import 'package:ryangunshop/core/data/drift_auth_repository.dart';
import 'package:ryangunshop/core/data/firebase_auth_repository.dart';
import 'package:ryangunshop/core/data/product_record.dart';
import 'package:ryangunshop/core/data/sync/drift_sync_queue.dart';
import 'package:ryangunshop/core/data/sync/firestore_schema.dart';
import 'package:ryangunshop/core/data/sync/outbox.dart';
import 'package:ryangunshop/core/session/app_session.dart';
import 'package:ryangunshop/core/session/user_role.dart';
import 'package:ryangunshop/features/checkout/model/cart_item.dart';
import 'package:ryangunshop/features/auth/model/cashier_invitation.dart';
import 'package:ryangunshop/features/auth/model/store_info.dart';
import 'package:ryangunshop/features/auth/model/store_member.dart';
import 'package:ryangunshop/features/auth/model/user_account.dart';

class _FakeFirebaseAuthGateway implements FirebaseAuthGateway {
  final Map<String, ({String uid, String password, String? displayName})>
      _authUsersByEmail = {};
  final Map<String, UserAccount> cloudUsers = {};
  final Map<String, StoreInfo> cloudStores = {};
  final Map<String, Map<String, StoreMember>> cloudMembersByStore = {};
  final Map<String, CashierInvitation> cloudInvitations = {};

  AuthIdentity? _current;
  bool failSaveProfile = false;
  bool failNetworkOnFetch = false;
  int deleteRollbackCount = 0;
  int _counter = 0;

  @override
  AuthIdentity? get currentIdentity => _current;

  void seedConsoleUser({
    required String uid,
    required String email,
    required String password,
    String? displayName,
  }) {
    _authUsersByEmail[email.toLowerCase()] = (
      uid: uid,
      password: password,
      displayName: displayName,
    );
  }

  @override
  Future<AuthIdentity> createUser({
    required String email,
    required String password,
    required String displayName,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    if (_authUsersByEmail.containsKey(cleanEmail)) {
      throw const AuthException('Email sudah terdaftar.');
    }
    if (password.length < 6) {
      throw const AuthException('Password terlalu lemah (minimal 6 karakter).');
    }
    _counter++;
    final uid = 'fb-uid-$_counter';
    _authUsersByEmail[cleanEmail] = (
      uid: uid,
      password: password,
      displayName: displayName,
    );
    _current = AuthIdentity(
      uid: uid,
      email: cleanEmail,
      displayName: displayName,
    );
    return _current!;
  }

  @override
  Future<AuthIdentity> signIn({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final record = _authUsersByEmail[cleanEmail];
    if (record == null || record.password != password) {
      throw const AuthException('Email atau password salah.');
    }
    _current = AuthIdentity(
      uid: record.uid,
      email: cleanEmail,
      displayName: record.displayName,
    );
    return _current!;
  }

  @override
  Future<void> signOut() async {
    _current = null;
  }

  @override
  Future<void> deleteUserIfCurrent(String uid) async {
    deleteRollbackCount++;
    _authUsersByEmail.removeWhere((_, value) => value.uid == uid);
    if (_current?.uid == uid) {
      _current = null;
    }
  }

  @override
  Future<void> saveOwnerProfile({
    required UserAccount user,
    required StoreInfo store,
    required StoreMember ownerMember,
  }) async {
    if (failSaveProfile) {
      throw const AuthException('Simulasi gagal simpan profil toko.');
    }
    cloudStores[store.id] = store;
    cloudMembersByStore.putIfAbsent(store.id, () => {})[user.id] = ownerMember;
    cloudUsers[user.id] = user;
  }

  @override
  Future<void> saveUserProfile(UserAccount user) async {
    if (failSaveProfile) {
      throw const AuthException('Simulasi gagal simpan profil role.');
    }
    cloudUsers[user.id] = user;
  }

  @override
  Future<UserAccount?> fetchUserProfile(String uid) async {
    if (failNetworkOnFetch) {
      throw TimeoutException('Offline');
    }
    return cloudUsers[uid];
  }

  @override
  Future<UserAccount?> findUserByEmail(String email) async {
    if (failNetworkOnFetch) {
      throw TimeoutException('Offline');
    }
    final cleanEmail = email.trim().toLowerCase();
    for (final user in cloudUsers.values) {
      if (user.email.toLowerCase() == cleanEmail) return user;
    }
    return null;
  }

  @override
  Future<StoreInfo?> fetchStore(String storeId) async {
    if (failNetworkOnFetch) {
      throw TimeoutException('Offline');
    }
    return cloudStores[storeId];
  }

  @override
  Future<void> createInvitation(CashierInvitation invitation) async {
    cloudInvitations[invitation.id] = invitation;
  }

  @override
  Future<List<CashierInvitation>> listStoreInvitations(String storeId) async {
    final list = cloudInvitations.values
        .where((inv) => inv.storeId == storeId)
        .toList();
    list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  @override
  Future<List<CashierInvitation>> listCashierInvitations(
    String cashierEmail,
  ) async {
    final cleanEmail = cashierEmail.trim().toLowerCase();
    final list = cloudInvitations.values
        .where((inv) => inv.cashierEmail.toLowerCase() == cleanEmail)
        .toList();
    list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list;
  }

  @override
  Future<CashierInvitation?> fetchInvitation(String invitationId) async =>
      cloudInvitations[invitationId];

  @override
  Future<void> acceptInvitation({
    required CashierInvitation invitation,
    required UserAccount cashier,
    required DateTime respondedAt,
  }) async {
    cloudInvitations[invitation.id] = invitation.copyWith(
      status: InvitationStatus.accepted,
      respondedAt: respondedAt,
    );
    cloudUsers[cashier.id] = cashier.copyWith(activeStoreId: invitation.storeId);
    cloudMembersByStore.putIfAbsent(invitation.storeId, () => {})[cashier.id] =
        StoreMember(
          id: 'mem_${invitation.storeId}_${cashier.id}',
          storeId: invitation.storeId,
          userId: cashier.id,
          userName: cashier.name,
          userEmail: cashier.email.toLowerCase(),
          role: 'cashier',
          joinedAt: respondedAt,
          isActive: true,
        );
  }

  @override
  Future<void> updateInvitationStatus({
    required String invitationId,
    required InvitationStatus status,
    required DateTime respondedAt,
  }) async {
    final current = cloudInvitations[invitationId];
    if (current != null) {
      cloudInvitations[invitationId] = current.copyWith(
        status: status,
        respondedAt: respondedAt,
      );
    }
  }

  @override
  Future<List<StoreMember>> listStoreMembers(String storeId) async {
    return (cloudMembersByStore[storeId]?.values ?? const <StoreMember>[])
        .where((m) => m.isActive && m.role == 'cashier')
        .toList();
  }

  @override
  Future<bool> hasActiveStoreMemberEmail(String storeId, String email) async {
    final cleanEmail = email.trim().toLowerCase();
    return (cloudMembersByStore[storeId]?.values ?? const <StoreMember>[]).any(
      (m) => m.isActive && m.userEmail.toLowerCase() == cleanEmail,
    );
  }

  @override
  Future<void> removeStoreMember({
    required String storeId,
    required String memberUserId,
  }) async {
    final member = cloudMembersByStore[storeId]?[memberUserId];
    if (member != null) {
      cloudMembersByStore[storeId]![memberUserId] = StoreMember(
        id: member.id,
        storeId: member.storeId,
        userId: member.userId,
        userName: member.userName,
        userEmail: member.userEmail,
        role: member.role,
        joinedAt: member.joinedAt,
        isActive: false,
      );
    }
    final user = cloudUsers[memberUserId];
    if (user != null && user.activeStoreId == storeId) {
      cloudUsers[memberUserId] = user.copyWith(clearStoreId: true);
    }
  }
}

void main() {
  late AppDatabase database;
  late DriftAuthRepository localCache;
  late _FakeFirebaseAuthGateway gateway;
  late FirebaseAuthRepository repo;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    localCache = DriftAuthRepository(database);
    gateway = _FakeFirebaseAuthGateway();
    repo = FirebaseAuthRepository(gateway: gateway, localCache: localCache);
  });

  tearDown(() async {
    await database.close();
  });

  group('FirebaseAuthRepository (Fullstack Cloud + Offline Cache)', () {
    test('sinkronisasi data toko nonaktif saat FIREBASE_ENABLED tidak disetel', () {
      expect(FirebaseBootstrap.enabled, isFalse);
      expect(FirebaseBootstrap.storeSyncEnabled, isFalse);
    });

    test(
      'registerOwner dan registerCashier menyimpan user, toko, dan anggota ke cloud Firestore',
      () async {
        final owner = await repo.registerOwner(
          name: 'Pak Ryan Admin',
          email: 'admin@ryangunshop.id',
          password: 'password123',
          storeName: 'Ryan Gunshop Fullstack',
          storeAddress: 'Jl. Merdeka 10',
        );

        expect(owner.id, 'fb-uid-1');
        expect(owner.role, UserRole.owner);
        expect(owner.activeStoreId, isNotNull);
        expect(gateway.cloudUsers[owner.id]?.role, UserRole.owner);
        expect(gateway.cloudUsers[owner.id]?.activeStoreId, owner.activeStoreId);
        expect(gateway.cloudStores[owner.activeStoreId!]?.name, 'Ryan Gunshop Fullstack');
        expect(gateway.cloudMembersByStore[owner.activeStoreId!]?[owner.id]?.role, 'owner');

        await repo.logout();

        final cashier = await repo.registerCashier(
          name: 'Andi Kasir',
          email: 'kasir@ryangunshop.id',
          password: 'password123',
        );

        expect(cashier.id, 'fb-uid-2');
        expect(cashier.role, UserRole.cashier);
        expect(cashier.activeStoreId, isNull);
        expect(gateway.cloudUsers[cashier.id]?.role, UserRole.cashier);

        await repo.logout();
        final loggedInOwner = await repo.login(
          email: 'admin@ryangunshop.id',
          password: 'password123',
        );
        expect(loggedInOwner.role, UserRole.owner);
        expect(loggedInOwner.activeStoreId, owner.activeStoreId);
        final restoredStore = await repo.getStore(loggedInOwner.activeStoreId!);
        expect(restoredStore?.name, 'Ryan Gunshop Fullstack');
      },
    );

    test(
      'rollback akun Firebase Auth jika penyimpanan profil ke Firestore gagal',
      () async {
        gateway.failSaveProfile = true;

        await expectLater(
          () => repo.registerOwner(
            name: 'Gagal Simpan',
            email: 'gagal@ryangunshop.id',
            password: 'password123',
            storeName: 'Toko Gagal',
          ),
          throwsA(isA<AuthException>()),
        );

        expect(gateway.deleteRollbackCount, 1);
        expect(gateway.currentIdentity, isNull);
      },
    );

    test(
      'getCurrentUser memakai cache SQLite lokal saat perangkat offline',
      () async {
        final owner = await repo.registerOwner(
          name: 'Pak Ryan Offline',
          email: 'offline@ryangunshop.id',
          password: 'password123',
          storeName: 'Warung Offline',
        );

        gateway.failNetworkOnFetch = true;

        final restored = await repo.getCurrentUser();
        expect(restored, isNotNull);
        expect(restored!.id, owner.id);
        expect(restored.role, UserRole.owner);

        final cachedStore = await repo.getStore(owner.activeStoreId!);
        expect(cachedStore, isNotNull);
        expect(cachedStore!.name, 'Warung Offline');
      },
    );

    test(
      'login akun yang dibuat langsung di Firebase Console otomatis memprovisi profil & toko cloud',
      () async {
        gateway.seedConsoleUser(
          uid: 'console-uid-99',
          email: 'admin@console.id',
          password: 'secretPassword',
          displayName: 'Admin Console',
        );

        final loggedIn = await repo.login(
          email: 'admin@console.id',
          password: 'secretPassword',
        );

        expect(loggedIn.id, 'console-uid-99');
        expect(loggedIn.role, UserRole.owner);
        expect(loggedIn.activeStoreId, 'str-console-uid-99');
        expect(gateway.cloudStores['str-console-uid-99']?.ownerId, 'console-uid-99');
      },
    );

    test(
      'migrasi otomatis bila akun Owner di Firestore belum punya activeStoreId',
      () async {
        gateway.seedConsoleUser(
          uid: 'legacy-owner-1',
          email: 'legacy@ryangunshop.id',
          password: 'password123',
          displayName: 'Legacy Owner',
        );
        gateway.cloudUsers['legacy-owner-1'] = UserAccount(
          id: 'legacy-owner-1',
          name: 'Legacy Owner',
          email: 'legacy@ryangunshop.id',
          role: UserRole.owner,
          activeStoreId: null,
          createdAt: DateTime(2026, 11, 20),
        );
        await localCache.cacheAuthenticatedSession(
          UserAccount(
            id: 'legacy-owner-1',
            name: 'Legacy Owner',
            email: 'legacy@ryangunshop.id',
            role: UserRole.owner,
            activeStoreId: 'str-legacy-lokal',
            createdAt: DateTime(2026, 11, 20),
          ),
          store: StoreInfo(
            id: 'str-legacy-lokal',
            name: 'Warung Lama Lokal',
            ownerId: 'legacy-owner-1',
            createdAt: DateTime(2026, 11, 20),
          ),
        );

        final loggedIn = await repo.login(
          email: 'legacy@ryangunshop.id',
          password: 'password123',
        );

        expect(loggedIn.activeStoreId, 'str-legacy-lokal');
        expect(gateway.cloudUsers['legacy-owner-1']?.activeStoreId, 'str-legacy-lokal');
        expect(gateway.cloudStores['str-legacy-lokal']?.name, 'Warung Lama Lokal');
        expect(
          gateway.cloudMembersByStore['str-legacy-lokal']?['legacy-owner-1']?.isActive,
          isTrue,
        );
      },
    );

    test('logout menghapus sesi Firebase Auth dan cache lokal', () async {
      await repo.registerCashier(
        name: 'Kasir Satu',
        email: 'kasir1@ryangunshop.id',
        password: 'password123',
      );
      expect(await repo.getCurrentUser(), isNotNull);

      await repo.logout();
      expect(gateway.currentIdentity, isNull);
      expect(await repo.getCurrentUser(), isNull);
      expect(await localCache.getCurrentUser(), isNull);
    });

    test(
      'alur undangan kasir lintas cloud: lookup, terima, dan sinkronisasi storeId Owner ke Kasir',
      () async {
        final owner = await repo.registerOwner(
          name: 'Admin Toko',
          email: 'admin_cloud@ryangunshop.id',
          password: 'password123',
          storeName: 'Toko Cloud Utama',
          storeAddress: 'Jl. Sudirman No. 8',
        );
        await repo.logout();

        final cashier = await repo.registerCashier(
          name: 'Sari Kasir',
          email: 'sari@ryangunshop.id',
          password: 'password123',
        );
        await repo.logout();

        // Hapus salinan lokal kasir untuk simulasi perangkat berbeda.
        await database.customStatement(
          "DELETE FROM app_users WHERE LOWER(email) = 'sari@ryangunshop.id'",
        );

        await repo.login(
          email: 'admin_cloud@ryangunshop.id',
          password: 'password123',
        );

        await expectLater(
          () => repo.lookupInvitableCashier(
            storeId: owner.activeStoreId!,
            cashierEmail: 'tidakada@ryangunshop.id',
          ),
          throwsA(isA<AuthException>()),
        );

        final found = await repo.lookupInvitableCashier(
          storeId: owner.activeStoreId!,
          cashierEmail: 'sari@ryangunshop.id',
        );
        expect(found.name, 'Sari Kasir');

        final invitation = await repo.createInvitation(
          storeId: owner.activeStoreId!,
          cashierEmail: 'sari@ryangunshop.id',
        );
        await repo.logout();

        await repo.login(
          email: 'sari@ryangunshop.id',
          password: 'password123',
        );
        final inbox = await repo.listCashierInvitations('sari@ryangunshop.id');
        expect(inbox.length, 1);

        await repo.acceptInvitation(
          invitationId: invitation.id,
          cashierId: cashier.id,
        );

        final session = AppSession(database: database, authRepository: repo);
        addTearDown(session.dispose);
        await session.ensureAuthRestored();

        expect(session.isCashier, isTrue);
        expect(session.isCashierLinkedToStore, isTrue);
        expect(session.activeStoreId, owner.activeStoreId);
        expect(session.currentStore?.name, 'Toko Cloud Utama');
        expect(session.currentStore?.address, 'Jl. Sudirman No. 8');

        final members = await repo.listStoreMembers(owner.activeStoreId!);
        expect(members.length, 1);
        expect(members.first.userId, cashier.id);

        await repo.removeStoreMember(
          storeId: owner.activeStoreId!,
          memberUserId: cashier.id,
        );
        expect(await repo.listStoreMembers(owner.activeStoreId!), isEmpty);
      },
    );

    test(
      'AppDatabase.ensureStoreScope mengisolasi cache lokal saat berganti storeId jika outbox kosong',
      () async {
        final sessionA = AppSession(database: database, authRepository: repo);
        addTearDown(sessionA.dispose);

        await database.ensureStoreScope('str-A');
        await sessionA.productRepository.save(
          const ProductRecord(
            id: 'prd-store-a',
            name: 'Barang Toko A',
            salePrice: 5000,
            stock: 10,
          ),
        );
        expect((await database.listProducts()).length, 1);

        // Jika masih ada outbox tertunda, data tidak boleh dihapus.
        final queue = DriftSyncQueue(database);
        await queue.enqueue(
          OutboxEntry(
            entity: SyncEntityType.product,
            entityId: 'prd-store-a',
            operation: SyncOperation.upsert,
            payload: const {'id': 'prd-store-a'},
            createdAt: DateTime.now(),
          ),
        );
        await expectLater(
          database.ensureStoreScope('str-B'),
          throwsA(isA<StoreScopeBlockedException>()),
        );
        expect((await database.listProducts()).length, 1);

        // Bila outbox bersih, pindah ke toko lain membersihkan cache toko lama.
        await database.delete(database.syncOutboxEntries).go();
        final clearedClean = await database.ensureStoreScope(
          'str-B',
          allowCacheReset: true,
        );
        expect(clearedClean, isTrue);
        expect(await database.listProducts(), isEmpty);
      },
    );

    test('login toko lain ditolak sampai outbox toko lama selesai', () async {
      final session = AppSession(
        database: database,
        authRepository: repo,
        allowStoreCacheReset: true,
      );
      addTearDown(session.dispose);
      await session.ensureAuthRestored();

      final ownerA = await session.registerOwner(
        name: 'Pemilik A',
        email: 'a@example.com',
        password: 'password123',
        storeName: 'Toko A',
      );
      await session.productRepository.save(
        const ProductRecord(
          id: 'produk-a',
          name: 'Produk A',
          salePrice: 5000,
          stock: 4,
        ),
      );
      session.cart.restoreDraft(const [
        CartItem(
          productId: 'produk-a',
          productName: 'Produk A',
          unitPrice: 5000,
          quantity: 1,
          unit: 'pcs',
        ),
      ]);
      await session.flushCartDraft();
      final queue = DriftSyncQueue(database);
      await queue.enqueue(
        OutboxEntry(
          entity: SyncEntityType.product,
          entityId: 'produk-a',
          operation: SyncOperation.upsert,
          payload: const {'id': 'produk-a'},
          createdAt: DateTime.now(),
        ),
      );

      await expectLater(
        session.registerOwner(
          name: 'Pemilik B',
          email: 'b@example.com',
          password: 'password123',
          storeName: 'Toko B',
        ),
        throwsA(
          isA<AuthException>().having(
            (error) => error.message,
            'message',
            contains('belum tersinkron'),
          ),
        ),
      );
      expect(session.isAuthenticated, isFalse);
      expect(session.cart.isEmpty, isTrue);
      expect((await database.listProducts()).single.id, 'produk-a');
      expect((await queue.pending()).length, 1);

      await repo.login(email: 'b@example.com', password: 'password123');
      final restored = AppSession(
        database: database,
        authRepository: repo,
        allowStoreCacheReset: true,
      );
      addTearDown(restored.dispose);
      await restored.ensureAuthRestored();
      expect(restored.isAuthenticated, isFalse);
      expect(restored.authRecoveryError, contains('belum tersinkron'));

      await database.delete(database.syncOutboxEntries).go();
      final ownerB = await session.login('b@example.com', 'password123');
      expect(ownerB.activeStoreId, isNot(ownerA.activeStoreId));
      expect(session.activeStoreId, ownerB.activeStoreId);
      expect(await database.listProducts(), isEmpty);
      expect(session.cart.isEmpty, isTrue);
    });

    test('data lokal lama tidak diberikan ke toko cloud baru', () async {
      await database.saveProduct(
        ProductsCompanion.insert(
          id: 'produk-lama',
          name: 'Produk lama',
          salePrice: 5000,
          stock: 3,
          updatedAt: DateTime.now(),
        ),
      );
      await expectLater(
        database.ensureStoreScope('str-baru'),
        throwsA(isA<StoreScopeBlockedException>()),
      );
      expect((await database.listProducts()).single.id, 'produk-lama');
      expect(
        await database.ensureStoreScope(FirestoreSchema.defaultStoreId),
        isTrue,
      );
      expect((await database.listProducts()).single.id, 'produk-lama');
    });

    test('mode lokal tidak menghapus satu-satunya salinan toko lama', () async {
      await database.ensureStoreScope('str-A');
      await database.saveProduct(
        ProductsCompanion.insert(
          id: 'produk-a',
          name: 'Produk A',
          salePrice: 5000,
          stock: 3,
          updatedAt: DateTime.now(),
        ),
      );
      await expectLater(
        database.ensureStoreScope('str-B'),
        throwsA(
          isA<StoreScopeBlockedException>().having(
            (error) => error.message,
            'message',
            contains('hanya tersimpan'),
          ),
        ),
      );
      expect((await database.listProducts()).single.id, 'produk-a');
    });

    test('mode fully online (disableLocalCache) menolak fallback lokal saat offline', () async {
      final onlineRepo = FirebaseAuthRepository(
        gateway: gateway,
        localCache: localCache,
        disableLocalCache: true,
      );
      await onlineRepo.registerOwner(
        name: 'Pemilik Online',
        email: 'online@ryangunshop.id',
        password: 'password123',
        storeName: 'Toko Online',
      );
      expect(await localCache.getCurrentUser(), isNull);

      gateway.failNetworkOnFetch = true;
      await expectLater(
        onlineRepo.getCurrentUser(),
        throwsA(isA<AuthException>()),
      );
      await onlineRepo.logout();
      await expectLater(
        onlineRepo.login(
          email: 'online@ryangunshop.id',
          password: 'password123',
        ),
        throwsA(isA<AuthException>()),
      );
    });
  });
}
