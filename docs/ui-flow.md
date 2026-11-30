# Alur UI dan status implementasi RyanGunshop

Status: **30 November 2026**, branch `main` (pembaruan Fullstack Firebase & Optimasi Navigasi/UX). Dokumen ini mencerminkan implementasi penuh saat ini (Firebase Auth, Multi-Toko Firestore, Offline-First Native, Monitor 2.5D, serta transisi cepat). Pemilik fitur katalog/kasir: Blessly Victory Deo Silaban; shell, Beranda, dan laporan: Tariq. Pembagian kerja tetap mengikuti `TEAM.md`.

## Autentikasi dan Pengelolaan Peran (Owner & Kasir)

1. **Alur Startup & Auth Gate (Splash ➔ Login / Shell):**
   - `SplashScreen` menjalankan pemulihan autentikasi (`ensureAuthRestored()`) secara paralel dengan animasi pembuka (`1,45` detik saat pertama kali, `850 ms` bila sudah melewati onboarding), lalu crossfade `200 ms`.
   - Setelah Splash/Onboarding selesai, sistem memeriksa sesi di `AppSession`:
     - Jika **belum login**: diarahkan ke `/login` (`LoginScreen`). Rute utama `/utama` (`AppShell`) terlindungi guard auth.
     - Jika **sudah login**: diarahkan langsung ke `AppShell` (Dashboard sesuai peran).
   - Layar Login (`LoginScreen`) & Register (`RegisterScreen`): terhubung ke **Firebase Authentication** + Firestore `users/{uid}` melalui `FirebaseAuthRepository` saat `FIREBASE_ENABLED=true` (fallback `DriftAuthRepository` saat lokal/offline). Pemilihan peran **Pemilik Toko (Owner)** vs **Kasir** menentukan pembuatan toko otomatis vs pendaftaran akun kasir. Input mendukung navigasi & submit langsung dari keyboard (`onFieldSubmitted`).
2. **Penampung Kasir Tanpa Toko (`/kasir-menunggu`):**
   - Kasir yang baru mendaftar atau belum terhubung ke toko diarahkan ke `CashierPendingInvitationScreen`.
   - Menampilkan kartu undangan masuk dari Firestore `cashier_invitations` lengkap dengan nama toko, pengundang, serta tombol **Terima** atau **Tolak**.
   - Ketika kasir menerima undangan, `activeStoreId` pada `users/{uid}` dan `stores/{storeId}/members/{uid}` diperbarui sehingga seluruh data katalog, stok, transaksi, dan laporan kasir otomatis mengikuti toko Owner.
3. **Pengelolaan Kasir Toko oleh Owner (`/kelola-kasir`):**
   - Diakses melalui menu Pengaturan atau aksi Beranda Owner.
   - Tab **Kasir Aktif** (`CashierManagementScreen`) dan Tab **Undangan Menunggu** (batal undangan / lepas kasir tanpa menghapus akun).
   - FAB **Undang Kasir** membuka `InviteCashierSheet`: Owner memasukkan email lalu menekan **"Cek Email Kasir"** (atau aksi Search pada keyboard) yang memanggil `lookupInvitableCashier`. Tombol **"Kirim Undangan"** hanya aktif setelah email terverifikasi sebagai akun Kasir yang valid dan belum tergabung.
4. **Sesi, Multi-Toko & Akses Kontrol:**
   - Pada native, pergantian/login toko memanggil `AppDatabase.ensureStoreScope(activeStoreId)` agar cache SQLite antar toko tetap terisolasi.
   - Halaman pengelolaan kasir, monitor toko, dan aksi kelola produk dikunci hanya untuk Owner, dan dilindungi pula oleh `firebase/firestore.rules`.

## Navigasi Shell & Transisi Layar

- `AppShell` menggunakan `IndexedStack(key: AppShell.tabsKey)` dengan **lazy tab mounting** (tab Kasir, Produk, Pengaturan baru dimuat ketika pertama dikunjungi), `RepaintBoundary`, dan animasi fade ringan `140 ms`.
- Ketukan ulang pada tab yang sedang aktif memicu gulir halus ke atas (`PrimaryScrollController.animateTo(0)`) beserta umpan balik haptic ringan (`HapticFeedback.selectionClick`).
- State pencarian, kategori, dan posisi scroll pada `ProductCatalog` dipertahankan meskipun terjadi transaksi checkout baru; pembaruan data berlangsung senyap melalui `dataRevision` tanpa menyalakan spinner penuh jika daftar sudah tampil (*zero-flash refresh*).
- Seluruh rute dorong memakai `AppRouter.smoothRoute` (`190 ms` fade + subtle slide) dan `PageTransitionsTheme` pada `AppTheme`.

## Peran dan Beranda

