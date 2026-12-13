#!/data/data/com.termux/files/usr/bin/bash
# ============================================================
# test-bot-telegram.sh — Tes & scrape isi bot Telegram
# ------------------------------------------------------------
# Cara pakai di Termux:
#   pkg install python curl
#   bash <(curl -sL https://raw.githubusercontent.com/0xdnh1-beep/makefun/main/test-bot-telegram.sh)
#
# Menu:
#   1) Cek bot hidup (getMe) — nama, username, id bot
#   2) Scrape isi inbox bot (getUpdates) — pesan yang masuk ke bot
#      PERINGATAN: kalau bot lagi jalan (polling), menu ini bisa
#      konflik (error 409) dan/atau "mencuri" pesan yang harusnya
#      dibaca bot. Pakai cuma buat tes sebentar.
#   3) Scrape channel publik (t.me/s/<username>) — tanpa token,
#      ambil teks pesan-pesan terakhir dari channel publik.
#   4) Kirim pesan tes dari bot ke chat ID tertentu.
#
# Token bot diminta saat script jalan (input disembunyikan),
# TIDAK disimpan di file mana pun. Jangan taruh token asli
# di script/repo publik!
# ============================================================

if ! command -v python3 >/dev/null 2>&1; then
  echo "Butuh python3. Install dulu: pkg install python"
  exit 1
fi

# Token bisa dari environment variable BOT_TOKEN, kalau tidak ada
# nanti diminta di dalam script (input tersembunyi).
export BOT_TOKEN="${BOT_TOKEN:-}"

# Tulis kode Python ke file sementara supaya stdin tetap bebas
# buat input menu/token (heredoc langsung akan "mencuri" stdin).
TMP_PY="$(mktemp)"
trap 'rm -f "$TMP_PY"' EXIT
cat > "$TMP_PY" <<'PYEOF'
import getpass
import html
import json
import os
import re
import sys
import urllib.error
import urllib.request

API = "https://api.telegram.org/bot{token}/{method}"
UA = {"User-Agent": "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36"}


def http_json(url, data=None, timeout=30):
    body = None
    headers = dict(UA)
    if data is not None:
        body = json.dumps(data).encode()
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=body, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, json.loads(r.read().decode("utf-8", "replace"))
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read().decode("utf-8", "replace"))
        except Exception:
            return e.code, {"ok": False, "description": str(e)}
    except Exception as e:
        return 0, {"ok": False, "description": f"gagal konek: {e}"}


def minta_token():
    token = os.environ.get("BOT_TOKEN", "").strip()
    if not token:
        token = getpass.getpass("Masukkan token bot Telegram (dari @BotFather): ").strip()
    if not token or ":" not in token:
        print("Token kosong / format salah. Token bot formatnya: 123456789:AAE....")
        sys.exit(1)
    return token


def menu_cek_bot(token):
    code, res = http_json(API.format(token=token, method="getMe"))
    if res.get("ok"):
        b = res["result"]
        print("\n=== BOT HIDUP ===")
        print(f"Nama     : {b.get('first_name')}")
        print(f"Username : @{b.get('username')}")
        print(f"ID       : {b.get('id')}")
        print(f"Bisa masuk grup : {b.get('can_join_groups')}")
        print(f"Baca semua pesan grup : {b.get('can_read_all_group_messages')}")
    else:
        print(f"\n[gagal] HTTP {code} — {res.get('description')}")
        if code == 401:
            print("Token salah / sudah di-revoke. Cek lagi token dari @BotFather.")


