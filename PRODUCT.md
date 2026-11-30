# RyanGunshop — Konteks Produk

Status berjalan: **30 November 2026**, branch `main` (basis integrasi `162d3da` + pembaruan Fullstack Firebase & Optimasi Navigasi/UX).

## Produk dan pengguna

RyanGunshop adalah aplikasi kasir dan pengelolaan warung berbasis Flutter/Dart
untuk Android 8.0 ke atas (API 26) serta build Web terhubung Firebase.
Pada mode fullstack (`FIREBASE_ENABLED=true`):
- **Autentikasi & Multi-Toko:** akun Pemilik (Owner) dan Kasir dikelola lewat
  **Firebase Authentication** + Cloud Firestore (`users`, `stores`, `members`,
  `cashier_invitations`), dengan fallback lokal SQLite/Drift saat `FIREBASE_ENABLED=false`.
- **Native:** pembacaan memakai `CloudReadThrough` non-blocking (SWR) dan outbox
  ke Firestore per `activeStoreId`, dengan SQLite/Drift skema v8 terisolasi per toko
  melalui `AppDatabase.ensureStoreScope` agar transaksi tetap berjalan saat offline.
- **Web:** menggunakan `FirestoreProductRepository` dan `FirestoreTransactionRepository`
  secara langsung terhadap Firestore per toko (dengan cache TTL 15 detik per sesi).

- **Pemilik (Owner):** mendaftar beserta data toko, mengelola produk, stok,
  barcode/label, undangan & anggota kasir, monitor 2.5D, laporan, serta analitik.
- **Kasir:** mendaftar sebagai akun kasir, menerima undangan Owner untuk terhubung
  ke toko (data toko otomatis mengikuti Owner), mencari/memindai produk, mengatur
  keranjang, menerima tunai, dan melihat riwayat nota.

Pemilih peran demo di Pengaturan sudah dihapus; seluruh kontrol akses mengikuti
peran akun terautentikasi dan diverifikasi ulang oleh UI maupun `firebase/firestore.rules`.
Denah dan panorama 360 tetap disimpan sebagai arsip fitur, bukan pengalaman utama POS.

## Pengalaman inti saat ini

1. **Pembuka, orientasi, dan navigasi.** `SplashScreen` memakai signature motion
   1,45 detik pada pembukaan pertama atau **850 ms** setelah onboarding dilihat
   (paralel dengan pemulihan sesi `ensureAuthRestored()`), `crossfadeDuration` **200 ms**,
   transisi rute dorong mulus `AppRouter.smoothRoute` (**190 ms**), dukungan
   `disableAnimations`, onboarding tiga halaman, serta `AppShell` dengan *lazy tab
   mounting*, preservasi posisi/pencarian katalog lintas transaksi, haptic ringan,
   dan scroll-to-top saat tab aktif ditekan ulang.
2. **Beranda kasir.** Hero Omzet harian asli, laporan harian, empat bento
   Pindai Barcode/Buka Kasir/Stok/Riwayat Nota, dan transaksi terbaru.
3. **Beranda pemilik.** Penjualan Bersih, jumlah nota, rata-rata, grafik harian kurva halus (*Smooth Area Line Chart* bergradien violet interaktif dengan scrubbing tanggal dan kurva adaptif), Status Stok, **Bento Aksi Kelola** (kartu unggulan Monitor Toko 3D isometrik + 4 action pods), produk terlaris, nota periode.
   Periode Hari ini/7 hari/30 hari membaca repository nyata; hari kosong bernilai
   nol. Penjualan produk terlaris berlabel kotor sebelum diskon nota, bukan laba.
4. **Komponen bersama.** Kedua Beranda memakai Hero, pod aksi, dan baris nota
   bersama tanpa menyamakan tugas tiap peran. Pintasan Menu tersedia pada
   keduanya: Katalog produk, Keranjang, Riwayat transaksi, Pengaturan,
   Statistik, dan Chatbot. Izin tetap mengikuti layar tujuan.
5. **Produk.** Judul halaman `Produk`; pencarian, kategori, urutan, stok menipis,
   detail, dan formulir pemilik. Grid lazy mengikuti lebar tersedia: dua kolom
   pada 360 dp, tiga pada 600 dp, lima pada 1024 dp, termasuk text scale 1.3.
   Badge lokal di judul dihapus, bukan berarti sinkronisasi cloud sudah berhasil.
