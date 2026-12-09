import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../features/auth/model/cashier_invitation.dart';
import '../../features/auth/model/store_info.dart';
import '../../features/auth/model/store_member.dart';
import '../../features/auth/model/user_account.dart';
import '../config/server_clock.dart';
import '../session/user_role.dart';
import 'auth_repository.dart';
import 'in_memory_auth_repository.dart';

/// Identitas ringkas pengguna terautentikasi dari Firebase Auth.
class AuthIdentity {
  const AuthIdentity({
    required this.uid,
    required this.email,
    this.displayName,
  });

  final String uid;
  final String email;
  final String? displayName;
}

/// Abstraksi gateway ke layanan Firebase Auth dan Cloud Firestore.
abstract class FirebaseAuthGateway {
  AuthIdentity? get currentIdentity;

  Future<AuthIdentity> createUser({
    required String email,
    required String password,
    required String displayName,
  });

  Future<AuthIdentity> signIn({
    required String email,
    required String password,
  });

  Future<void> signOut();

  Future<void> deleteUserIfCurrent(String uid);

  Future<void> saveOwnerProfile({
    required UserAccount user,
    required StoreInfo store,
    required StoreMember ownerMember,
  });

  Future<void> saveUserProfile(UserAccount user);

  Future<UserAccount?> fetchUserProfile(String uid);

  Future<UserAccount?> findUserByEmail(String email);

  Future<StoreInfo?> fetchStore(String storeId);

  Future<void> createInvitation(CashierInvitation invitation);

  Future<List<CashierInvitation>> listStoreInvitations(String storeId);

  Future<List<CashierInvitation>> listCashierInvitations(String cashierEmail);

  Future<CashierInvitation?> fetchInvitation(String invitationId);

  Future<void> acceptInvitation({
    required CashierInvitation invitation,
    required UserAccount cashier,
    required DateTime respondedAt,
  });

  Future<void> updateInvitationStatus({
    required String invitationId,
    required InvitationStatus status,
    required DateTime respondedAt,
  });

  Future<List<StoreMember>> listStoreMembers(String storeId);

  Future<bool> hasActiveStoreMemberEmail(String storeId, String email);

  Future<void> removeStoreMember({
    required String storeId,
    required String memberUserId,
  });
}

/// Implementasi langsung [FirebaseAuthGateway] memakai SDK Firebase Auth dan Firestore.
class LiveFirebaseAuthGateway implements FirebaseAuthGateway {
  LiveFirebaseAuthGateway({
    FirebaseAuth? auth,
    FirebaseFirestore? firestore,
  }) : _auth = auth ?? FirebaseAuth.instance,
       _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseAuth _auth;
  final FirebaseFirestore _firestore;

  static const String _usersCollection = 'users';
  static const String _storesCollection = 'stores';
  static const String _membersCollection = 'members';
  static const String _invitationsCollection = 'cashier_invitations';

  @override
  AuthIdentity? get currentIdentity {
    final user = _auth.currentUser;
    if (user == null) return null;
    return AuthIdentity(
      uid: user.uid,
      email: (user.email ?? '').trim().toLowerCase(),
      displayName: user.displayName,
    );
  }

  @override
  Future<AuthIdentity> createUser({
    required String email,
    required String password,
    required String displayName,
  }) async {
    try {
      final credential = await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      final user = credential.user;
      if (user == null) {
        throw const AuthException('Gagal membuat akun di Firebase.');
      }
      if (displayName.isNotEmpty) {
        await user.updateDisplayName(displayName);
      }
      return AuthIdentity(
        uid: user.uid,
        email: (user.email ?? email).trim().toLowerCase(),
        displayName: displayName,
      );
    } on FirebaseAuthException catch (e) {
      throw AuthException(_mapFirebaseAuthError(e));
    }
  }

