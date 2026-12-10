#!/data/data/com.termux/files/usr/bin/bash
# ============================================================
# cek-bsu.sh — Cek Status Penerima BSU via API Pos Indonesia
# ------------------------------------------------------------
# Cara pakai di Termux:
#   pkg install curl jq        (jq opsional, tapi disarankan)
#   chmod +x cek-bsu.sh
#   ./cek-bsu.sh 3208xxxxxxxxxxxx
#   # atau tanpa argumen, nanti diminta ketik NIK:
#   ./cek-bsu.sh
#
# Cara kerja (meniru persis alur website resminya):
#   1. POST https://www.posindonesia.co.id/api/bsu/submit
#        body: {"nik":"...","turnstileToken":"..."}
#        -> kalau antrean penuh: HTTP 429 + {"error":"RATE_LIMITED",
#           "retryAt":<epoch milidetik>} -> script menunggu sampai
#           waktu itu, lalu mencoba lagi otomatis.
#        -> kalau lolos: {"token":"..."} (token hasil, 40-1024 karakter)
#   2. POST https://www.posindonesia.co.id/api/bsu/result
#        body: {"token":"..."}
#        -> {"status":"found","nik":"...","nama":"..."}  = TERDAFTAR
#        -> {"status":"<bukan found>"}                  = BELUM TERDAFTAR
#
# Catatan jujur soal token Turnstile:
#   Website memakai Cloudflare Turnstile, tapi tokennya dibuat
#   otomatis oleh browser (tidak perlu klik apa-apa). Saat script
#   ini dites, server menerima format token apa pun sampai ke
#   tahap antrean (HTTP 429), jadi belum bisa dipastikan apakah
#   server memvalidasi token itu ke Cloudflare atau tidak — karena
#   antreannya sedang penuh terus saat pengetesan. Kalau nanti
#   server menolak token, script akan menampilkan errornya dengan
#   jelas. Kamu bisa isi token asli dengan:
#     ./cek-bsu.sh <NIK> --token <token-asli>
#   atau lewat environment variable:
#     TURNSTILE_TOKEN=<token-asli> ./cek-bsu.sh <NIK>
#
# NIK TIDAK disimpan di mana pun oleh script ini.
# ============================================================

API="https://www.posindonesia.co.id"
UA="Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36"

# ---------- ambil NIK & token dari argumen ----------
NIK=""
TOKEN="${TURNSTILE_TOKEN:-}"
while [ $# -gt 0 ]; do
  case "$1" in
    --token) TOKEN="$2"; shift 2 ;;
    *) NIK="$1"; shift ;;
  esac
done

if [ -z "$NIK" ]; then
  printf "Masukkan 16 digit NIK sesuai e-KTP: "
  read -r NIK
fi

# hanya angka, tepat 16 digit (sama seperti validasi di website)
NIK="$(printf '%s' "$NIK" | tr -cd '0-9')"
if ! printf '%s' "$NIK" | grep -Eq '^[0-9]{16}$'; then
  echo "NIK harus berupa 16 digit angka."
  exit 1
fi

# Token placeholder kalau user tidak mengisi token sendiri.
# Formatnya meniru token Turnstile asli (awalan "0.").
if [ -z "$TOKEN" ]; then
  TOKEN="0.cek-bsu-termux-placeholder-token"
  echo "[info] Memakai token placeholder. Kalau server menolak, jalankan dengan --token <token asli>."
fi

# ---------- helper: ambil field JSON tanpa jq (fallback grep) ----------
json_get() { # $1 = json, $2 = nama field
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$1" | jq -r --arg k "$2" '.[$k] // empty' 2>/dev/null
  else
    printf '%s' "$1" | grep -o "\"$2\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" | head -1 | sed 's/.*"[[:space:]]*:[[:space:]]*"//; s/"$//'
    printf '%s' "$1" | grep -o "\"$2\"[[:space:]]*:[[:space:]]*[0-9]*" | head -1 | grep -o '[0-9]*$'
  fi
}

# pesan error versi website-nya sendiri
pesan_error() {
  case "$1" in
    INVALID_NIK)            echo "NIK harus berupa 16 digit angka." ;;
    INVALID_REQUEST)        echo "Format permintaan tidak valid. Silakan coba kembali." ;;
    INVALID_OR_EXPIRED_TOKEN) echo "Tautan hasil sudah tidak valid atau kedaluwarsa. Silakan masukkan NIK kembali." ;;
    RATE_LIMITED)           echo "Antrean sedang padat, silakan coba lagi beberapa saat." ;;
    *)                      echo "Sistem sedang sibuk, silakan coba beberapa saat lagi." ;;
  esac
}

