# AGENTS.md — Panduan Kerja RyanGunshop

Berkas ini adalah pintu masuk bagi setiap orang dan setiap agen AI yang mengerjakan
proyek ini. Baca berkas ini lebih dahulu sebelum membaca berkas lain atau menulis kode.

Berkas ini melengkapi, bukan menggantikan:

- `PRODUCT.md` — apa yang dibangun, untuk siapa, dan batasannya.
- `DESIGN.md` — aturan visual, komponen, dan aturan interaksi.
- `README.md` — struktur proyek dan cara menjalankan.
- `TEAM.md` — siapa mengerjakan apa dan siapa pemilik berkas mana.
- `PROGRESS.md` — status pengerjaan terkini, peta fitur, dan langkah berikutnya.
- [docs/monitor-plan.md](docs/monitor-plan.md) — rencana dan status tahapan Monitor;
  implementasi fondasi lokal sudah disetujui pengguna.

## 1. Ringkasan proyek

RyanGunshop adalah aplikasi kasir dan pengelolaan warung Android/Web berbasis
Flutter/Dart. Inti pengalamannya adalah efisiensi kasir dan pencatatan transaksi:
Beranda kasir mempertahankan Hero Omzet harian, laporan, empat bento Aksi Cepat,
dan nota terkini. Beranda pemilik menyediakan analitik Hari ini/7 hari/30 hari,
perhatian stok, produk terlaris, Monitor 2.5D, dan aksi kelola. Keduanya memakai
komponen Hero, aksi, nota, serta Pintasan Menu bersama. Pada mode fullstack
(`FIREBASE_ENABLED=true`), akun Pemilik/Kasir memakai Firebase Auth + Firestore
multi-toko; native memakai `CloudReadThrough` non-blocking (SWR) + SQLite/Drift
terisolasi per toko (`ensureStoreScope`) agar tetap tangguh saat offline,
sedangkan Web membaca/menulis langsung ke Firestore ber-cache TTL 15 detik. QRIS
nyata belum terverifikasi.

Karakter produk: praktis, tenang, jelas, dapat dipercaya. Violet modern (`#7C3AED`)
menjadi identitas tindakan dan navigasi. Antarmuka harus dapat dipakai tanpa pelatihan
teknis pada perangkat kelas bawah.

## 2. Cakupan berjalan — 30 November 2026

Basis integrasi terakhir: `162d3da` + pembaruan Fullstack Firebase & Optimasi Navigasi/UX:

- **Fullstack Firebase Auth & Multi-Toko:** `FirebaseAuthRepository` (Firebase Auth + Firestore `users`, `stores`, `members`, `cashier_invitations`), dengan fallback `DriftAuthRepository` lokal saat `FIREBASE_ENABLED=false`. Peran Owner & Kasir ditentukan saat registrasi/login; pemilih peran demo di Pengaturan sudah dihapus. Owner memverifikasi email kasir (`lookupInvitableCashier`) sebelum mengirim undangan; kasir yang bergabung otomatis mengikuti toko Owner. `AppDatabase.ensureStoreScope` mengisolasi cache SQLite per `activeStoreId`.
- **Native SWR & Web Firestore langsung:** Native memakai `CloudReadThrough` non-blocking (`scheduleRefresh`, reuse 15 detik, backoff 30 detik, timeout 8 detik) dengan fallback SQLite/Drift skema v8 dan outbox timer 15 detik; Web memakai `FirestoreProductRepository` & `FirestoreTransactionRepository` langsung dengan cache TTL 15 detik.
- **Navigasi & UX responsif:** `AppShell` lazy-mounts tab dalam `IndexedStack`, mempertahankan state pencarian/gulir katalog lintas transaksi, memakai precache ikon, haptic ringan, dan scroll-to-top; `AppRouter.smoothRoute` (190 ms) & `crossfadeDuration` (200 ms); `SplashScreen` 850 ms pasca-onboarding dengan pemulihan sesi paralel; zero-flash refresh ViewModel; keyboard submit.
- **Fitur inti POS & Monitor:** Kamera `mobile_scanner`, fallback manual, generator RG & label Code128 PDF A4, analitik/Bento Statistik nyata, ekspor PDF/XLSX berbagi Android, Monitor 2.5D fullscreen (`MonitorEditorScreen`, 4 tipe fixture, Quick-Peek, filter restok, pencarian spasial, serta sync layout), serta IyanBoT/Groq konfirmasi.
- **Keamanan (`firebase/firestore.rules`):** mewajibkan `request.auth != null`, validasi peran, dan keanggotaan toko.