  @override
  Future<AuthIdentity> signIn({
    required String email,
    required String password,
  }) async {
    try {
      final credential = await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      final user = credential.user;
      if (user == null) {
        throw const AuthException('Gagal masuk ke Firebase.');
      }
      return AuthIdentity(
        uid: user.uid,
        email: (user.email ?? email).trim().toLowerCase(),
        displayName: user.displayName,
      );
    } on FirebaseAuthException catch (e) {
      throw AuthException(_mapFirebaseAuthError(e));
    }
  }

  @override
  Future<void> signOut() => _auth.signOut();

  @override
  Future<void> deleteUserIfCurrent(String uid) async {
    final current = _auth.currentUser;
    if (current != null && current.uid == uid) {
      try {
        await current.delete();
      } catch (_) {}
    }
  }

  @override
  Future<void> saveOwnerProfile({
    required UserAccount user,
    required StoreInfo store,
    required StoreMember ownerMember,
  }) async {
    try {
      final batch = _firestore.batch();
      batch.set(
        _firestore.collection(_storesCollection).doc(store.id),
        _storeToFirestore(store),
      );
      batch.set(
        _firestore
            .collection(_storesCollection)
            .doc(store.id)
            .collection(_membersCollection)
            .doc(user.id),
        _memberToFirestore(ownerMember),
      );
      batch.set(
        _firestore.collection(_usersCollection).doc(user.id),
        _userToFirestore(user),
        SetOptions(merge: true),
      );
      await batch.commit();
    } on FirebaseException catch (e) {
      throw AuthException(_mapFirestoreError(e));
    }
  }

  @override
  Future<void> saveUserProfile(UserAccount user) async {
    try {
      await _firestore
          .collection(_usersCollection)
          .doc(user.id)
          .set(_userToFirestore(user), SetOptions(merge: true));
    } on FirebaseException catch (e) {
      throw AuthException(_mapFirestoreError(e));
    }
  }

  @override
  Future<UserAccount?> fetchUserProfile(String uid) async {
    final doc = await _firestore.collection(_usersCollection).doc(uid).get();
    final data = doc.data();
    if (!doc.exists || data == null) return null;
    return _userFromFirestore(doc.id, data);
  }

  @override
  Future<UserAccount?> findUserByEmail(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    final snap = await _firestore
        .collection(_usersCollection)
        .where('email', isEqualTo: cleanEmail)
        .limit(1)
        .get();
    if (snap.docs.isEmpty) return null;
    final doc = snap.docs.first;
    return _userFromFirestore(doc.id, doc.data());
  }

  @override
  Future<StoreInfo?> fetchStore(String storeId) async {
    final doc = await _firestore
        .collection(_storesCollection)
        .doc(storeId)
        .get();
    final data = doc.data();
    if (!doc.exists || data == null) return null;
    return _storeFromFirestore(doc.id, data);
  }

  @override
  Future<void> createInvitation(CashierInvitation invitation) async {
    try {
      await _firestore
          .collection(_invitationsCollection)
          .doc(invitation.id)
          .set(_invitationToFirestore(invitation));
    } on FirebaseException catch (e) {
      throw AuthException(_mapFirestoreError(e));
    }
  }

  @override
  Future<List<CashierInvitation>> listStoreInvitations(String storeId) async {
    final snap = await _firestore
        .collection(_invitationsCollection)
        .where('storeId', isEqualTo: storeId)
        .get();
    final items = snap.docs
        .map((doc) => _invitationFromFirestore(doc.id, doc.data()))
        .toList();
    items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return items;
  }

  @override
  Future<List<CashierInvitation>> listCashierInvitations(
    String cashierEmail,
  ) async {
    final cleanEmail = cashierEmail.trim().toLowerCase();
    final snap = await _firestore
        .collection(_invitationsCollection)
        .where('cashierEmail', isEqualTo: cleanEmail)
        .get();
    final items = snap.docs
        .map((doc) => _invitationFromFirestore(doc.id, doc.data()))
        .toList();
    items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return items;
  }

