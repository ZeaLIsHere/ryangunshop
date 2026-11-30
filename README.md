# RyanGunshop

Aplikasi kasir dan pengelolaan warung Android/Web berbasis Flutter/Dart, terintegrasi **Firebase Auth & Cloud Firestore** secara *fullstack* multi-toko (dengan cache dan operasi offline SQLite/Drift serta pola *Stale-While-Revalidate* pada native).

## Status — 30 November 2026

Branch aktif: `main` (basis integrasi terakhir `162d3da` + pembaruan Fullstack Firebase & Optimasi Navigasi/UX).

| Area | Kondisi berjalan |
|---|---|
| Autentikasi & Peran | Registrasi/Login terintegrasi **Firebase Authentication** (`FirebaseAuthRepository`) + profil Firestore `users/{uid}` (fallback `DriftAuthRepository` saat `FIREBASE_ENABLED=false`). Pemilik (Owner) dan Kasir dibedakan saat daftar; pemilik membuat toko otomatis dan kasir terhubung via undangan sehingga data tokonya mengikuti toko Owner. Pemilih peran demo di Pengaturan sudah dihapus. |
| Kelola & Undang Kasir | Pemilik mengundang kasir lewat `InviteCashierSheet` dengan verifikasi akun kasir (`lookupInvitableCashier`) sebelum undangan dikirim ke `cashier_invitations`. Kasir tanpa toko diarahkan ke `CashierPendingInvitationScreen` untuk Terima/Tolak undangan. |
| POS & Multi-Toko Fullstack | Pada native: SQLite/Drift skema v8 terisolasi per `activeStoreId` via `AppDatabase.ensureStoreScope`, sinkronisasi dua arah melalui `SyncEngine` & `CloudReadThrough` (mode SWR non-blocking pada aplikasi). Pada Web: akses langsung `FirestoreProductRepository` & `FirestoreTransactionRepository` dengan in-memory cache TTL 15 detik. |
| Navigasi & UX | `AppShell` memakai `IndexedStack` dengan *lazy tab mounting*, preservasi state katalog lintas transaksi, precache ikon, haptic ringan, dan scroll-to-top saat tab aktif ditekan ulang. `AppRouter.smoothRoute` (190 ms) & `crossfadeDuration` (200 ms) menyelaraskan transisi. `SplashScreen` adaptif (850 ms pasca-onboarding, paralel dengan `ensureAuthRestored()`). ViewModel memperbarui data tanpa kedipan (*zero-flash*). |
| Beranda kasir | Hero Omzet asli, laporan harian, empat bento Aksi Cepat, nota terkini |
| Beranda pemilik | Analitik repository Hari ini/7 hari/30 hari, *Smooth Area Line Chart* interaktif, Status Stok, Bento Aksi Kelola (termasuk Monitor Toko 2.5D), produk terlaris, dan nota |
| Statistik | Layar statistik berbasis Bento Grid Asimetris Fungsional: estimasi nilai aset toko, omzet, kesehatan inventaris, efisiensi margin, dan komposisi kategori |
| Komponen Beranda | Hero/aksi/nota bersama; Pintasan Menu pada kedua peran dengan perataan tinggi kartu (`IntrinsicHeight`): katalog, keranjang, riwayat, pengaturan, statistik, chatbot |
| Produk | Judul `Produk`, tanpa badge lokal; grid lazy responsif (2/3/5 kolom) dengan `RepaintBoundary` per kartu, aman pada text scale 1.3 |
| Barcode | Kamera `mobile_scanner` nyata, fallback manual, generator kode internal RG dan label Code128 PDF A4 untuk pemilik |
| Laporan | PDF/XLSX harian dari repository, berbagi Android; bukan penyimpanan otomatis ke Downloads |
| IyanBoT | Groq dengan tool baca dan draft; transaksi/produk perlu konfirmasi sebelum disimpan; produk hanya pemilik; uji API live belum dijalankan ulang |
| Monitor | Isometrik 2.5D native, kanvas fullscreen editor (`MonitorEditorScreen`), 4 tipe fixture (Rak, Kulkas, Etalase, Meja Kasir), penempatan massal, Quick-Peek, filter restok & pencarian spasial, serta sync layout ke `stores/{storeId}/layouts/main` |
| QRIS | Jalur simulasi tersedia; pembayaran QRIS nyata belum terverifikasi |
| Denah/360 | Arsip fitur, bukan navigasi utama |

Laba historis belum dihitung karena snapshot harga modal transaksi belum tersedia. Produk terlaris menampilkan penjualan kotor sebelum diskon nota, bukan laba. Stok lintas perangkat masih last-write-wins (bukan pengurangan atomik berbasis Cloud Functions/transaksi stok di server) dan timer sinkronisasi berjalan selama aplikasi terbuka.