Validasi terakhir (**30 November 2026**): `flutter analyze --no-pub` bersih, **305/305 `flutter test` lulus**, build Web dan Android debug APK (`--dart-define-from-file=../.env`) berhasil. Stok multi-device masih last-write-wins dan uji fisik perangkat penuh tetap diperlukan untuk rilis produksi.

Jangan membaca atau menyalin isi `.env`, kredensial, maupun konfigurasi privat untuk memperbarui dokumentasi. Jangan commit rahasia. `--dart-define` tidak menyembunyikan nilai di sisi klien.

## 3. Konteks peran

- Peran Pemilik dan Kasir dikendalikan oleh akun autentikasi (`users/{uid}`) lewat `AppSession`; pemilih peran Pengaturan lokal sudah dihapus. Kelola produk, kelola kasir, dan Monitor dibatasi hanya untuk Pemilik di UI maupun aturan Firestore. Denah/panorama adalah arsip, bukan navigasi utama.
- Setiap anggota tim hanya mengubah berkas dalam cakupan miliknya pada `TEAM.md`.
  Perubahan lintas pemilik memerlukan persetujuan eksplisit dan review lewat PR.
  Pengguna sudah menyetujui integrasi lintas fitur pada
  `feat/ui-shell-owner-barcode`; persetujuan itu bukan izin mengubah berkas di
  luar tugas aktif.
- Periksa `PROGRESS.md` sebelum mulai bekerja untuk mengetahui tugas yang sudah selesai,
  lalu perbarui baris Anda pada pull request yang sama saat tugas selesai.
- Tentukan Anda membantu siapa dari nama branch yang aktif: `feat/ui-shell-*`
  (Tariq), `feat/ui-spatial-*` (Farel), `feat/ui-commerce-*` (Blessly), atau
  `feat/backend-*` (fondasi backend). Bila tidak jelas, tanyakan sebelum menulis kode.

## 4. Struktur berkas yang disepakati

```text
mobile/lib/
├── main.dart
├── app/                       # shell, routing, navigasi
├── core/
│   ├── config/                # konfigurasi build dan bootstrap Firebase
│   ├── data/                  # SQLite/Drift, repository, outbox, sinkronisasi
│   ├── session/               # keadaan sesi lintas fitur, misalnya peran pengguna
│   ├── format/                # pemformatan bersama, misalnya nominal rupiah
│   ├── theme/                 # token warna, tipografi, spacing, radius
│   └── widgets/               # komponen dasar yang dipakai lintas fitur
└── features/<nama_fitur>/
    ├── model/                 # model UI dan enum state
    ├── view_model/            # satu ViewModel per fitur
    ├── view/                  # layar dan widget fitur
    └── sample/                # data contoh untuk preview
```

- Model UI dan data contoh disimpan di dalam folder fitur masing-masing, bukan di
  folder bersama.
- Keadaan yang dipakai lintas fitur, misalnya peran pemilik atau kasir, disimpan di
  `core/session/` dan dibaca lewat `AppSessionScope.of(context)`. Jangan menyalin peran
  ke variabel lokal fitur.
- Nominal rupiah ditampilkan lewat `formatRupiah` di `core/format/rupiah.dart`.
  Data sintetis yang sengaja dimasukkan ke repository untuk presentasi tidak
  memerlukan label visual contoh, sintetis, atau demo.