  @override
  Future<CashierInvitation?> fetchInvitation(String invitationId) async {
    final doc = await _firestore
        .collection(_invitationsCollection)
        .doc(invitationId)
        .get();
    final data = doc.data();
    if (!doc.exists || data == null) return null;
    return _invitationFromFirestore(doc.id, data);
  }

  @override
  Future<void> acceptInvitation({
    required CashierInvitation invitation,
    required UserAccount cashier,
    required DateTime respondedAt,
  }) async {
    try {
      final batch = _firestore.batch();
      batch.update(
        _firestore.collection(_invitationsCollection).doc(invitation.id),
        {
          'status': InvitationStatus.accepted.name,
          'respondedAt': FieldValue.serverTimestamp(),
        },
      );
      batch.set(
        _firestore.collection(_usersCollection).doc(cashier.id),
        {'activeStoreId': invitation.storeId},
        SetOptions(merge: true),
      );
      final member = StoreMember(
        id: 'mem_${invitation.storeId}_${cashier.id}',
        storeId: invitation.storeId,
        userId: cashier.id,
        userName: cashier.name,
        userEmail: cashier.email.trim().toLowerCase(),
        role: 'cashier',
        joinedAt: respondedAt,
        isActive: true,
      );
      batch.set(
        _firestore
            .collection(_storesCollection)
            .doc(invitation.storeId)
            .collection(_membersCollection)
            .doc(cashier.id),
        _memberToFirestore(member),
      );
      await batch.commit();
    } on FirebaseException catch (e) {
      throw AuthException(_mapFirestoreError(e));
    }
  }

  @override
  Future<void> updateInvitationStatus({
    required String invitationId,
    required InvitationStatus status,
    required DateTime respondedAt,
  }) async {
    try {
      await _firestore
          .collection(_invitationsCollection)
          .doc(invitationId)
          .update({
            'status': status.name,
            'respondedAt': FieldValue.serverTimestamp(),
          });
    } on FirebaseException catch (e) {
      throw AuthException(_mapFirestoreError(e));
    }
  }

  @override
  Future<List<StoreMember>> listStoreMembers(String storeId) async {
    final snap = await _firestore
        .collection(_storesCollection)
        .doc(storeId)
        .collection(_membersCollection)
        .where('isActive', isEqualTo: true)
        .get();
    final members = snap.docs
        .map((doc) => _memberFromFirestore(doc.id, doc.data()))
        .where((member) => member.role == 'cashier')
        .toList();
    members.sort((a, b) => b.joinedAt.compareTo(a.joinedAt));
    return members;
  }

  @override
  Future<bool> hasActiveStoreMemberEmail(String storeId, String email) async {
    final cleanEmail = email.trim().toLowerCase();
    final snap = await _firestore
        .collection(_storesCollection)
        .doc(storeId)
        .collection(_membersCollection)
        .where('userEmail', isEqualTo: cleanEmail)
        .where('isActive', isEqualTo: true)
        .limit(1)
        .get();
    return snap.docs.isNotEmpty;
  }

  @override
  Future<void> removeStoreMember({
    required String storeId,
    required String memberUserId,
  }) async {
    try {
      final batch = _firestore.batch();
      batch.set(
        _firestore
            .collection(_storesCollection)
            .doc(storeId)
            .collection(_membersCollection)
            .doc(memberUserId),
        {'isActive': false},
        SetOptions(merge: true),
      );
      batch.set(
        _firestore.collection(_usersCollection).doc(memberUserId),
        {'activeStoreId': null},
        SetOptions(merge: true),
      );
      await batch.commit();
    } on FirebaseException catch (e) {
      throw AuthException(_mapFirestoreError(e));
    }
  }
}

