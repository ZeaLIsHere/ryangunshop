# RyanGunshop

**RyanGunshop** (`v0.2.0+2`) adalah aplikasi Point of Sale (POS) kasir dan pengelolaan warung multi-toko untuk **Android** dan **Web** berbasis **Flutter/Dart**, terintegrasi penuh secara *real-time online-only* dengan **Firebase Authentication** dan **Cloud Firestore** serta jam server terpusat (**`ServerClock`**).

> **Arsitektur Mutakhir (`v0.2.0`):**
> Aplikasi berjalan **100% online tanpa penyimpanan/cache database lokal** (`useLocalStorage: false`, Firestore disk persistence dinonaktifkan), menggunakan pendengar *real-time* `snapshots()` untuk sinkronisasi instan antar perangkat Pemilik dan Kasir, serta menyinkronkan waktu lewat **`ServerClock`** dan `FieldValue.serverTimestamp()` agar transaksi dan grafik tidak bergantung pada jam perangkat.

---

## Tim

| Anggota | NIM | Peran | Tanggung Jawab Utama |
|---|---|---|---|
| **M. Al Farel Azhar** | `241401009` | Pengalaman Spasial & Aksesibilitas | Tata letak spasial, Monitor isometrik 2.5D, aset brand & ikon 3D, audit aksesibilitas, `DESIGN.md` |
| **Tariq Rahmadari** | `241401021` | Fondasi, Shell & Dashboard | Arsitektur aplikasi (`main`, `app`, tema), splash, onboarding, Beranda Pemilik & Kasir, laporan, `PRODUCT.md`, `PROGRESS.md` |
| **Blessly Victory Deo Silaban** | `241401060` | Katalog, Kasir & Pembayaran | Katalog produk, formulir & label barcode, pemindai kamera/manual, keranjang & pembayaran, `docs/ui-flow.md`, `README.md` |

---

## Semua Fitur

### 1. Autentikasi Multi-Peran & Multi-Toko *Real-Time*
- **Login & Registrasi Terpisah Peran:** Akun **Pemilik Toko (Owner)** otomatis membuat toko baru di Cloud Firestore (`stores/{storeId}`), sedangkan akun **Kasir** mendaftar tanpa toko awal lalu bergabung melalui undangan Owner.
- **Sistem Undangan & Manajemen Kasir (`Kelola Kasir`):** Owner memverifikasi email akun kasir lewat `lookupInvitableCashier` sebelum mengirim undangan ke `cashier_invitations`. Kasir menerima atau menolak undangan pada halaman `Menunggu Undangan Toko`. Owner dapat membatalkan undangan maupun melepas kasir aktif sewaktu-waktu tanpa menghapus akun kasir.
- **Sinkronisasi *Online-Only* & Jam Server:** Seluruh baca/tulis memakai `FirebaseAuthRepository`, `FirestoreProductRepository`, dan `FirestoreTransactionRepository` secara *real-time* (`snapshots()`) serta `ServerClock` + `FieldValue.serverTimestamp()`. Akses data dikawal melalui [`firebase/firestore.rules`](firebase/firestore.rules).

### 2. Beranda Menurut Peran (*Role-Based Dashboard*)
- **Beranda Pemilik:**
  - Filter periode **Hari ini**, **7 hari**, dan **30 hari** dari repository nyata berbasis waktu server.
  - Hero **Penjualan Bersih**, jumlah nota, dan rata-rata transaksi.
  - **Pemberitahuan Stok** interaktif (jumlah barang kosong & menipis sesuai ambang per produk, membuka daftar lengkap `Pemberitahuan Stok`).
  - **Grafik Penjualan Harian** (*Smooth Area Line Chart* violet dengan *touch-scrubbing* per tanggal).
  - **Bento Aksi Kelola** (Monitor Toko 2.5D, Kelola Kasir, Cetak Barcode, Tambah Produk), produk terlaris kotor sebelum diskon, **Pintasan Menu**, dan nota transaksi periode.
- **Beranda Kasir:**
  - Identitas toko aktif, Hero **Omzet Hari Ini**, akses cepat **Mulai pindai** dan **Cetak Laporan Harian**, **4 Bento Aksi Cepat** (Pindai Barcode, Buka Kasir, Stok, Riwayat Nota), **Pintasan Menu**, serta daftar aktivitas transaksi terbaru.