# ---------- helper: POST JSON, pisahkan body & HTTP code ----------
# hasil: body di stdout baris 1..n-1, "HTTP:<kode>" di baris terakhir
post_json() { # $1 = path, $2 = body json
  curl -s -m 30 -A "$UA" \
    -H 'Content-Type: application/json' \
    -H 'Accept: application/json' \
    -H "Origin: $API" \
    -H "Referer: $API/id/cek-bsu" \
    -X POST --data "$2" "$API$1" -w '\nHTTP:%{http_code}'
}

# ---------- langkah 1: submit NIK, ulangi kalau kena antrean ----------
MAX_COBA=120   # ~ sampai antrean benar-benar longgar
COBA=0
TOKEN_HASIL=""

while [ "$COBA" -lt "$MAX_COBA" ]; do
  COBA=$((COBA + 1))
  echo "[percobaan $COBA] Mengirim NIK ke server Pos Indonesia..."

  RESP="$(post_json "/api/bsu/submit" "{\"nik\":\"$NIK\",\"turnstileToken\":\"$TOKEN\"}")"
  KODE="$(printf '%s' "$RESP" | tail -n 1 | sed 's/HTTP://')"
  BODY="$(printf '%s' "$RESP" | sed '$d')"

  if [ "$KODE" = "200" ]; then
    TOKEN_HASIL="$(json_get "$BODY" "token")"
    if [ -n "$TOKEN_HASIL" ]; then
      echo "[ok] Server menerima, lanjut ambil hasil..."
      break
    fi
    echo "[gagal] Server jawab 200 tapi tidak ada token hasil."
    echo "$BODY"
    exit 1
  fi

  ERR="$(json_get "$BODY" "error")"
  if [ "$KODE" = "429" ] || [ "$ERR" = "RATE_LIMITED" ]; then
    RETRY_AT="$(json_get "$BODY" "retryAt")"
    TUNGGU=25
    if [ -n "$RETRY_AT" ]; then
      SEKARANG_MS="$(date +%s%3N 2>/dev/null || echo $(( $(date +%s) * 1000 )))"
      SISA_MS=$((RETRY_AT - SEKARANG_MS))
      [ "$SISA_MS" -gt 1000 ] && TUNGGU=$(( (SISA_MS + 999) / 1000 ))
    fi
    [ "$TUNGGU" -lt 5 ] && TUNGGU=5
    echo "[antrean penuh] $(pesan_error RATE_LIMITED)"
    echo "[tunggu] Coba lagi dalam $TUNGGU detik... (percobaan $COBA/$MAX_COBA)"
    sleep "$TUNGGU"
    continue
  fi

  echo "[gagal] HTTP $KODE — $(pesan_error "$ERR")"
  echo "Respon server: $BODY"
  exit 1
done

if [ -z "$TOKEN_HASIL" ]; then
  echo "[gagal] Antrean tidak longgar setelah $MAX_COBA percobaan. Coba lagi nanti."
  exit 1
fi

# ---------- langkah 2: ambil hasil dengan token ----------
RESP="$(post_json "/api/bsu/result" "{\"token\":\"$TOKEN_HASIL\"}")"
KODE="$(printf '%s' "$RESP" | tail -n 1 | sed 's/HTTP://')"
BODY="$(printf '%s' "$RESP" | sed '$d')"

if [ "$KODE" != "200" ]; then
  ERR="$(json_get "$BODY" "error")"
  echo "[gagal] HTTP $KODE — $(pesan_error "$ERR")"
  echo "Respon server: $BODY"
  exit 1
fi

STATUS="$(json_get "$BODY" "status")"
NAMA="$(json_get "$BODY" "nama")"
NIK_HASIL="$(json_get "$BODY" "nik")"

echo
echo "======================================"
if [ "$STATUS" = "found" ]; then
  echo "DATA BSU DITEMUKAN"
  echo "--------------------------------------"
  echo "NIK  : ${NIK_HASIL:-$NIK}"
  echo "Nama : ${NAMA:-(-)}"
  echo "--------------------------------------"
  echo "Anda terdaftar sebagai penerima BSU melalui Pos Indonesia."
  echo "Silakan datang langsung (tidak dapat diwakili) ke Kantor Pos"
  echo "terdekat dengan membawa KTP dan kartu BPJS Ketenagakerjaan."
else
  echo "BELUM TERDAFTAR"
  echo "--------------------------------------"
  echo "Saat ini NIK Anda belum terdaftar sebagai penerima BSU"
  echo "melalui Pos Indonesia. Silakan cek secara berkala."
fi
echo "======================================"