/// Implementasi fullstack [AuthRepository] berbasis Firebase Authentication dan
/// Cloud Firestore (`users`, `stores`, `members`, `cashier_invitations`) dengan
/// fallback cache [LocalAuthStore] saat offline.
class FirebaseAuthRepository implements AuthRepository {
  FirebaseAuthRepository({
    FirebaseAuthGateway? gateway,
    LocalAuthStore? localCache,
    this.disableLocalCache = false,
    this.networkTimeout = const Duration(seconds: 8),
  }) : _gateway = gateway ?? LiveFirebaseAuthGateway(),
       _localStore = localCache ?? InMemoryAuthRepository();

  final FirebaseAuthGateway _gateway;
  final LocalAuthStore _localStore;
  final bool disableLocalCache;
  final Duration networkTimeout;

  @override
  Future<UserAccount> registerOwner({
    required String name,
    required String email,
    required String password,
    required String storeName,
    String? storeAddress,
  }) async {
    final cleanName = name.trim();
    final cleanEmail = email.trim().toLowerCase();
    final identity = await _gateway.createUser(
      email: cleanEmail,
      password: password,
      displayName: cleanName,
    );

    final now = ServerClock.now();
    final storeId = 'str-${now.millisecondsSinceEpoch}';
    final trimmedAddress = storeAddress?.trim();
    final store = StoreInfo(
      id: storeId,
      name: storeName.trim(),
      ownerId: identity.uid,
      address: (trimmedAddress == null || trimmedAddress.isEmpty)
          ? null
          : trimmedAddress,
      createdAt: now,
    );
    final user = UserAccount(
      id: identity.uid,
      name: cleanName,
      email: cleanEmail,
      role: UserRole.owner,
      activeStoreId: storeId,
      createdAt: now,
    );
    final ownerMember = StoreMember(
      id: 'mem_${storeId}_${identity.uid}',
      storeId: storeId,
      userId: identity.uid,
      userName: cleanName,
      userEmail: cleanEmail,
      role: 'owner',
      joinedAt: now,
      isActive: true,
    );

    try {
      await _gateway
          .saveOwnerProfile(user: user, store: store, ownerMember: ownerMember)
          .timeout(networkTimeout);
    } catch (error) {
      await _gateway.deleteUserIfCurrent(identity.uid);
      if (error is AuthException) rethrow;
      throw const AuthException(
        'Gagal menyimpan profil toko ke server. Periksa koneksi internet Anda.',
      );
    }

    if (!disableLocalCache) {
      await _localStore.cacheAuthenticatedSession(user, store: store);
    }
    return user;
  }

  @override
  Future<UserAccount> registerCashier({
    required String name,
    required String email,
    required String password,
  }) async {
    final cleanName = name.trim();
    final cleanEmail = email.trim().toLowerCase();
    final identity = await _gateway.createUser(
      email: cleanEmail,
      password: password,
      displayName: cleanName,
    );

    final cashier = UserAccount(
      id: identity.uid,
      name: cleanName,
      email: cleanEmail,
      role: UserRole.cashier,
      activeStoreId: null,
      createdAt: ServerClock.now(),
    );

    try {
      await _gateway.saveUserProfile(cashier).timeout(networkTimeout);
    } catch (error) {
      await _gateway.deleteUserIfCurrent(identity.uid);
      if (error is AuthException) rethrow;
      throw const AuthException(
        'Gagal menyimpan profil kasir ke server. Periksa koneksi internet Anda.',
      );
    }

    if (!disableLocalCache) {
      await _localStore.cacheAuthenticatedSession(cashier);
    }
    return cashier;
  }