Peran Pemilik/Kasir ditentukan dari autentikasi akun saat masuk/mendaftar.
Pemilih peran demo di Pengaturan telah dihapus; hak akses kelola produk dan
pengelolaan kasir kini dikunci ketat berdasarkan akun pengguna terdaftar.
Peran dibaca dari sesi bersama dan diperiksa ulang saat penyimpanan.

- **Kasir:** desain operasional asli dipertahankan: Hero **Omzet Hari Ini**,
  aksi laporan, empat bento Aksi Cepat (Pindai Barcode, Buka Kasir, Stok,
  Riwayat Nota), lalu nota terkini. Tidak menampilkan alat kelola pemilik.
- **Pemilik:** periode **Hari ini / 7 hari / 30 hari**, Hero **Penjualan Bersih**
  beserta jumlah nota/rata-rata, grafik harian, perhatian stok saat ini dan aksi
  kelola, produk terlaris, lalu nota periode. Periode memakai kalender lokal,
  termasuk hari ini; batas akhir eksklusif adalah awal besok. Nilai produk
  terlaris adalah penjualan kotor sebelum diskon nota, bukan laba.
- `mobile/lib/features/dashboard/view/dashboard_components.dart` menyediakan
  Hero, pod aksi, baris nota, dan `DashboardShortcutsSection` bersama. Pemakaian
  komponen bersama tidak menyamakan hierarki kedua peran.
- **Pintasan Menu** dipulihkan pada kedua Beranda: Katalog produk, Keranjang,
  Riwayat transaksi, Pengaturan, Statistik, Chatbot. Tujuan tetap memakai router
  dan pemeriksaan izin layar terkait.

## Monitor — alur UI rencana, fondasi lokal tersedia

Rencana kanonis: [Rencana Monitor](monitor-plan.md), disusun terpisah.
Tombol **Monitor** direncanakan hanya pada Beranda pemilik, menuju halaman baru;
kasir dan navigasi utama tetap. Peran lokal bukan batas keamanan.

1. **Setup awal:** pilih template Dinding, Dua baris, atau Dinding + tengah.
   Pilih produk secara massal dan konfirmasikan penempatan manual. Boleh lewati;
   produk tersisa berada di **Belum ditempatkan**, tidak diberi lokasi palsu.
2. **Pantau:** kanvas isometrik 2.5D ringan, pilih fixture untuk detail; pan/zoom
   tidak memindahkan fixture. Kandidat native `CustomPainter` + `InteractiveViewer`.
   Audit reuse `floor_plan` arsip; bukan pengaktifan panorama/data contoh lama.
3. **Detail:** bottom sheet ponsel atau panel samping tablet. Baca stok dan
   `lowStockThreshold` produk yang sudah ada. Peringatan ikon + teks menghitung
   jenis produk menipis/habis, bukan total unit campuran.
4. **Edit:** grid sederhana rak/kulkas/meja kasir; tambah, pindah, nama, rotasi
   90°, hapus. **Simpan** menerapkan draft, **Batal** membuang draft; keluar
   dengan perubahan belum disimpan memerlukan konfirmasi.
5. **Penempatan:** satu lokasi utama per produk lewat `fixtureId`. Pindah fixture
   tidak mengubah stok. Hapus rak melepas penempatan, bukan menghapus produknya.
   Persistensi layout dan migrasi masih usulan, bukan koleksi Firestore aktif.
6. **Jalur alternatif:** daftar aksesibel setara kanvas, reset zoom, reduced
   motion; lebar 360 dp/skala 1.3, target sentuh 48 dp. Sediakan state kosong,
   memuat, error/retry, offline; cache bukan jaminan stok cloud terbaru.

## Produk dan pemindaian

1. **Produk (`ProductCatalog`):** pencarian, kategori, urutan, dan filter stok
   membaca repository cloud-first native dengan cache/fallback SQLite.
   Judul halaman **Produk**; tag **Tersimpan di
   perangkat** sudah dihapus. Penghapusan tag bukan bukti unggah cloud.
2. Katalog memakai `CustomScrollView`/`SliverList.builder` untuk membangun baris
   grid secara lazy. Cakupan uji: dua kolom pada 360 dp, tiga pada 600 dp, lima
   pada 1024 dp, termasuk text scale 1.3. Tinggi kartu mengikuti konten alami,
   bukan aspect ratio tetap atau pemotongan teks untuk memaksa tinggi.
3. **Kelola produk:** pemilik dapat menambah, mengedit, menghapus, membuat kode
   internal, dan menghasilkan PDF label **Code128**. Validasi barcode/harga/stok
   tetap berlaku; kasir tidak mendapat kontrol kelola produk.
