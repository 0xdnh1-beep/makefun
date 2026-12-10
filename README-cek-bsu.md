# cek-bsu

Script Termux untuk cek status penerima Bantuan Subsidi Upah (BSU)
langsung via API Pos Indonesia — tanpa buka browser.

## Pakai di Termux

```sh
pkg install curl jq
curl -sL -o cek-bsu.sh https://raw.githubusercontent.com/0xdnh1-beep/makefun/main/cek-bsu.sh
chmod +x cek-bsu.sh
./cek-bsu.sh
```

Atau langsung jalan tanpa simpan file:

```sh
bash <(curl -sL https://raw.githubusercontent.com/0xdnh1-beep/makefun/main/cek-bsu.sh)
```

Nanti diminta ketik NIK (16 digit). Bisa juga langsung:

```sh
./cek-bsu.sh 3208xxxxxxxxxxxx
```

## Cara kerja

1. `POST https://www.posindonesia.co.id/api/bsu/submit`
   dengan body `{"nik":"...","turnstileToken":"..."}`
2. Kalau antrean penuh (HTTP 429 `RATE_LIMITED` + `retryAt`),
   script menunggu sampai waktu itu lalu mencoba lagi otomatis.
3. Kalau lolos, ambil hasil lewat
   `POST https://www.posindonesia.co.id/api/bsu/result`
   dengan body `{"token":"..."}`.

Hasil: `found` = terdaftar (tampilkan NIK + nama), selain itu =
belum terdaftar. NIK tidak disimpan di mana pun oleh script ini.