**Keamanan:** [firebase/firestore.rules](firebase/firestore.rules) mewajibkan `request.auth != null` dan validasi peran/keanggotaan toko pada `users`, `stores/{storeId}` (beserta `products`, `transactions`, `meta`, `layouts`, `members`), serta `cashier_invitations`. Pastikan rules terbaru selalu dideploy ke proyek Firebase aktif sebelum pengujian produksi.

## Tim dan dokumen

| Nama | NIM |
|---|---|
| M. Al Farel Azhar | 241401009 |
| Tariq Rahmadari | 241401021 |
| Blessly Victory Deo Silaban | 241401060 |

| Berkas | Isi |
|---|---|
| [AGENTS.md](AGENTS.md) | Aturan kerja dan cakupan integrasi yang disetujui |
| [PRODUCT.md](PRODUCT.md) | Pengguna, pengalaman, status nyata, dan batas produk |
| [DESIGN.md](DESIGN.md) | Token visual, komponen, dan interaksi |
| [TEAM.md](TEAM.md) | Kepemilikan, riwayat pembagian tugas, dan review |
| [PROGRESS.md](PROGRESS.md) | Status tugas, bukti pengujian, dan riwayat pengerjaan |
| [instruksi.md](instruksi.md) | Operasi dan verifikasi sinkronisasi Firebase |
| [docs/monitor-plan.md](docs/monitor-plan.md) | Rencana dan status pembangunan Monitor |

Panduan tambahan: `docs/firebase-setup.md`, `docs/firestore-schema.md`,
`docs/COLOR_PALETTE.md`, `docs/ui-flow.md`, dan `docs/a11y.md`.
Baca catatan historis sesuai tanggalnya; persiapan layanan bukan bukti produksi.

## Monitor — UI lokal, validasi cloud/perangkat berikutnya

Tombol Beranda pemilik membuka halaman isometrik 2.5D ringan dari atas, Flutter
native tanpa engine/dependensi baru. Tanpa login atau tab baru; navigasi tetap.
Penyiapan: pilih salah satu dari tiga template (rak dinding, dua baris,
rak dinding + tengah), lalu tempatkan produk lewat filter massal dan konfirmasi
manual. Produk tanpa lokasi boleh ditunda.

Satu fixture utama per produk memakai `fixtureId`, `locationLabel`, dan ambang
stok yang ada; hitungan stok tetap dari repository. Mode Pantau terpisah dari
Edit: snap ke grid, tambah/nama/pindah/putar 90°/hapus rak, kulkas, atau meja kasir.
Draft memakai Simpan/Batal dan konfirmasi saat keluar. Hapus fixture hanya
melepas penempatan produk; pindah fixture tidak mengubah stok. Kuantitas fisik
per lokasi dan deteksi otomatis tidak didukung.

Ponsel memakai bottom sheet, tablet panel samping; target ≥48 dp, lebar 360 dp,
text scale 1.3, state kosong/memuat/error/offline. Arsip `floor_plan` wajib diaudit
sebelum digunakan ulang, bukan diaktifkan dengan data contoh. Detail mengikuti
[rencana kanonis](docs/monitor-plan.md); usulan peran di `TEAM.md` belum mengubah
kepemilikan permanen.

## Struktur

```text
mobile/
├── lib/
│   ├── main.dart
│   ├── app/                 # shell, routing, startup, pemicu sinkronisasi
│   ├── core/
│   │   ├── config/          # konfigurasi build dan bootstrap Firebase
│   │   ├── data/            # Drift, repository, migrasi, outbox, sinkronisasi
│   │   ├── session/         # sesi/peran dan keadaan lintas fitur
│   │   ├── format/          # format rupiah
│   │   ├── theme/           # token visual
│   │   └── widgets/         # komponen dasar
│   └── features/<nama_fitur>/
│       ├── model/
│       ├── view_model/
│       ├── view/
│       └── sample/          # data pratinjau, bukan data usaha
├── test/                    # pengujian unit, repository, widget, dan alur
└── android/                 # Android min API 26
firebase/                    # aturan dan indeks; deploy bukan bukti akses aman
docs/                        # panduan fitur, Firebase, dan aksesibilitas
```

## Menjalankan dan memvalidasi

Dari root proyek:

```bash
cd mobile
flutter pub get
flutter analyze
flutter test
flutter run
```

Untuk regenerasi tabel Drift: `dart run build_runner build` dari `mobile/`.
Sertakan `app_database.g.dart` bersama perubahan skema/migrasi dalam PR.

VS Code: pasang extension Dart/Flutter, pilih emulator/perangkat, lalu konfigurasi
**RyanGunshop — Android Preview** di Run and Debug dan tekan `F5`.
Konfigurasi workspace ada di `.vscode/`. Validasi Android memakai emulator atau
perangkat; untuk Web fullstack atau pratinjau cepat jalankan
`flutter run -d chrome --dart-define-from-file=../.env`.

### Build Web & Android dengan konfigurasi privat

