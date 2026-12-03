# Seed katalog per toko

`seed_store.mjs` menyiapkan **24 produk contoh** untuk satu toko owner yang sudah
terdaftar di Firebase Auth/Firestore. Tidak ada nota atau pembayaran contoh yang
dibuat. Seed hanya untuk toko baru yang katalog produknya kosong, atau untuk
melanjutkan seed yang sama setelah proses terputus.

Jalankan dari akar repository dengan Node.js 18 atau lebih baru:

```powershell
node backend/seed_store.mjs --store-id=ID_TOKO --owner-uid=UID_OWNER
```

Perintah tersebut hanya menampilkan rencana lokal dan tidak mengakses jaringan.
`ID_TOKO` diambil dari `activeStoreId` profil owner (`users/{uid}`), bukan nama
toko yang terlihat di layar. Periksa bahwa proyek Firebase yang dituju memang
`iyangunshop` sebelum menjalankan apply.

Untuk menulis dengan kredensial OAuth yang sah pada komputer operator:

```powershell
$env:FIRESTORE_ACCESS_TOKEN = (gcloud auth print-access-token)
node backend/seed_store.mjs --store-id=ID_TOKO --owner-uid=UID_OWNER --apply
Remove-Item Env:FIRESTORE_ACCESS_TOKEN
```

Jangan masukkan token ke chat, argumen CLI, berkas repository, atau tangkapan
layar. Tool memeriksa profil `users/{uid}`, dokumen `stores/{storeId}`, dan
keanggotaan owner yang aktif sebelum menulis. Seluruh katalog diperiksa untuk
menolak produk nyata atau seed berbeda; setiap produk dibuat dengan syarat
`exists: false`, lalu dibaca ulang. Jika proses terputus, jalankan perintah
yang sama lagi. Status berhasil hanya keluar sesudah 24 produk terbaca ulang.

Tool ini adalah operasi admin manual; token OAuth dapat memiliki izin yang
melampaui Firestore Rules, sehingga cocoknya ID toko dan UID owner wajib dicek
operator. Seed tidak otomatis berjalan saat registrasi akun. Tidak ada akses
live Firestore maupun penulisan cloud yang dilakukan dalam PR ini.

Uji lokal:

```powershell
node --test backend/seed_store.test.mjs
```