def menu_scrape_inbox(token):
    print("\nPERINGATAN: kalau bot kamu lagi jalan (polling), ambil update dari")
    print("sini bisa konflik (409) dan pesan bisa 'kecuri' dari bot.")
    jawab = input("Lanjut? (y/n): ").strip().lower()
    if jawab != "y":
        return
    code, res = http_json(API.format(token=token, method="getUpdates") + "?limit=20&timeout=0")
    if not res.get("ok"):
        print(f"\n[gagal] HTTP {code} — {res.get('description')}")
        if code == 409:
            print("Itu tandanya bot lagi polling di tempat lain (mis. gateway Hermes).")
            print("Matikan dulu bot-nya kalau mau scrape inbox dari sini.")
        return
    updates = res.get("result", [])
    if not updates:
        print("\nInbox kosong — tidak ada pesan yang belum dibaca bot.")
        print("(Pesan yang sudah dibaca bot memang tidak muncul lagi di sini.)")
        return
    print(f"\n=== ISI INBOX BOT ({len(updates)} update) ===")
    for u in updates:
        msg = u.get("message") or u.get("edited_message") or {}
        dari = msg.get("from", {})
        chat = msg.get("chat", {})
        teks = msg.get("text") or msg.get("caption") or "(bukan teks: foto/stiker/dll)"
        print(f"- update_id={u.get('update_id')} | dari: {dari.get('first_name','?')} "
              f"(@{dari.get('username','-')}, id={dari.get('id','?')}) | "
              f"chat_id={chat.get('id','?')} ({chat.get('type','?')})")
        print(f"  isi: {teks}")


def menu_scrape_channel():
    nama = input("\nUsername channel publik (tanpa @), mis. telegram: ").strip().lstrip("@")
    if not nama:
        print("Username kosong.")
        return
    url = f"https://t.me/s/{nama}"
    req = urllib.request.Request(url, headers=UA)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            page = r.read().decode("utf-8", "replace")
    except Exception as e:
        print(f"[gagal] tidak bisa buka {url}: {e}")
        return
    # teks pesan di halaman preview publik ada di div tgme_widget_message_text
    blok = re.findall(
        r'<div class="tgme_widget_message_text[^"]*"[^>]*>(.*?)</div>',
        page, flags=re.S)
    if not blok:
        print(f"\nTidak ketemu pesan di {url}.")
        print("Channel-nya mungkin privat, atau username-nya salah.")
        return
    print(f"\n=== ISI CHANNEL @{nama} ({len(blok)} pesan terakhir) ===")
    for i, b in enumerate(blok[-20:], 1):
        teks = re.sub(r"<br\s*/?>", "\n", b)
        teks = re.sub(r"<[^>]+>", "", teks)
        teks = html.unescape(teks).strip()
        print(f"\n[{i}] {teks}")


def menu_kirim_tes(token):
    chat_id = input("\nChat ID tujuan (angka, mis. ID Telegram kamu): ").strip()
    teks = input("Isi pesan tes [halo, ini tes dari script]: ").strip() \
        or "halo, ini tes dari script"
    if not chat_id:
        print("Chat ID kosong.")
        return
    code, res = http_json(API.format(token=token, method="sendMessage"),
                          {"chat_id": chat_id, "text": teks})
    if res.get("ok"):
        print("\n[ok] Pesan tes terkirim.")
    else:
        print(f"\n[gagal] HTTP {code} — {res.get('description')}")
        print("Catatan: bot cuma bisa kirim ke user yang pernah chat duluan ke bot.")


def main():
    print("=== TEST & SCRAPE BOT TELEGRAM ===")
    print("1) Cek bot hidup (getMe)")
    print("2) Scrape isi inbox bot (getUpdates)")
    print("3) Scrape channel publik (t.me/s/...) — tanpa token")
    print("4) Kirim pesan tes dari bot")
    pilihan = input("Pilih menu (1-4): ").strip()

    if pilihan == "3":
        menu_scrape_channel()
        return
    if pilihan not in ("1", "2", "4"):
        print("Pilihan tidak dikenal.")
        return

    token = minta_token()
    if pilihan == "1":
        menu_cek_bot(token)
    elif pilihan == "2":
        menu_scrape_inbox(token)
    elif pilihan == "4":
        menu_kirim_tes(token)


if __name__ == "__main__":
    main()
PYEOF

python3 "$TMP_PY"