- Nama berkas memakai `snake_case`, kelas memakai `PascalCase`.
- Gunakan satu ViewModel per fitur. Gunakan `ChangeNotifier` bawaan Flutter kecuali tim
  menyepakati pustaka lain, agar tidak menambah dependensi tanpa kebutuhan.
- Seluruh istilah produk dan nama berkas yang sudah ada dipertahankan. Jangan mengganti
  nama produk, nama komponen pada `DESIGN.md`, atau istilah domain tanpa persetujuan tim.
- Perubahan pada `mobile/pubspec.yaml` (dependensi baru atau pendaftaran aset) diajukan
  lewat pull request karena berkas ini dipakai bersama, bukan ditulis langsung.

## 5. Istilah domain

| Istilah | Arti |
|---|---|
| Beranda | Dashboard menurut peran: operasional kasir atau analitik/kelola pemilik |
| Kasir | Halaman transaksi belanja kasir: rincian barang, kuantitas, diskon, dan total bayar |
| Aksi Cepat | 4 Modul bento cepat di Beranda: Pindai Barcode, Buka Kasir, Stok, dan Riwayat Nota |
| SyncPill | Penanda status offline, antre sinkronisasi, atau tersinkron |
| QRIS | Pembayaran QR; statusnya `creating`, `awaitingPayment`, `paid`, `expired`, `failed` |
| Denah (arsip) | Pustaka tata letak 2D dan panorama 360 yang diarsipkan dari antarmuka utama |
| Monitor (rencana) | Pantau stok repository menurut lokasi utama produk pada tata letak isometrik 2.5D; bukan hitungan fisik per lokasi atau deteksi otomatis |

## 6. Aturan UI yang wajib dipatuhi

Bersumber dari `DESIGN.md`. Detail lengkap ada di sana, ringkasan ini untuk pekerjaan
harian.

**Warna.** Selalu ambil dari token tema, jangan menulis nilai heksadesimal langsung di
widget. Primary `#7C3AED` (Violet), primary dark `#6D28D9`, primary light `#EDE9FE`,
primary subtle `#F5F3FF`, accent `#A855F7`, canvas `#FAF8FE`, surface `#FFFFFF`,
ink `#0F172A`, muted `#64748B`, success `#10B981`, warning `#F59E0B`, error `#EF4444`.
Warna violet untuk aksi, pilihan, dan status aktif; permukaan pasif tetap netral bersih.

**Tipografi dan jarak.** Ukuran 28 sp untuk judul halaman, 20 sp judul bagian, 16 sp label
penting, 14 sp metadata. Jarak dasar 4 dp dengan kelipatan 8, 12, 16, 24, 32. Padding
layar ponsel 16 dp. Radius kontrol dan sheet 10–14 dp, objek denah 6–10 dp.

**Aksesibilitas dan layout.** Target sentuh minimal 48x48 dp. Status selalu memakai
kombinasi ikon, teks, dan warna, tidak boleh warna saja. Semua objek denah punya semantic
label yang menyebut jenis, nama, dan jumlah produk. Ikon yang tindakannya tidak universal
harus punya tooltip atau label. Layout harus tetap dapat dipakai pada text scale 1.3 dan
lebar 360 dp.

**State dan kejujuran data.** Setiap layar yang menampilkan data wajib punya state kosong,
memuat, error, dan offline, bukan hanya jalur bahagia. Empty state selalu menyediakan
tindakan lanjutan. Jangan pernah menampilkan pembayaran berhasil, stok tersedia, atau data
tersinkron yang belum dikonfirmasi. Data sintetis yang disimpan untuk presentasi
boleh tampil melalui komponen dan perhitungan biasa tanpa label contoh, sintetis,
atau demo. Asal data tetap dicatat secara internal melalui ID atau metadata agar
impor bisa diulang dan dibersihkan dengan aman. Pengecualian label ini tidak
mengizinkan status pembayaran atau sinkronisasi palsu. Badge lokal pada judul
Produk sudah dihapus; itu tidak berarti produk sudah tersimpan di cloud.