6. **Barcode.** Kamera nyata melalui `mobile_scanner`, senter, izin/error,
   pencarian manual, dan alur barcode asing. Pemilik dapat membuat kode internal
   RG dan label Code128; kode itu bukan EAN/GS1 resmi. Barcode kemasan yang ada
   tidak diganti. Label A4 berisi 16 label per halaman, cetak ukuran aktual 100%.
7. **Kasir dan pembayaran.** Kuantitas, diskon, total, nominal tunai cepat,
   uang pas, dan kembalian. Checkout menyimpan nota beserta snapshot item dan
   mengurangi stok dalam transaksi SQLite. QRIS tetap jalur simulasi;
   pembayaran QRIS nyata belum terverifikasi.
8. **Laporan dan statistik.** Laporan harian PDF dan XLSX dari transaksi repository,
   dibagikan lewat Android (bukan auto-save ke Downloads). Layar **Statistik** berbasis
   **Bento Grid Asimetris**: Hero nilai aset inventaris toko dan omzet, 2-up kesehatan
   stok & efisiensi margin laba, komposisi kategori produk, tren, dan daftar restok.
   Tidak mengklaim laba historis transaksi lama karena harga modal belum disnapshot.
9. **IyanBoT.** Integrasi Groq memakai tool baca serta draft transaksi/produk.
   LLM tidak langsung menulis: pengguna harus mengonfirmasi draft sebelum
   repository menyimpan. Draft produk hanya untuk pemilik. Uji API langsung
   belum terverifikasi; kelanjutan pengujian dijeda atas permintaan pengguna.

## Monitor — UI lokal dan penempatan tersedia, cloud belum diverifikasi

Rujukan kanonis: [docs/monitor-plan.md](docs/monitor-plan.md).
Tiga template, editor drag/grid, kanvas isometrik, penempatan massal, detail
rak dan alert stok repository tersedia. Penyimpanan lokal SQLite 6→7 atomik
bersama proyeksi lokasi produk, tanpa mengubah stok/harga. Jalur outbox/cloud
layout+lokasi bertoken ditulis; operasi live dan visual perangkat belum diuji.
Detail status/batas mengikuti rencana kanonis.

- **Masuk:** tombol pada Beranda pemilik membuka halaman baru, bukan tab baru.
  Navigasi yang ada tetap; tanpa login baru. Tampilan isometrik 2.5D ringan dari
  atas memakai Flutter native, tanpa engine atau dependensi baru.
- **Penyiapan dua langkah:** pilih template, lalu tempatkan produk. Tiga template:
  rak sepanjang dinding, dua baris rak, serta rak dinding + tengah. Penempatan
  massal memakai filter dan konfirmasi manual; produk tanpa lokasi boleh ditunda.
- **Data:** satu fixture utama per produk memakai `fixtureId`, `locationLabel`,
  dan ambang stok yang sudah ada. Stok dibaca dari repository, tanpa salinan
  hitungan. Belum mendukung kuantitas fisik per lokasi atau deteksi otomatis.
- **Pantau dan Edit:** mode terpisah. Editor sederhana memakai snap ke grid;
  tambah, beri nama, pindah, putar 90°, atau hapus rak, kulkas, dan meja kasir.
  Simpan/Batal berlaku pada draft; keluar dengan perubahan belum disimpan perlu
  konfirmasi. Menghapus fixture melepas penempatan, bukan menghapus produk;
  memindahkan fixture tidak mengubah stok.
- **Interaksi:** bottom sheet pada ponsel, panel samping pada tablet; target
  minimal 48 dp, lebar 360 dp dan text scale 1.3, state kosong/memuat/error/offline.
- **Arsip:** kode `floor_plan` hanya kandidat penggunaan ulang setelah audit,
  bukan mengaktifkan kembali layar data contoh. Usulan pembagian tugas ada di
  `TEAM.md`; belum menetapkan kepemilikan permanen.

## Cloud, fullstack, dan batas keamanan