### 3. Katalog Produk, Formulir & Label Barcode PDF A4
- **Katalog Produk (`Produk`):** Grid responsif (2 kolom di `360 dp`, 3 di `600 dp`, 5 di `1024 dp`), pencarian nama/barcode, filter kategori (`Semua`, `Sembako`, `Makanan`, `Minuman`, `Kebutuhan`), sortir, filter stok menipis, serta tombol langsung **+ Kasir** pada tiap kartu.
- **Formulir Tambah/Edit Produk:** Validasi nama, harga jual, harga modal, stok awal, satuan, ambang stok menipis, lokasi rak, dan **Generator Barcode Internal (`RG...`)** dengan modal pratinjau batang Code128. *(Khusus Pemilik)*.
- **Cetak Label Barcode Code128 (`Label Barcode`):** Memilih produk dan jumlah stiker, opsi tampilkan harga, lalu mengekspor dan membagikan dokumen **PDF A4** (16 label per halaman, siap cetak ukuran aktual 100%). *(Khusus Pemilik)*.

### 4. Pemindai Barcode & Pencarian Manual
- **Pemindai Kamera (`mobile_scanner`):** Deteksi barcode kemasan maupun kode internal `RG` secara langsung dengan toggle senter, fallback otomatis bila izin ditolak atau di platform non-Android.
- **Cari Produk Manual:** Daftar pencarian cepat berdasarkan nama atau barcode untuk menambahkan item ke keranjang kasir tanpa bergantung pada kamera.

### 5. Kasir, Keranjang & Pembayaran
- **Layar Kasir (`Kasir`):** Kelola daftar belanja, tombol +/- kuantitas cepat, input nominal **Diskon**, ringkasan subtotal & total pembayaran *sticky* di bagian bawah, serta akses cepat Scan dan Katalog.
- **Pembayaran Tunai & Simulasi QRIS (`PaymentSheet`):**
  - **Tunai:** Nominal cepat (`Uang Pas`, `Rp 50.000`, `Rp 100.000`, `Rp 200.000`), hitung kembalian otomatis, simpan nota real-time ke Firestore & potong stok.
  - **QRIS (Simulasi):** Alur pratinjau status QRIS (`creating`, `awaitingPayment`, `paid`, `expired`, `failed`). *Pembayaran QRIS resmi berbasis webhook provider & cetak struk Bluetooth fisik belum terverifikasi produksi.*
- **Bukti Transaksi (`Nota`):** Ringkasan item terjual, uang diterima, kembalian, dan tombol **Transaksi Baru**.

### 6. Riwayat Transaksi, Ekspor Laporan & Statistik Toko
- **Riwayat & Laporan Harian (`/riwayat`):** Pemilih tanggal laporan berbasis waktu server, penjualan bersih vs kotor, diskon nota, komposisi metode pembayaran, produk terlaris, hapus transaksi dengan pemulihan stok (khusus Pemilik), serta ekspor dokumen **PDF** dan **Excel (`.xlsx`)** melalui lembar berbagi perangkat.
- **Statistik Toko (`/statistik`):** Tampilan **Bento Grid Asimetris** yang memuat estimasi nilai aset inventaris, omzet, total unit & produk menipis, rata-rata margin laba, komposisi kategori produk, tren penjualan 7 hari terakhir, jam sibuk, serta produk terlaris & lambat laku.

### 7. Monitor Toko Isometrik 2.5D & Editor Tata Letak
- **Mode Pantau (`Monitor Toko`):** Kanvas isometrik 2.5D ringan buatan Flutter native dengan zoom/pan, warna & aura indikator stok (**merah** untuk habis, **amber** untuk menipis), chip filter **Sorot Perlu Restok**, pencarian spasial produk, dan panel Quick-Peek detail rak. *(Khusus Pemilik)*.
- **Mode Edit Tata Letak (`Edit Tata Letak`):** Tiga template awal toko, 4 tipe objek (`Rak`, `Kulkas`, `Etalase`, `Meja Kasir`), *snap-to-grid*, ubah ukuran grid, putar 90°, penamaan, penempatan produk massal per kategori, dan sinkronisasi tata letak ke `stores/{storeId}/layouts/main`.

### 8. Asisten AI Toko — IyanBoT (Groq)
- **Tanya Jawab Statistik Interaktif:** Saat pengguna menanyakan info toko secara umum, IyanBoT menanyakan cakupan statistik yang diinginkan terlebih dahulu (omzet, stok menipis, jam sibuk, margin, komposisi, atau ringkasan penuh).
- **Aksi Data Berkonfirmasi:** Menyiapkan **kartu konfirmasi draf** untuk **tambah produk**, **hapus produk** *(khusus Pemilik)*, **catat transaksi tunai**, dan **hapus transaksi**—tidak ada perubahan yang tersimpan sebelum pengguna menekan **Konfirmasi**.
- **Mode Mentor / "Guru" Usaha:** Memberi analisis dan saran praktis pengembangan usaha warung berbasis data riil toko.