**Motion.** Splash memakai satu signature motion sekitar 1,45 detik (atau
**850 ms** jika pengguna sudah melewati onboarding, berjalan paralel dengan
pemulihan autentikasi), crossfade **200 ms**, transisi dorong cepat
`AppRouter.smoothRoute` **190 ms**, dan `disableAnimations` menghasilkan transisi
instan. Sediakan reduced motion pada onboarding. Kamera dilepas selama checkout
dan disiapkan ulang bila kasir memindai lagi.

**Bahasa.** Seluruh teks antarmuka dan dokumentasi memakai bahasa Indonesia, dengan istilah
teknis yang lazim dipertahankan.

## 7. Cara menjalankan dan memverifikasi

Pratinjau validasi memakai emulator atau perangkat Android melalui ekstensi Flutter di VS
Code. Web (`flutter run -d chrome --dart-define-from-file=../.env`) mendukung alur
fullstack Firebase langsung maupun pratinjau cepat, namun uji perangkat Android tetap
diperlukan untuk kamera/ekspor fisik.

```bash
cd mobile
flutter pub get
flutter analyze
flutter test
flutter run
```

Sebelum mengirim pull request, jalankan `flutter analyze` dan `flutter test`. Jangan
mengklaim pekerjaan sudah benar tanpa menjalankan keduanya.

## 8. Alur kerja Git

- `main` selalu dapat dijalankan. Bekerja di branch `feat/ui-shell-*`,
  `feat/ui-spatial-*`, `feat/ui-commerce-*`, atau `feat/backend-*` sesuai tugas.
- Commit dan push hanya bila diminta dalam tugas aktif; jangan memasukkan
  perubahan pengguna atau pekerjaan lain tanpa meninjau cakupannya.
- Satu tugas sama dengan satu pull request. Setiap PR ditinjau minimal satu anggota lain
  dan di-merge dengan squash merge.
- Tidak ada force-push ke `main`.
- Commit ditulis dengan akun Git masing-masing anggota. Gaya pesan commit: baris subjek
  dalam kalimat imperatif, maksimal 50 karakter, tanpa tanda baca di akhir; isi pesan
  hanya bila memberi informasi yang tidak tampak dari subjek, dibungkus pada 72 karakter.
- Kerja berpasangan memakai trailer `Co-authored-by:` dan tetap di-commit oleh penulis
  utamanya.

## 9. Definisi selesai

Sebuah tugas selesai bila seluruh poin berikut terpenuhi:

1. Layar berjalan di emulator atau perangkat Android tanpa error analyzer.
2. State kosong, memuat, error, dan offline tersedia dan dapat dicoba.
3. Layout aman pada text scale 1.3 dan lebar 360 dp, target sentuh minimal 48 dp, dan
   status memakai ikon, teks, serta warna.
4. Tidak ada status palsu yang tampak seperti integrasi nyata.
5. `flutter analyze` dan `flutter test` lulus, dan hasilnya dicatat di deskripsi PR.
6. Berkas yang disentuh sesuai peta kepemilikan `TEAM.md`, dan PR sudah ditinjau serta
   di-merge.

## 10. Yang harus selalu dihindari

- Menambah pekerjaan backend atau dependensi baru tanpa persetujuan tim.
- Menulis warna, ukuran teks, atau jarak secara langsung di luar token tema.
- Menampilkan status berhasil, tersinkron, atau stok tersedia tanpa dasar data.
- Mengubah berkas milik anggota lain tanpa pull request dan review.
- Mengganti nama produk, nama komponen pada `DESIGN.md`, atau istilah domain.
- Memasukkan kredensial, kunci API, atau data pribadi ke dalam repository.
- Menyelesaikan lebih dari satu tugas dalam satu pull request.