Berkas `.env` privat disediakan pengelola di root proyek. Jangan membaca,
menyalin, menampilkan, atau commit isinya untuk dokumentasi. Build lokal tanpa
Firebase tetap tersedia lewat `flutter build apk --debug`, sedangkan build
fullstack (Firebase Auth + Firestore) memakai `--dart-define-from-file=../.env`:

```powershell
cd mobile
flutter build web --no-pub --dart-define-from-file=../.env
flutter build apk --debug --dart-define-from-file=../.env
```

Output build: `mobile/build/web` dan `mobile/build/app/outputs/flutter-apk/app-debug.apk`.
(Pada lingkungan Windows/CI tertentu yang membutuhkan penonaktifan incremental
Kotlin Gradle, dapat disetel `$env:JAVA_TOOL_OPTIONS = '-Dorg.gradle.project.kotlin.incremental=false'`).
`--dart-define` tidak menyembunyikan secret dalam APK. Jangan memasukkan service
account, private key, atau secret pembayaran. Groq/Firebase memerlukan jaringan,
dapat menimbulkan biaya, dan dapat mengirim data toko ke penyedia.

### Pemeriksaan perangkat

- Lebar 360 dp dan text scale 1.3: gulir kedua Beranda, semua Pintasan Menu,
  Produk, formulir, dan checkout; periksa overflow serta target sentuh ≥48 dp.
- Uji offline: buat produk sebagai pemilik, cari/pindai, bayar tunai, tutup/buka
  aplikasi; produk, draft, nota, dan stok harus konsisten.
- Uji izin kamera ditolak, barcode asing, fallback manual, dan pelepasan kamera
  selama checkout. Ganti peran sebelum simpan untuk memeriksa ulang izin.
- Bagikan laporan PDF/XLSX hari yang benar; periksa isi, bukan hanya sheet berbagi.
- Cetak label ukuran aktual 100%, tanpa penyesuaian halaman, lalu pindai hasil.
  Kode RG/Code128 bukan EAN/GS1; barcode kemasan yang ada tidak diganti.
- Uji unduh data cloud, fallback offline/timeout, perlindungan perubahan tertunda,
  dan pembaruan UI lewat revisi data. Impor terverifikasi bukan bukti alur ini
  sudah berjalan di APK.
- Uji outbox dan dokumen cloud dengan prosedur `instruksi.md`; jangan menyamakan
  status SDK siap atau antrean kosong dengan semua produk sudah terunggah.

## Bukti validasi terakhir

- `flutter analyze --no-pub`: **No issues found!** (30 November 2026).
- `flutter test`: **305/305 lulus** (`All tests passed!`, 30 November 2026 — mencakup unit/widget test Auth, multi-peran & kelola kasir, `CloudReadThrough.scheduleRefresh()` non-blocking, lazy mounting `AppShell`, keyboard submit, katalog, checkout, laporan, chatbot, serta Monitor).
- `flutter build web --no-pub --dart-define-from-file=../.env`: **berhasil** (`build/web`, 30 November 2026).
- `flutter build apk --debug --dart-define-from-file=../.env`: **berhasil** (`mobile/build/app/outputs/flutter-apk/app-debug.apk`, 30 November 2026).
- Pemasangan APK ke perangkat fisik tidak dijalankan pada sesi build terakhir karena `adb devices` tidak mendeteksi perangkat terhubung (pemasangan fisik terakhir tercatat 23 November 2026 pada Samsung SM-A366B `RRGYC07G09Z`).
- Cetak struk thermal fisik, QRIS produksi, serta uji live API Groq tetap belum diuji/diverifikasi secara fisik di perangkat.

## Riwayat dan tahap berikutnya

Rilis historis `v0.6.0-ui` menyelesaikan tahap UI dengan 90 test dan data contoh;
riwayat terperinci setiap fase tetap dicatat di `PROGRESS.md`.

Pekerjaan lanjutan produksi/pengujian fisik yang masih terbuka:

- Deployment/verifikasi rules & indeks Firestore di konsol/emulator untuk skenario isolasi multi-toko secara menyeluruh dan migrasi/backfill data produk lama bila dibutuhkan.
- Penanganan konflik stok konkuren lintas perangkat di server (mis. `FieldValue.increment(-qty)` / Cloud Functions), plus sinkronisasi latar belakang Android bila disetujui.
- Uji perangkat Android fisik untuk alur penuh Firebase Auth + multi-toko live, Monitor cloud layout, pemindaian kamera fisik, cetak label/struk fisik, dan live Groq.
- QRIS resmi (charge/webhook tervalidasi server) serta snapshot modal historis bila dibutuhkan.

Dependensi/layanan baru perlu persetujuan dan PR. Pertahankan kepemilikan berkas,
review lintas anggota, serta larangan commit rahasia sesuai `AGENTS.md`/`TEAM.md`.