### 9. Pengaturan & Aksesibilitas
- **Pengaturan:** Info akun & peran aktif, profil warung, pintasan **Kelola Kasir & Undangan** (Owner), status sinkronisasi *online-only* & jam server, status perangkat kasir, serta keluar akun.
- **Standar Aksesibilitas & UI:** Mendukung skala teks `1.3x` dan lebar layar `360 dp`, target sentuh minimal `48 dp`, navigasi *lazy tab mounting* di `AppShell`, dan transisi ramah *Reduce Motion*.

---

## Alur Penggunaan

```mermaid
flowchart TD
    A["Splash & Onboarding"] --> B{"Sudah Login?"}
    B -- "Belum" --> C["Login / Daftar Akun"]
    C -- "Daftar Owner" --> D["Buat Toko Otomatis"]
    C -- "Daftar Kasir" --> E["Menunggu Undangan Owner"]
    E -- "Terima Undangan" --> F["Terhubung ke Toko Owner"]
    B -- "Sudah (Owner)" --> G["Beranda Pemilik"]
    B -- "Sudah (Kasir)" --> H["Beranda Kasir"]
    D --> G
    F --> H

    G --> G1["Kelola Produk & Label Code128"]
    G --> G2["Monitor 2.5D & Editor Rak"]
    G --> G3["Undang & Kelola Kasir"]
    G --> G4["Statistik, Laporan PDF/XLSX & IyanBoT"]

    H --> I["Pindai Barcode / Cari Manual / Pilih Katalog"]
    G1 --> I
    I --> J["Keranjang Kasir & Diskon"]
    J --> K["Pembayaran Tunai / QRIS Simulasi"]
    K --> L["Simpan ke Firestore Real-Time & Nota"]
```

### A. Registrasi & Menghubungkan Kasir ke Toko
1. Buka aplikasi, lewati atau baca **3 halaman Perkenalan (Onboarding)**, lalu masuk ke halaman **Login**.
2. Untuk pemilik warung baru, pilih **Daftar Baru** → pilih peran **Pemilik Toko** → isi data akun beserta **Nama Toko** dan alamat warung → toko langsung aktif.
3. Untuk pegawai kasir baru, pilih **Daftar Baru** → pilih peran **Kasir** → setelah daftar, akun akan berada di halaman **Menunggu Undangan Toko**.
4. Pemilik membuka **Pengaturan → Kelola Kasir & Undangan** (atau dari Beranda Pemilik) → ketuk **Undang Kasir** → masukkan email kasir → tekan **Cek Email Kasir** lalu **Kirim Undangan**.
5. Kasir menekan **Muat Ulang / Terima** di halaman **Menunggu Undangan Toko**. Setelah diterima, kasir langsung masuk ke **Beranda Kasir** dengan katalog, stok, dan nota yang tersinkron *real-time* ke toko Pemilik.

### B. Alur Operasional Pemilik (Manajemen Barang, Stok & Analitik)
1. **Tambah Produk & Barcode:** Buka tab **Produk** → ketuk **+ Tambah Produk** → isi nama, kategori, harga jual, harga modal, stok, dan ambang stok menipis. Jika barang belum punya barcode kemasan, tekan **Buat barcode** untuk menghasilkan kode `RG...`.
2. **Cetak Label Rak/Produk:** Di tab **Produk**, ketuk **Cetak Barcode** → pilih produk & jumlah stiker per produk → tekan **Bagikan PDF A4** untuk dicetak dengan ukuran 100%.
3. **Atur Denah Monitor 2.5D:** Dari **Beranda Pemilik**, buka **Monitor Toko** → pilih template atau tekan **Edit Tata Letak** → tambahkan rak/kulkas/etalase/kasir, posisikan di grid, tempatkan produk ke rak terkait, lalu tekan **Simpan**. Saat mode pantau aktif, rak dengan produk habis/menipis langsung menyala dengan indikator merah/amber.
4. **Pantau Bisnis & Ekspor Laporan:** Buka **Pemberitahuan Stok** untuk cek barang kritis, **Statistik** untuk aset & margin toko, **Riwayat & Laporan** untuk ekspor **PDF / `.xlsx`** per tanggal, atau tanya **IyanBoT** untuk ringkasan & saran pengembangan usaha.

### C. Alur Transaksi Kasir (Dari Pindai Hingga Nota)
1. Dari **Beranda Kasir**, tekan **Mulai pindai** (atau buka tab **Kasir** / tab **Produk**).
2. Arahkan kamera ke barcode produk untuk menambah barang ke keranjang, atau gunakan **Cari Produk Manual** / tombol **+ Kasir** di katalog.
3. Buka tab **Kasir**, sesuaikan kuantitas dengan tombol `-` / `+` dan tambahkan **Diskon** jika diperlukan.
4. Tekan **Lanjut ke Pembayaran** → pilih metode **Tunai** (gunakan tombol uang cepat atau ketik nominal diterima) → tekan **Simpan Transaksi Tunai**.
5. Stok produk otomatis berkurang di Firestore secara *real-time*, nota tercatat di **Riwayat**, dan layar menampilkan **Nota Pembayaran** siap untuk transaksi berikutnya.

