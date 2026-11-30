# Instruksi — Operasi dan Verifikasi Firebase Firestore

Status **30 November 2026**, branch `main`.
Integrasi Firebase Auth & Cloud Firestore telah berjalan secara **fullstack multi-toko**:
- Autentikasi Pemilik & Kasir memakai **Firebase Auth** + Firestore (`users`,
  `stores`, `members`, `cashier_invitations`) via `FirebaseAuthRepository`,
  dengan fallback `DriftAuthRepository` ketika `FIREBASE_ENABLED=false`.
- `storeId` target sinkronisasi dan pembacaan mengikuti `activeStoreId` toko akun
  aktif (kasir mengikuti toko Owner pengundang); `AppDatabase.ensureStoreScope`
  mengisolasi SQLite lokal saat akun/toko berganti.
- Pada native, pembacaan `CloudReadThrough` berjalan **non-blocking (SWR)** via
  `scheduleRefresh()` (`reuse 15s`, `backoff 30s`, `timeout 8s`), sedangkan Web
  mengakses `FirestoreProductRepository` & `FirestoreTransactionRepository`
  langsung dengan cache in-memory TTL 15 detik per toko.
- `firebase/firestore.rules` menutup akses anonim/publik dan mewajibkan `request.auth != null`
  serta kecocokan peran/keanggotaan toko. Pastikan rules & indeks dideploy ke konsol Firebase.

## 1. Komponen yang tersedia

| Bagian | Berkas |
|---|---|
| Autentikasi & toko Firebase | `mobile/lib/core/data/firebase_auth_repository.dart` |
| Repositori Web/Cloud Produk & Nota | `mobile/lib/core/data/firestore_product_repository.dart`, `firestore_transaction_repository.dart` |
| Kontrak dokumen Firestore | `mobile/lib/core/data/sync/firestore_schema.dart` |
| Model outbox & antrean | `mobile/lib/core/data/sync/outbox.dart`, `sync_queue.dart`, `drift_sync_queue.dart` |
| Penguras antrean & penulis | `mobile/lib/core/data/sync/sync_engine.dart`, `firestore_sync_target.dart` |
| Baca server SWR & impor cache | `mobile/lib/core/data/sync/cloud_read_through.dart` |
| Bootstrap & env Firebase | `mobile/lib/core/config/firebase_bootstrap.dart` |
| Skema SQLite & isolasi toko | `AppDatabase` (skema v8, `ensureStoreScope`) di `mobile/lib/core/data/app_database.dart` |
| Sesi & pemicu sinkronisasi | `mobile/lib/core/session/app_session.dart`, `mobile/lib/app/app.dart` |
| Aturan dan indeks | `firebase/firestore.rules`, `firebase/firestore.indexes.json`, `firebase.json` |
| Referensi persiapan/skema | `docs/firebase-setup.md`, `docs/firestore-schema.md` |

Alur: simpan produk/bayar tunai mencatat data lokal dan entri outbox dalam
transaksi SQLite saat jalur outbox aktif. `SyncEngine.flush()` mengirim antrean
lewat `FirestoreSyncTarget` ke `stores/{storeId}/...`.

Pada jalur native, `FIREBASE_ENABLED` mengizinkan antrean; mesin penguras dibuat
ketika bootstrap Firebase siap. Tanpa flag aktif aplikasi berjalan lokal tanpa
membuat outbox baru. Penguras sudah dipanggil saat startup, perubahan sesi,
dan melalui `Timer.periodic` setiap 15 detik selama aplikasi berjalan. Tidak
perlu menambahkan scheduler baru untuk mengulang pekerjaan ini. Timer tersebut
bukan layanan background Android dan tidak menjamin pengiriman saat aplikasi
ditutup atau proses ditangguhkan.

**Produk yang sudah tersimpan sebelum outbox aktif tidak otomatis di-backfill.**
Antrean kosong atau satu proses `flush()` sukses bukan bukti seluruh katalog
lokal ada di cloud. Belum ada jaminan pemulihan dari cloud ke perangkat baru.