Firebase aktif pada native maupun Web lewat `FIREBASE_ENABLED` dan konfigurasi
build `.env` (`--dart-define-from-file=../.env`):
- **Autentikasi & Multi-Toko:** `FirebaseAuthRepository` menghubungkan akun
  Pemilik dan Kasir ke Firebase Authentication serta koleksi Firestore `users/{uid}`,
  `stores/{storeId}`, `stores/{storeId}/members/{uid}`, dan `cashier_invitations`.
  Setiap akun mengakses `storeId` toko masing-masing (kasir mengikuti toko Owner
  pengundang), dengan fallback `DriftAuthRepository` ketika Firebase dimatikan.
- **Native Offline-First & SWR:** `CloudReadThrough` berjalan non-blocking (*Stale-While-Revalidate*)
  saat `nonBlockingCloudRead: true`, cache hasil server **15 detik**, backoff
  **30 detik**, timeout **8 detik** dengan fallback SQLite/Drift skema v8 yang
  diisolasi per toko melalui `AppDatabase.ensureStoreScope`. Outbox SQLite dikuras
  saat startup, perubahan sesi, dan timer **15 detik** selama aplikasi aktif.
- **Web Fullstack:** memakai `FirestoreProductRepository` dan
  `FirestoreTransactionRepository` langsung terhadap Firestore per toko dengan
  in-memory cache TTL **15 detik** serta invalidasi otomatis saat mutasi/checkout.
- **Keamanan (`firebase/firestore.rules`):** mewajibkan `request.auth != null`,
  validasi peran Owner/Kasir, serta keanggotaan toko di seluruh koleksi data toko
  dan undangan. Pastikan rules terbaru dideploy ke konsol Firebase sebelum produksi.

Batas yang tetap perlu diperhatikan:
- Stok lintas perangkat masih last-write-wins (belum transaksi pengurangan atomik
  berbasis server untuk penjualan bersamaan); pembacaan koleksi penuh tetap berbatas
  10.000 dokumen per koleksi.
- Produk lama yang dibuat sebelum sinkronisasi aktif tidak otomatis di-backfill.
- Rahasia server/payment tidak boleh masuk ke `.env` klien (`--dart-define` ikut
  tertanam di APK); Groq tetap membutuhkan jaringan dan persetujuan pengiriman konteks
  ke penyedia; QRIS produksi tetap memerlukan provider/webhook server resmi.

## Karakter dan prinsip

Praktis, tenang, jelas, dapat dipercaya. Identitas violet `#7C3AED` dan
`#6D28D9`, permukaan netral, aset 3D konsisten, serta token `DESIGN.md` dipertahankan.

- Alur kasir singkat; operasi POS lokal tidak bergantung pada cloud/Groq.
- Angka usaha berasal dari repository, bukan nilai contoh pengganti error.
- Nominal memakai `int` rupiah; tampilkan lewat `formatRupiah`.
- State kosong, memuat, error, dan offline harus jelas serta punya jalan lanjut.
- Target sentuh minimal 48 dp, lebar 360 dp dan text scale 1.3 tetap dapat dipakai.
- Data sintetis yang diimpor untuk presentasi tampil seperti data repository
  lainnya, tanpa label contoh/sintetis/demo; ID atau metadata internal menyimpan
  asalnya untuk impor ulang dan pembersihan. QRIS simulasi tetap dijelaskan
  sebagai simulasi; status cloud hanya berdasarkan bukti.

## Bukti dan pekerjaan berikutnya

Validasi terakhir yang dijalankan pada **30 November 2026**: `flutter analyze --no-pub`
bersih (0 issue), **305/305 `flutter test` lulus**, serta build Web (`build/web`) dan
Android debug APK (`mobile/build/app/outputs/flutter-apk/app-debug.apk`) dengan
`--dart-define-from-file=../.env` selesai sukses. Pada sesi build terakhir tidak ada
perangkat Android tersambung via `adb`; pemasangan APK fisik terakhir tercatat 23
November 2026 pada Samsung SM-A366B (`RRGYC07G09Z`).

Langkah berikutnya yang masih terbuka: verifikasi langsung perangkat Android untuk
alur penuh Firebase Auth + multi-toko live, deployment/uji emulator `firestore.rules`
dan indeks komposit, uji Monitor cloud layout, pemindaian kamera & cetak fisik,
serta uji live API Groq. QRIS resmi, pengurangan stok atomik server, restok prediktif,
snapshot modal untuk laba historis, foto koreksi privat, TFLite, dan WhatsApp/Ollama
`backend-agent` tetap bukan fitur produksi aktif.