  @override
  Future<UserAccount> login({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final identity = await _gateway.signIn(
      email: cleanEmail,
      password: password,
    );

    UserAccount? user;
    StoreInfo? store;

    try {
      user = await _gateway
          .fetchUserProfile(identity.uid)
          .timeout(networkTimeout);
      if (user == null) {
        final provisioned = await _provisionOwnerProfileAndStore(identity);
        user = provisioned.user;
        store = provisioned.store;
      } else if (user.isOwner && user.activeStoreId == null) {
        if (disableLocalCache) {
          final migrated = await _provisionOwnerProfileAndStore(identity);
          user = migrated.user;
          store = migrated.store;
        } else {
          // Migrasi otomatis bila akun Pemilik sebelumnya hanya memiliki toko lokal.
          final migrated = await _migrateLegacyLocalOwnerStore(user);
          user = migrated.user;
          store = migrated.store;
        }
      } else if (user.activeStoreId != null) {
        store = await _gateway
            .fetchStore(user.activeStoreId!)
            .timeout(networkTimeout);
      }
    } catch (error) {
      if (error is AuthException) rethrow;
      if (disableLocalCache) {
        await _gateway.signOut();
        throw const AuthException(
          'Koneksi internet diperlukan untuk masuk. Server tidak terjangkau.',
        );
      }
      final cachedUser = await _localStore.getCachedUserById(identity.uid);
      if (cachedUser != null) {
        user = cachedUser;
        if (cachedUser.activeStoreId != null) {
          store = await _localStore.getStore(cachedUser.activeStoreId!);
        }
      } else {
        throw const AuthException(
          'Berhasil masuk ke Firebase Auth, namun gagal memuat profil pengguna.',
        );
      }
    }

    if (!disableLocalCache) {
      await _localStore.cacheAuthenticatedSession(user, store: store);
    }
    return user;
  }

  @override
  Future<void> logout() async {
    await _gateway.signOut();
    if (!disableLocalCache) {
      await _localStore.logout();
    }
  }

  @override
  Future<UserAccount?> getCurrentUser() async {
    final identity = _gateway.currentIdentity;
    if (identity == null) {
      if (!disableLocalCache) {
        await _localStore.logout();
      }
      return null;
    }

    try {
      var user = await _gateway
          .fetchUserProfile(identity.uid)
          .timeout(networkTimeout);
      if (user != null) {
        StoreInfo? store;
        if (user.isOwner && user.activeStoreId == null) {
          if (disableLocalCache) {
            final migrated = await _provisionOwnerProfileAndStore(identity);
            user = migrated.user;
            store = migrated.store;
          } else {
            final migrated = await _migrateLegacyLocalOwnerStore(user);
            user = migrated.user;
            store = migrated.store;
          }
        } else if (user.activeStoreId != null) {
          store = await _gateway
              .fetchStore(user.activeStoreId!)
              .timeout(networkTimeout);
        }
        if (!disableLocalCache) {
          await _localStore.cacheAuthenticatedSession(user, store: store);
        }
        return user;
      }
      if (disableLocalCache) return null;
    } catch (_) {
      if (disableLocalCache) {
        throw const AuthException(
          'Koneksi internet diperlukan. Gagal terhubung ke server.',
        );
      }
      // Fallback ke cache SQLite lokal bila perangkat sedang offline.
    }

    return _localStore.getCachedUserById(identity.uid);
  }

  @override
  Future<StoreInfo?> getStore(String storeId) async {
    try {
      final store = await _gateway.fetchStore(storeId).timeout(networkTimeout);
      if (store != null || disableLocalCache) return store;
    } catch (_) {
      if (disableLocalCache) rethrow;
    }
    return _localStore.getStore(storeId);
  }

  @override
  Future<UserAccount> lookupInvitableCashier({
    required String storeId,
    required String cashierEmail,
  }) async {
    final cleanEmail = cashierEmail.trim().toLowerCase();
    final store = await getStore(storeId);
    if (store == null) {
      throw const AuthException('Toko tidak ditemukan.');
    }

    final targetUser = await _gateway
        .findUserByEmail(cleanEmail)
        .timeout(networkTimeout);
    if (targetUser == null) {
      throw const AuthException(
        'Akun kasir dengan email tersebut tidak ditemukan.',
      );
    }
    if (targetUser.isOwner) {
      throw const AuthException(
        'Tidak dapat mengundang akun Pemilik sebagai kasir.',
      );
    }

    final alreadyMember = await _gateway
        .hasActiveStoreMemberEmail(storeId, cleanEmail)
        .timeout(networkTimeout);
    if (alreadyMember) {
      throw const AuthException(
        'Kasir sudah menjadi anggota aktif di toko ini.',
      );
    }

    final storeInvitations = await _gateway
        .listStoreInvitations(storeId)
        .timeout(networkTimeout);
    final hasPending = storeInvitations.any(
      (inv) => inv.isPending && inv.cashierEmail.toLowerCase() == cleanEmail,
    );
    if (hasPending) {
      throw const AuthException(
        'Undangan aktif untuk kasir ini sudah dikirimkan.',
      );
    }

    return targetUser;
  }

  @override
  Future<CashierInvitation> createInvitation({
    required String storeId,
    required String cashierEmail,
  }) async {
    final cleanEmail = cashierEmail.trim().toLowerCase();
    await lookupInvitableCashier(storeId: storeId, cashierEmail: cleanEmail);
    final store = (await getStore(storeId))!;
    final owner = await _gateway
        .fetchUserProfile(store.ownerId)
        .timeout(networkTimeout);

    final now = ServerClock.now();
    final invitation = CashierInvitation(
      id: 'inv-${now.millisecondsSinceEpoch}',
      storeId: storeId,
      storeName: store.name,
      ownerId: store.ownerId,
      ownerEmail: owner?.email ?? _gateway.currentIdentity?.email ?? '',
      cashierEmail: cleanEmail,
      status: InvitationStatus.pending,
      createdAt: now,
    );

    await _gateway.createInvitation(invitation).timeout(networkTimeout);
    return invitation;
  }

  @override
  Future<List<CashierInvitation>> listStoreInvitations(String storeId) =>
      _gateway.listStoreInvitations(storeId).timeout(networkTimeout);

  @override
  Future<List<CashierInvitation>> listCashierInvitations(String cashierEmail) =>
      _gateway.listCashierInvitations(cashierEmail).timeout(networkTimeout);

  @override
  Future<void> acceptInvitation({
    required String invitationId,
    required String cashierId,
  }) async {
    final invitation = await _gateway
        .fetchInvitation(invitationId)
        .timeout(networkTimeout);
    if (invitation == null) {
      throw const AuthException('Undangan tidak ditemukan.');
    }
    if (!invitation.isPending) {
      throw const AuthException('Undangan sudah tidak berlaku.');
    }

    final cashier = await _gateway
        .fetchUserProfile(cashierId)
        .timeout(networkTimeout);
    if (cashier == null) {
      throw const AuthException('Profil kasir tidak ditemukan.');
    }

    final now = ServerClock.now();
    await _gateway
        .acceptInvitation(
          invitation: invitation,
          cashier: cashier,
          respondedAt: now,
        )
        .timeout(networkTimeout);

    if (!disableLocalCache) {
      final store = await getStore(invitation.storeId);
      await _localStore.cacheAuthenticatedSession(
        cashier.copyWith(activeStoreId: invitation.storeId),
        store: store,
      );
    }
  }

  @override
  Future<void> rejectInvitation(String invitationId) => _gateway
      .updateInvitationStatus(
        invitationId: invitationId,
        status: InvitationStatus.rejected,
        respondedAt: ServerClock.now(),
      )
      .timeout(networkTimeout);

  @override
  Future<void> cancelInvitation(String invitationId) => _gateway
      .updateInvitationStatus(
        invitationId: invitationId,
        status: InvitationStatus.cancelled,
        respondedAt: ServerClock.now(),
      )
      .timeout(networkTimeout);

  @override
  Future<List<StoreMember>> listStoreMembers(String storeId) =>
      _gateway.listStoreMembers(storeId).timeout(networkTimeout);

  @override
  Future<void> removeStoreMember({
    required String storeId,
    required String memberUserId,
  }) => _gateway
      .removeStoreMember(storeId: storeId, memberUserId: memberUserId)
      .timeout(networkTimeout);

  Future<({UserAccount user, StoreInfo store})> _provisionOwnerProfileAndStore(
    AuthIdentity identity,
  ) async {
    final now = ServerClock.now();
    final fallbackName = (identity.displayName?.trim().isNotEmpty ?? false)
        ? identity.displayName!.trim()
        : identity.email.split('@').first;
    final storeId = 'str-${identity.uid}';
    final store = StoreInfo(
      id: storeId,
      name: 'Toko $fallbackName',
      ownerId: identity.uid,
      createdAt: now,
    );
    final user = UserAccount(
      id: identity.uid,
      name: fallbackName,
      email: identity.email,
      role: UserRole.owner,
      activeStoreId: storeId,
      createdAt: now,
    );
    final ownerMember = StoreMember(
      id: 'mem_${storeId}_${identity.uid}',
      storeId: storeId,
      userId: identity.uid,
      userName: fallbackName,
      userEmail: identity.email,
      role: 'owner',
      joinedAt: now,
      isActive: true,
    );
    await _gateway
        .saveOwnerProfile(user: user, store: store, ownerMember: ownerMember)
        .timeout(networkTimeout);
    return (user: user, store: store);
  }

  Future<({UserAccount user, StoreInfo store})> _migrateLegacyLocalOwnerStore(
    UserAccount ownerUser,
  ) async {
    final localCached = await _localStore.getCachedUserById(ownerUser.id);
    StoreInfo? existingStore;
    if (localCached?.activeStoreId != null) {
      existingStore = await _localStore.getStore(localCached!.activeStoreId!);
    }
    existingStore ??= await _localStore.getStoreByOwnerId(ownerUser.id);

    final storeId = existingStore?.id ?? 'str-${ownerUser.id}';
    final store = existingStore ??
        StoreInfo(
          id: storeId,
          name: 'Toko ${ownerUser.name}',
          ownerId: ownerUser.id,
          createdAt: ownerUser.createdAt,
        );
    final updatedUser = ownerUser.copyWith(activeStoreId: store.id);
    final ownerMember = StoreMember(
      id: 'mem_${store.id}_${ownerUser.id}',
      storeId: store.id,
      userId: ownerUser.id,
      userName: ownerUser.name,
      userEmail: ownerUser.email.trim().toLowerCase(),
      role: 'owner',
      joinedAt: ownerUser.createdAt,
      isActive: true,
    );
    await _gateway
        .saveOwnerProfile(
          user: updatedUser,
          store: store,
          ownerMember: ownerMember,
        )
        .timeout(networkTimeout);
    return (user: updatedUser, store: store);
  }
}

String _mapFirebaseAuthError(FirebaseAuthException e) {
  switch (e.code) {
    case 'email-already-in-use':
      return 'Email sudah terdaftar.';
    case 'invalid-email':
      return 'Format email tidak valid.';
    case 'weak-password':
      return 'Password terlalu lemah (minimal 6 karakter).';
    case 'user-not-found':
    case 'wrong-password':
    case 'invalid-credential':
    case 'INVALID_LOGIN_CREDENTIALS':
      return 'Email atau password salah.';
    case 'user-disabled':
      return 'Akun ini telah dinonaktifkan.';
    case 'too-many-requests':
      return 'Terlalu banyak percobaan. Silakan coba lagi nanti.';
    case 'network-request-failed':
      return 'Koneksi internet bermasalah. Periksa jaringan Anda.';
    case 'operation-not-allowed':
      return 'Login Email/Password belum diaktifkan di Firebase Console.';
    default:
      return 'Autentikasi gagal (${e.code}).';
  }
}

String _mapFirestoreError(FirebaseException e) {
  switch (e.code) {
    case 'permission-denied':
      return 'Izin akses Firestore ditolak. Periksa aturan keamanan Firebase.';
    case 'unavailable':
    case 'deadline-exceeded':
      return 'Server Firebase tidak terjangkau. Periksa koneksi internet Anda.';
    default:
      return 'Terjadi kesalahan sinkronisasi profil (${e.code}).';
  }
}

Map<String, Object?> _userToFirestore(UserAccount user) => {
  'id': user.id,
  'name': user.name,
  'email': user.email.trim().toLowerCase(),
  'role': user.role.name,
  'activeStoreId': user.activeStoreId,
  'createdAt': FieldValue.serverTimestamp(),
};

UserAccount _userFromFirestore(String id, Map<String, dynamic> data) =>
    UserAccount(
      id: id,
      name: (data['name'] as String?) ?? '',
      email: (data['email'] as String?) ?? '',
      role: (data['role'] as String?) == 'cashier'
          ? UserRole.cashier
          : UserRole.owner,
      activeStoreId: data['activeStoreId'] as String?,
      createdAt: _parseDateTime(data['createdAt']),
    );

Map<String, Object?> _storeToFirestore(StoreInfo store) => {
  'id': store.id,
  'name': store.name,
  'ownerId': store.ownerId,
  'address': store.address,
  'createdAt': FieldValue.serverTimestamp(),
};

StoreInfo _storeFromFirestore(String id, Map<String, dynamic> data) =>
    StoreInfo(
      id: id,
      name: (data['name'] as String?) ?? 'Toko',
      ownerId: (data['ownerId'] as String?) ?? '',
      address: data['address'] as String?,
      createdAt: _parseDateTime(data['createdAt']),
    );

Map<String, Object?> _memberToFirestore(StoreMember member) => {
  'id': member.id,
  'storeId': member.storeId,
  'userId': member.userId,
  'userName': member.userName,
  'userEmail': member.userEmail.trim().toLowerCase(),
  'role': member.role,
  'joinedAt': FieldValue.serverTimestamp(),
  'isActive': member.isActive,
};

StoreMember _memberFromFirestore(String id, Map<String, dynamic> data) =>
    StoreMember(
      id: (data['id'] as String?) ?? id,
      storeId: (data['storeId'] as String?) ?? '',
      userId: (data['userId'] as String?) ?? id,
      userName: (data['userName'] as String?) ?? '',
      userEmail: (data['userEmail'] as String?) ?? '',
      role: (data['role'] as String?) ?? 'cashier',
      joinedAt: _parseDateTime(data['joinedAt']),
      isActive: (data['isActive'] as bool?) ?? true,
    );

Map<String, Object?> _invitationToFirestore(CashierInvitation inv) => {
  'id': inv.id,
  'storeId': inv.storeId,
  'storeName': inv.storeName,
  'ownerId': inv.ownerId,
  'ownerEmail': inv.ownerEmail.trim().toLowerCase(),
  'cashierEmail': inv.cashierEmail.trim().toLowerCase(),
  'status': inv.status.name,
  'createdAt': FieldValue.serverTimestamp(),
  'respondedAt': inv.respondedAt == null ? null : FieldValue.serverTimestamp(),
};

CashierInvitation _invitationFromFirestore(
  String id,
  Map<String, dynamic> data,
) => CashierInvitation(
  id: id,
  storeId: (data['storeId'] as String?) ?? '',
  storeName: (data['storeName'] as String?) ?? '',
  ownerId: (data['ownerId'] as String?) ?? '',
  ownerEmail: (data['ownerEmail'] as String?) ?? '',
  cashierEmail: (data['cashierEmail'] as String?) ?? '',
  status: InvitationStatus.fromString((data['status'] as String?) ?? 'pending'),
  createdAt: _parseDateTime(data['createdAt']),
  respondedAt: data['respondedAt'] == null
      ? null
      : _parseDateTime(data['respondedAt']),
);

DateTime _parseDateTime(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is String && value.isNotEmpty) {
    return DateTime.tryParse(value) ?? ServerClock.now();
  }
  if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
  return ServerClock.now();
}