---

## Screenshot Halaman Fitur

### 1. Pembuka, Autentikasi & Koneksi Kasir

| Perkenalan (Onboarding) | Masuk Akun (Login) | Daftar Pemilik / Kasir | Antrean Undangan Kasir |
|---|---|---|---|
| ![Onboarding](docs/screenshots/01_onboarding.png) | ![Login](docs/screenshots/02_login.png) | ![Register](docs/screenshots/03_register.png) | ![Menunggu Undangan Kasir](docs/screenshots/04_cashier_pending.png) |

### 2. Beranda Pemilik, Beranda Kasir & Peringatan Stok

| Beranda Pemilik | Beranda Kasir | Pemberitahuan Stok | Kelola Kasir & Undangan |
|---|---|---|---|
| ![Beranda Pemilik](docs/screenshots/05_beranda_pemilik.png) | ![Beranda Kasir](docs/screenshots/06_beranda_kasir.png) | ![Pemberitahuan Stok](docs/screenshots/07_peringatan_stok.png) | ![Kelola Kasir](docs/screenshots/20_kelola_kasir.png) |

### 3. Katalog Produk, Formulir & Label Barcode

| Katalog Produk | Formulir & Barcode RG | Cetak Label Code128 PDF A4 |
|---|---|---|
| ![Katalog Produk](docs/screenshots/08_katalog_produk.png) | ![Formulir Produk](docs/screenshots/09_form_produk.png) | ![Cetak Label Barcode](docs/screenshots/10_cetak_label_barcode.png) |

### 4. Pemindai Barcode, Kasir & Pembayaran

| Pemindai Barcode | Cari Produk Manual | Keranjang Kasir | Pembayaran Tunai / QRIS | Nota Berhasil |
|---|---|---|---|---|
| ![Pemindai Barcode](docs/screenshots/11_pemindai_barcode.png) | ![Pencarian Manual](docs/screenshots/22_pencarian_manual.png) | ![Keranjang Kasir](docs/screenshots/12_kasir_keranjang.png) | ![Pembayaran](docs/screenshots/13_pembayaran.png) | ![Pembayaran Berhasil](docs/screenshots/14_pembayaran_berhasil.png) |

### 5. Monitor Toko 2.5D, Laporan, Statistik, AI & Pengaturan

| Monitor Toko 2.5D | Editor Tata Letak 2.5D | Riwayat & Laporan | Statistik Bento | Asisten AI IyanBoT | Pengaturan |
|---|---|---|---|---|---|
| ![Monitor 2.5D](docs/screenshots/17_monitor_25d.png) | ![Monitor Editor](docs/screenshots/18_monitor_editor.png) | ![Riwayat & Laporan](docs/screenshots/15_riwayat_laporan.png) | ![Statistik Bento](docs/screenshots/16_statistik_bento.png) | ![IyanBoT](docs/screenshots/19_chatbot_iyanbot.png) | ![Pengaturan](docs/screenshots/21_pengaturan.png) |

---

## Menjalankan & Rilis

- **Rilis APK Terbaru (`v0.2.0`):** tersedia di [GitHub Releases `v0.2.0`](https://github.com/ZeaLIsHere/ryangunshop/releases/tag/v0.2.0) (`app-release.apk`).
- **Build & Uji Lokal:** siapkan file `.env` di root proyek (jangan di-commit), lalu jalankan dari `mobile/`:

```bash
cd mobile
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter run --dart-define-from-file=../.env
```

- **Build APK & Web:**

```bash
cd mobile
flutter build apk --release --dart-define-from-file=../.env
flutter build web --dart-define-from-file=../.env
```

### Dokumentasi Teknis Terkait

- [AGENTS.md](AGENTS.md) — aturan kerja, arsitektur, dan konvensi proyek
- [PRODUCT.md](PRODUCT.md) — konteks produk, pengguna, dan batasan nyata
- [DESIGN.md](DESIGN.md) — sistem warna, tipografi, komponen, dan aturan UI
- [TEAM.md](TEAM.md) — pembagian kepemilikan berkas dan alur PR tim
- [PROGRESS.md](PROGRESS.md) — riwayat pengerjaan dan status fitur
- [docs/ui-flow.md](docs/ui-flow.md) · [docs/monitor-plan.md](docs/monitor-plan.md) · [docs/firebase-setup.md](docs/firebase-setup.md) · [docs/firestore-schema.md](docs/firestore-schema.md)
