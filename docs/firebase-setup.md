# Firebase Auth, Firestore & Sinkronisasi RyanGunshop

Status: **30 November 2026**, branch `main` (pembaruan Fullstack Firebase Auth,
Multi-Toko, dan SWR Non-Blocking). Aplikasi kini beroperasi **fullstack** saat
`FIREBASE_ENABLED=true`:
- **Autentikasi & Multi-Toko (`FirebaseAuthRepository`):** Registrasi dan Login
  Pemilik/Kasir menggunakan Firebase Authentication dan menyimpan profil pengguna,
  toko, keanggotaan, serta undangan kasir di Cloud Firestore. Fallback ke
  `DriftAuthRepository` tersedia bila integrasi Firebase dimatikan.
- **Native:** SQLite/Drift (skema v8) diisolasi per toko melalui
  `AppDatabase.ensureStoreScope(activeStoreId)`. Penulisan POS tetap lokal +
  outbox agar tahan offline; pembacaan cloud melalui `CloudReadThrough` berjalan
  **non-blocking** (`scheduleRefresh()`, mode SWR) sehingga pergantian halaman
  tetap instan.
- **Web:** menggunakan `FirestoreProductRepository` dan
  `FirestoreTransactionRepository` langsung terhadap Firestore per `activeStoreId`,
  dengan cache in-memory TTL **15 detik** per toko yang otomatis diinvalidasi
  saat penulisan/checkout.

**Keamanan (`firebase/firestore.rules`):** akses baca/tulis publik telah ditutup di
sumber aturan repositori — mewajibkan `request.auth != null`, kecocokan peran, dan
keanggotaan toko aktif. Pastikan rules dan `firebase/firestore.indexes.json`
selalu terdeploy di konsol Firebase proyek aktif.

## Konfigurasi build saat ini

Konfigurasi berasal dari `.env` privat melalui `--dart-define-from-file`.
Dokumentasi ini tidak membaca atau menyalin `.env`, konfigurasi Google, maupun
kredensial. Nama flag berasal dari `mobile/lib/core/config/firebase_bootstrap.dart`:

| Flag | Peran |
|---|---|
| `FIREBASE_ENABLED` | Sakelar utama autentikasi & Firestore; bawaan `false` |
| `FIREBASE_STORE_SYNC_ENABLED` | Sakelar sinkronisasi data toko; otomatis mengikuti `FIREBASE_ENABLED` kecuali disetel `'false'` |
| `FIREBASE_STORE_ID` | ID toko cadangan saat offline/anonim lokal; bawaan `toko-utama` (pada akun login dipakai `activeStoreId` toko akun) |
| `FIREBASE_API_KEY` | Konfigurasi SDK Web/Native |
| `FIREBASE_PROJECT_ID` | ID proyek Firebase |
| `FIREBASE_APP_ID` | ID aplikasi |
| `FIREBASE_MESSAGING_SENDER_ID` | Konfigurasi pengirim |
| `FIREBASE_STORAGE_BUCKET` | Konfigurasi bucket |
| `FIREBASE_AUTH_DOMAIN` | Domain auth untuk Web (`flutter build web`) |
| `FIREBASE_MEASUREMENT_ID` | ID pengukuran opsional Web |
| `FIREBASE_IOS_BUNDLE_ID` | Bundle ID iOS opsional |

Bootstrap juga menerima konfigurasi platform native (`google-services.json` /
`GoogleService-Info.plist`) bila opsi eksplisit belum diisi lengkap.

Dari `mobile/`, build & jalankan dengan konfigurasi privat:

```bash
flutter run --dart-define-from-file=../.env
flutter build web --no-pub --dart-define-from-file=../.env
flutter build apk --debug --dart-define-from-file=../.env
```

`--dart-define` bukan tempat menyimpan rahasia dengan aman. Nilai dapat ikut masuk
APK. Jangan memasukkan service account, private key, atau kunci server ke aplikasi
klien maupun Git. API key Firebase tidak menggantikan autentikasi dan aturan
keamanan. Kunci Groq di aplikasi klien juga tidak boleh dianggap rahasia aman;
penggunaan produksi memerlukan rancangan perlindungan tersendiri.

## Alur integrasi saat ini

Acuan: `mobile/lib/app/app.dart`, `mobile/lib/core/data/firebase_auth_repository.dart`,
`mobile/lib/core/data/firestore_product_repository.dart`,
`mobile/lib/core/data/firestore_transaction_repository.dart`, dan
`mobile/lib/core/data/sync/`.