4. **`ProductScannerScreen`:** kamera native nyata melalui `mobile_scanner`,
   dengan pencarian/input manual saat izin ditolak atau kamera tidak tersedia.
   Hasil perlu konfirmasi sebelum masuk keranjang. Kamera dilepas selama
   checkout dan disiapkan ulang bila pengguna memindai lagi.

## Keranjang dan pembayaran

```text
Produk / kamera / input manual
  → hasil produk dan konfirmasi
  → keranjang: kuantitas, diskon, total
  → pembayaran tunai
  → SQLite: nota + baris barang + pengurangan stok
  → bukti transaksi lokal
```

Produk, stok, nota, dan draft keranjang tersimpan lewat SQLite/Drift pada native.
Penyimpanan transaksi tunai nyata bukan simulasi sesi. Status berhasil hanya
boleh muncul setelah penyimpanan berhasil. State memuat, kosong, error/retry,
dan offline harus tetap dapat dipakai. Data sintetis yang diimpor untuk
presentasi memakai UI biasa tanpa label contoh/sintetis/demo; asalnya dicatat
melalui ID/metadata internal, bukan penanda di layar.

QRIS belum terverifikasi sebagai pembayaran nyata. State `creating`,
`awaitingPayment`, `paid`, `expired`, `failed` adalah kontrak tampilan/simulasi,
bukan bukti pembayaran penyedia. Cetak struk thermal/Bluetooth fisik juga belum
terverifikasi. PDF label bukan bukti printer fisik bekerja.

## Laporan dan analitik

Laporan mengambil transaksi repository untuk **tanggal kalender lokal** yang
dipilih, bukan jendela 24 jam bergulir. Ekspor menghasilkan PDF dan berkas Excel
**`.xlsx` nyata**. Android membuka lembar berbagi; aplikasi penerima/pengguna
menentukan penyimpanan. Berkas **tidak dijamin otomatis masuk Downloads**.
Tidak ada laba historis karena nota belum menyimpan snapshot harga modal.

## IyanBoT, cloud, dan web

- IyanBoT/Groq memiliki tool baca dan penyusunan draft. Produk atau penjualan
  baru disimpan setelah konfirmasi pengguna; kelola produk tetap khusus
  pemilik, termasuk pemeriksaan ulang saat konfirmasi. Uji API langsung belum
  dijalankan ulang.
- Firebase Auth & Firestore aktif pada build `FIREBASE_ENABLED=true` untuk native
  maupun Web. Pada native, `SyncEngine` menguras outbox SQLite saat startup,
  perubahan sesi, dan tiap **15 detik** selama aplikasi berjalan; baca native
  memakai `CloudReadThrough` non-blocking (`scheduleRefresh`, cache server 15 detik,
  backoff 30 detik, timeout 8 detik lalu fallback SQLite) dengan isolasi data
  per `activeStoreId` melalui `AppDatabase.ensureStoreScope`.
- Pada **Web**, katalog dan transaksi memakai `FirestoreProductRepository` serta
  `FirestoreTransactionRepository` langsung terhadap Firestore per toko (`stores/{storeId}/...`)
  dilengkapi cache memori TTL **15 detik** yang langsung diinvalidasi saat terjadi
  perubahan produk/checkout.
- Full scan dibatasi 10.000 dokumen/koleksi; melampaui batas bukan impor parsial.
  Stok multi-device masih last-write-wins. Aturan keamanan berada di
  [firebase/firestore.rules](../../firebase/firestore.rules); detail skema & setup
  ada pada `firebase-setup.md` dan `firestore-schema.md`.
- QRIS nyata, cetak thermal, foto koreksi privat, model TFLite, dan rencana
  restok belum menjadi kemampuan produksi terverifikasi.

## Bukti validasi dan batasnya

Validasi terakhir yang dijalankan **30 November 2026**: `flutter analyze --no-pub`
bersih (0 issue), **305/305 `flutter test` lulus** (`app_shell_test.dart`,
`cloud_read_through_test.dart`, `auth_ui_test.dart`, `firebase_auth_repository_test.dart`,
`cashier_invitation_management_test.dart`, `catalog_grid_test.dart`, `dashboard_test.dart`,
`dashboard_period_test.dart`, `checkout_persistence_test.dart`, `report_export_test.dart`,
`chatbot_actions_test.dart`, serta suite Monitor/Scanner/Onboarding), serta build Web
dan Android debug APK dengan `--dart-define-from-file=../.env` sukses.

Uji langsung di perangkat Android fisik untuk alur penuh kamera, cetak fisik, live
Groq, serta deployment/uji emulator rules Firestore tetap perlu diverifikasi di lingkungan target.

Pemeriksaan kode dari `mobile/`:

```bash
flutter analyze --no-pub
flutter test --no-pub --reporter expanded
```

Acuan pengujian mencakup suite unit/widget pada `mobile/test/`; pengujian widget
bukan pengganti audit visual Android fisik penuh.