Read-through memakai `Source.server`, reuse sukses **15 detik**, backoff gagal
**30 detik**, timeout **8 detik** lalu cache. Fetch native tidak dapat dibatalkan;
request terlambat dilacak agar tidak overlap, hasil terlambat tidak diimpor.
Outbox pending/revisi tulis lokal melindungi perubahan, dan `dataRevision`
menyegarkan Beranda, Produk, Statistik, serta laporan. Impor nota tidak mengulang
checkout/pengurangan stok. Ack nota legacy atomik dengan antrean rekonsiliasi stok.

Full scan halaman 500 dibatasi **10.000 dokumen/koleksi**; snapshot melebihi
batas ditolak. Koleksi/halaman tidak atomik; stok multi-device masih
**last-write-wins**, tidak aman bersamaan. Read Firestore tetap berbiaya meski
hasil digunakan ulang 15 detik. Lihat `docs/firebase-setup.md` untuk batas lengkap.

## 2. Menjalankan build yang dikonfigurasi

Konfigurasi privat disediakan pengelola. Jangan membaca atau menyalin isi
`.env`, kredensial, atau konfigurasi privat untuk memperbarui dokumentasi.
Jangan membuat ulang proyek Firebase atau mengganti konfigurasi yang sudah ada
hanya karena panduan persiapan lama masih menyebut langkah tersebut.

Dari root proyek:

```bash
cd mobile
flutter run --dart-define-from-file=../.env
```

Riwayat build debug 15 November (sebelum cloud-first) memakai shell `sh`, dari
`mobile/`; perintah berikut referensi, bukan perintah yang dijalankan tugas ini:

```sh
JAVA_TOOL_OPTIONS=-Dorg.gradle.project.kotlin.incremental=false flutter build apk --debug --dart-define-from-file=../.env
```

PowerShell memakai assignment terpisah:

```powershell
$env:JAVA_TOOL_OPTIONS = '-Dorg.gradle.project.kotlin.incremental=false'
flutter build apk --debug --dart-define-from-file=../.env
```

`--dart-define` bukan penyimpanan rahasia yang aman dalam APK. Service account,
private key, dan secret pembayaran tidak boleh berada dalam aplikasi atau Git.
Akses cloud memerlukan jaringan, dapat menimbulkan biaya, dan mengirim data toko
ke penyedia. Pengujian produksi atau deploy aturan memerlukan persetujuan dan
pemeriksaan target proyek; jangan melonggarkan rules demi membuat upload lolos.

## 3. Verifikasi perangkat yang masih diperlukan

Langkah berikut untuk tugas perangkat terpisah, bukan izin build/install atau
operasi cloud pada tugas dokumentasi. Impor admin sudah selesai; jangan ulangi
seed atau meminta token melalui chat.

1. Bangun/pasang APK cloud-first pada tugas yang disetujui. Pastikan target toko
   benar; verifikasi baca server, cache offline, dan pembaruan UI. Catat status
   bootstrap tanpa menampilkan kredensial. APK lama bukan bukti kode ini berjalan.
2. Buat produk uji baru sebagai pemilik dan lakukan pembayaran tunai. Periksa
   nota/stok lokal terlebih dahulu; izin tulis aplikasi bukan bukti izin cloud.
3. Amati outbox SQLite serta hasil/error `SyncEngine.flush()`. Pemicu otomatis
   sudah ada; kegagalan jaringan/rules harus meninggalkan antrean untuk dicoba lagi.
4. Periksa dokumen produk dan transaksi pada cabang `stores/{storeId}` yang benar
   di Firestore Console. Cocokkan ID, isi, dan jumlah dengan SQLite, bukan hanya
   pesan SDK siap. Jangan menyalin data pribadi ke catatan pengujian.
5. Putuskan jaringan, simpan perubahan/transaksi lokal, kemudian sambungkan lagi
   dan biarkan aplikasi berjalan. Pastikan antrean terkuras tanpa nota ganda
   dan tanpa kehilangan data lokal.
