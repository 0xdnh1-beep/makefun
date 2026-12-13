#!/data/data/com.termux/files/usr/bin/bash
# ============================================================
# scrape-bot-telegram.sh — Scrape isi/profile bot Telegram
# ------------------------------------------------------------
# Cara pakai di Termux:
#   pkg install python curl
#   bash <(curl -sL https://raw.githubusercontent.com/0xdnh1-beep/makefun/main/scrape-bot-telegram.sh)
#
# Yang di-scrape:
#   TANPA token (data publik dari halaman t.me/<username>):
#     - nama bot, deskripsi, URL foto profil
#   DENGAN token (dari @BotFather -> /mybots -> API Token):
#     - getMe            : id, nama, username, kemampuan bot
#     - getMyName / getMyDescription / getMyShortDescription
#     - getMyCommands    : daftar perintah /menu bot
#     - getChatMenuButton: tombol menu bot
#     - getWebhookInfo   : webhook terpasang atau tidak
#     - getUpdates       : isi inbox (pesan yang masuk & belum dibaca)
#   Semua hasil disimpan ke file scrape-<username>.json
#   (bisa jadi backup konfigurasi bot).
#
# Token diminta saat script jalan, TIDAK disimpan di mana pun.
# ============================================================

if ! command -v python3 >/dev/null 2>&1; then
  echo "Butuh python3. Install dulu: pkg install python"
  exit 1
fi

export BOT_TOKEN="${BOT_TOKEN:-}"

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

UA = {"User-Agent": "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36"}


def ambil_url(url, data=None, timeout=30):
    headers = dict(UA)
    body = None
    if data is not None:
        body = json.dumps(data).encode()
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=body, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, r.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace")
    except Exception as e:
        return 0, f"gagal konek: {e}"


def scrape_publik(username):
    """Scrape halaman publik t.me/<username>."""
    url = f"https://t.me/{username}"
    code, page = ambil_url(url)
    hasil = {"url": url, "http": code}
    if code != 200:
        hasil["error"] = "halaman tidak bisa dibuka"
        return hasil

    def og(prop):
        m = re.search(rf'<meta property="og:{prop}" content="([^"]*)"', page)
        return html.unescape(m.group(1)).strip() if m else ""

    def div(cls):
        m = re.search(rf'<div class="{cls}"[^>]*>(.*?)</div>', page, flags=re.S)
        if not m:
            return ""
        teks = re.sub(r"<[^>]+>", "", m.group(1))
        return html.unescape(teks).strip()

    hasil["nama"] = div("tgme_page_title") or og("title")
    hasil["deskripsi"] = div("tgme_page_description") or og("description")
    hasil["foto"] = og("image")
    return hasil


def panggil_api(token, method, params=""):
    url = f"https://api.telegram.org/bot{token}/{method}{params}"
    code, teks = ambil_url(url)
    try:
        return code, json.loads(teks)
    except Exception:
        return code, {"ok": False, "description": teks[:200]}


def scrape_dengan_token(token):
    hasil = {}
    for method in ("getMe", "getMyName", "getMyDescription",
                   "getMyShortDescription", "getMyCommands",
                   "getChatMenuButton", "getWebhookInfo"):
        code, res = panggil_api(token, method)
        hasil[method] = res.get("result") if res.get("ok") else {
            "error_http": code, "description": res.get("description")}
    # isi inbox: pesan yang masuk dan belum dibaca bot
    code, res = panggil_api(token, "getUpdates", "?limit=100&timeout=0")
    if res.get("ok"):
        hasil["inbox_getUpdates"] = res.get("result", [])
    else:
        hasil["inbox_getUpdates"] = {
            "error_http": code, "description": res.get("description")}
    return hasil


def ringkasan(username, publik, api):
    print("\n" + "=" * 50)
    print(f"HASIL SCRAPE @{username}")
    print("=" * 50)
    print(f"Nama       : {publik.get('nama') or '-'}")
    print(f"Deskripsi  : {publik.get('deskripsi') or '-'}")
    print(f"Foto       : {publik.get('foto') or '-'}")
    if not api:
        print("\n(Tanpa token, cuma data publik di atas yang bisa diambil.)")
        return
    me = api.get("getMe") or {}
    if "id" in me:
        print(f"ID bot     : {me.get('id')}")
        print(f"Username   : @{me.get('username')}")
    desc = (api.get("getMyDescription") or {}).get("description")
    if desc:
        print(f"Deskripsi bot (dari API): {desc}")
    cmds = api.get("getMyCommands")
    if isinstance(cmds, list) and cmds:
        print("\nPerintah /menu bot:")
        for c in cmds:
            print(f"  /{c.get('command')} — {c.get('description')}")
    elif isinstance(cmds, list):
        print("\nPerintah /menu bot: (kosong, belum diatur)")
    hook = api.get("getWebhookInfo") or {}
    if "url" in hook:
        print(f"\nWebhook    : {hook.get('url') or '(tidak ada, mode polling)'}")
        print(f"Update nyangkut: {hook.get('pending_update_count')}")
    inbox = api.get("inbox_getUpdates")
    if isinstance(inbox, list):
        print(f"\nIsi inbox  : {len(inbox)} pesan belum dibaca")
        for u in inbox[:20]:
            msg = u.get("message") or u.get("edited_message") or {}
            dari = msg.get("from", {})
            teks = msg.get("text") or msg.get("caption") or "(bukan teks)"
            print(f"  - {dari.get('first_name','?')} (@{dari.get('username','-')}): {teks}")
    elif isinstance(inbox, dict):
        print(f"\nIsi inbox  : gagal ({inbox.get('description')})")


def main():
    print("=== SCRAPE BOT TELEGRAM ===")
    username = input("Username bot (tanpa @) [Shopee8DevsBot]: ").strip().lstrip("@")
    username = username or "Shopee8DevsBot"

    print(f"\n[1/2] Scrape halaman publik t.me/{username} ...")
    publik = scrape_publik(username)

    token = os.environ.get("BOT_TOKEN", "").strip()
    if not token:
        token = getpass.getpass(
            "[2/2] Token bot dari @BotFather (Enter kalau tidak ada): ").strip()

    api = None
    if token:
        print("Scrape lewat Bot API ...")
        api = scrape_dengan_token(token)
        me = api.get("getMe") or {}
        if "id" not in me:
            print(f"\n[gagal] Token ditolak: {me.get('description')}")
            print("Ambil token yang benar di @BotFather -> /mybots -> API Token.")
            api = None
    else:
        print("[2/2] Tanpa token, lewati Bot API.")

    ringkasan(username, publik, api)

    berkas = f"scrape-{username}.json"
    with open(berkas, "w", encoding="utf-8") as f:
        json.dump({"username": username, "publik": publik, "api": api},
                  f, ensure_ascii=False, indent=2)
    print(f"\nHasil lengkap disimpan ke: {berkas}")


if __name__ == "__main__":
    main()
PYEOF

python3 "$TMP_PY"