1. Ketika `FIREBASE_ENABLED=true` dan `FirebaseBootstrap.isReady`, aplikasi
   memakai `FirebaseAuthRepository` serta menyinkronkan target toko berdasarkan
   `activeStoreId` pengguna yang sedang masuk (Pemilik atau Kasir terundang).
2. Pada native dengan SQLite/Drift, pergantian atau login akun memanggil
   `AppDatabase.ensureStoreScope(activeStoreId)` sehingga cache produk, nota,
   draft, outbox, dan layout tidak bercampur antartoko.
3. Bila `storeSyncEnabled` aktif dan pengguna memiliki `activeStoreId`, aplikasi
   membuat `SyncEngine` + `FirestoreSyncTarget` dan menguras outbox saat startup,
   perubahan sesi, dan timer tiap **15 detik** selama aplikasi aktif (bukan
   background service Android).
4. Target menulis ke `stores/{storeId}/products/{productId}`,
   `stores/{storeId}/transactions/{transactionId}`, dan
   `stores/{storeId}/layouts/main`. Hapus produk mengirim tombstone `deletedAt`.
5. `CloudReadThrough` memakai `Source.server`, reuse hasil **15 detik**, backoff
   **30 detik**, timeout **8 detik**. Pada sesi aplikasi (`app.dart`), pembacaan
   menggunakan `scheduleRefresh()` (*non-blocking SWR*) agar antarmuka langsung
   merender cache lokal tanpa menunggu server.
6. Pada **Web**, `FirestoreProductRepository` dan `FirestoreTransactionRepository`
   membaca dan menulis langsung ke Firestore per `activeStoreId`, didukung
   in-memory cache TTL **15 detik** serta invalidasi otomatis lewat
   `onInvalidateRemoteCaches` dan checkout.
7. Pembacaan penuh memakai halaman 500 dengan batas **10.000 dokumen per koleksi**;
   stok lintas perangkat masih **last-write-wins**.

## Autentikasi, Peran & Keamanan Rules

Pemilihan peran demo di Pengaturan telah dihapus. Peran (`owner` / `cashier`)
berasal dari profil pengguna terdaftar di Firebase Authentication + Firestore
`users/{uid}`, dan divalidasi bersama keanggotaan `stores/{storeId}/members/{uid}`
serta undangan `cashier_invitations/{invitationId}` oleh `firebase/firestore.rules`.

Saat Pemilik mengundang kasir lewat `InviteCashierSheet`, sistem memanggil
`lookupInvitableCashier` untuk memastikan email terdaftar sebagai akun Kasir yang
valid sebelum undangan dibuat. Ketika Kasir menerima undangan, `activeStoreId`
disetel ke toko Pemilik sehingga kasir langsung berbagi katalog, stok, transaksi,
dan data Monitor toko tersebut.

## Menonaktifkan integrasi

Build ulang dengan `FIREBASE_ENABLED=false` (atau matikan `FIREBASE_STORE_SYNC_ENABLED=false`
jika hanya ingin menonaktifkan sinkronisasi toko saat pengujian lokal):

```bash
flutter run --dart-define-from-file=../.env --dart-define=FIREBASE_ENABLED=false
```

Saat `FIREBASE_ENABLED=false`, aplikasi memakai `DriftAuthRepository` dan SQLite
lokal sepenuhnya tanpa koneksi Firebase.

## Monitor — sinkronisasi layout

[Monitor](monitor-plan.md) menggunakan tabel lokal `monitor_layouts` (skema v8) dan
menargetkan dokumen Firestore `stores/{storeId}/layouts/main` (`{layout, token}`)
berdasarkan `activeStoreId` pengguna melalui `MonitorSync`.

## Bukti validasi terakhir dan riwayat

**30 November 2026:** `flutter analyze --no-pub` bersih (**0 issue**), **305/305
`flutter test` lulus** (`cloud_read_through_test.dart`, `firebase_auth_repository_test.dart`,
`cashier_invitation_management_test.dart`, `auth_ui_test.dart`, `app_shell_test.dart`,
dll.), serta build Web dan Android debug APK (`--dart-define-from-file=../.env`)
berhasil diselesaikan. Deployment rules & uji skenario multi-perangkat live di
perangkat fisik tetap perlu diverifikasi di konsol/perangkat target.

**Riwayat sebelumnya:** tahap 19–23 November 2026 mencakup verifikasi impor awal 90
dokumen `stores/toko-utama`, peningkatan kanvas 2.5D Monitor, serta 268–289 test lulus.