6. Bandingkan produk lama dengan produk baru. Produk lama yang belum pernah
   diantrekan memerlukan strategi backfill tersendiri, persetujuan, dan uji
   idempotensi; jangan menjanjikan migrasi otomatis.
7. Catat bukti dokumen server, hasil/error sinkronisasi, serta kasus yang belum
   teruji dalam PR. Status `synced` hanya mewakili hasil antrean yang diproses,
   bukan audit semua data lokal, autentikasi, atau keamanan tenant.

## 4. Keamanan, multi-toko, dan catatan operasi berikutnya

- Pastikan `firebase/firestore.rules` dan `firebase/firestore.indexes.json` dideploy ke proyek
  Firebase target sebelum produksi. Rules sudah mewajibkan `request.auth != null`, validasi
  peran Owner/Kasir, dan keanggotaan toko di `stores/{storeId}` serta `cashier_invitations`.
- `AppDatabase.ensureStoreScope(activeStoreId)` memastikan perpindahan akun/toko di perangkat
  native tidak mencampur cache SQLite lokal antar toko.
- Uji rules & indeks komposit di konsol/emulator untuk penolakan lintas toko, undangan kasir,
  serta pemulihan perangkat kosong.
- Tentukan mekanisme pengurangan stok atomik lintas perangkat (mis. `FieldValue.increment(-qty)`
  / Cloud Functions) dan kebijakan backfill produk lama bila diperlukan di produksi.
- Gunakan soft delete `deletedAt` pada kontrak skema, jangan menghapus permanen.

## 5. Bukti validasi dan batasnya

Validasi terakhir yang dijalankan pada **30 November 2026**:

- `flutter analyze --no-pub`: **No issues found!**
- `flutter test`: **305/305 lulus** (`All tests passed!`).
- `flutter build web --no-pub --dart-define-from-file=../.env`: berhasil (`build/web`).
- `flutter build apk --debug --dart-define-from-file=../.env`: berhasil (`mobile/build/app/outputs/flutter-apk/app-debug.apk`).
- Belum terverifikasi secara fisik pada sesi terakhir: UI perangkat Android penuh untuk build
  terbaru (`adb devices` kosong), pemindaian & cetak thermal fisik, serta uji live API Groq.

Riwayat awal lapisan Firestore pernah mencatat 141 test, termasuk 15 test sync.
Angka itu bukti tahap awal, bukan jumlah test terkini. Lihat `PROGRESS.md` untuk
urutan pengerjaan. Riwayat APK lama bukan build/install cloud-first.

## 6. Monitor — fondasi lokal, integrasi cloud belum aktif

Rujukan kanonis: [Rencana Monitor](docs/monitor-plan.md), disusun terpisah.
Tombol Beranda pemilik membuka halaman baru isometrik 2.5D ringan; kandidat
`CustomPainter` + `InteractiveViewer`. Tiga template: Dinding, Dua baris,
Dinding + tengah. Penempatan produk massal perlu konfirmasi manual; boleh lewati.

Pantau tidak memindahkan fixture. Editor grid rak/kulkas/meja kasir: tambah,
pindah, nama, rotasi 90°, hapus, Simpan/Batal, penjaga keluar dengan perubahan.
Satu lokasi utama via `fixtureId`; stok/ambang memakai produk yang ada.
Hapus rak melepas penempatan, bukan produk; pindah lokasi tidak mengubah stok.
Peringatan menghitung jenis produk menipis/habis dengan ikon + teks, bukan
jumlah unit campuran. Detail bottom sheet ponsel/panel samping tablet, daftar
aksesibel, reset zoom, reduced motion; target 48 dp, lebar 360 dp/skala 1.3.

Audit reuse `floor_plan` arsip, bukan menghidupkan panorama/data palsu.
Persistensi layout/skema baru masih usulan, bukan koleksi deployed. Tidak
mengubah sumber, auth/rules, kredensial, melakukan deploy, atau menjalankan
build/install dalam tugas dokumentasi; referensi desain dan skills tetap.
