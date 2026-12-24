#!/usr/bin/env python3
"""Monitor public Telegram channels for new .ipa posts and notify a private
channel via a bot. No Telegram user account / session is involved: source
channels are read through their public preview pages (https://t.me/s/<name>),
and notifications are sent with the Bot API.

Config: config.json  {"channels": ["ae86_ok"], "extensions": [".ipa"]}
State:  state.json   {"last_id": {"ae86_ok": 6686}, "apps": {...}}
Env:    BOT_TOKEN, CHANNEL_ID  (GitHub Secrets)
        DRY_RUN=1              (print instead of sending)
"""
import html
import json
import os
import re
import sys
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent
UA = {"User-Agent": "Mozilla/5.0 (compatible; tg-ipa-notify/1.0)"}


def load_json(name, default):
    p = ROOT / name
    if p.exists():
        return json.loads(p.read_text(encoding="utf-8"))
    return default


def fetch_preview(channel):
    url = f"https://t.me/s/{channel}"
    req = urllib.request.Request(url, headers=UA)
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8", "replace")


def parse_posts(page, channel):
    """Return [{id, files:[{name,size}], text}] from a t.me/s/ page."""
    posts = []
    # Each message block carries data-post="<channel>/<id>"
    blocks = re.split(r'data-post="', page)[1:]
    for block in blocks:
        m = re.match(r'([^"/]+)/(\d+)"', block)
        if not m or m.group(1).lower() != channel.lower():
            continue
        msg_id = int(m.group(2))
        files = []
        for title, extra in re.findall(
            r'tgme_widget_message_document_title[^>]*>(.*?)</div>\s*'
            r'<div class="tgme_widget_message_document_extra[^>]*>(.*?)</div>',
            block, re.S,
        ):
            name = html.unescape(re.sub(r"<[^>]+>", "", title)).strip()
            size = html.unescape(re.sub(r"<[^>]+>", "", extra)).strip()
            if name:
                files.append({"name": name, "size": size})
        if files:
            posts.append({"id": msg_id, "files": files})
    # de-dupe by id, keep order
    seen, out = set(), []
    for p in posts:
        if p["id"] not in seen:
            seen.add(p["id"])
            out.append(p)
    return out


def app_key(filename):
    """Rough app identity from filename: strip version-ish suffixes."""
    stem = re.sub(r"\.ipa$", "", filename, flags=re.I)
    stem = re.sub(r"[-_ ]?v?\d+(\.\d+){1,3}.*$", "", stem)
    stem = re.sub(r"[-_ ]?(发烫修复版|修复版|最新版|正式版|测试版).*$", "", stem)
    return stem.strip().lower() or filename.lower()


def send_bot(text):
    if os.environ.get("DRY_RUN"):
        print("[dry-run]", text)
        return
    token = os.environ["BOT_TOKEN"]
    chat_id = os.environ["CHANNEL_ID"]
    data = urllib.parse.urlencode({
        "chat_id": chat_id,
        "text": text,
        "disable_web_page_preview": "true",
    }).encode()
    req = urllib.request.Request(
        f"https://api.telegram.org/bot{token}/sendMessage", data=data)
    with urllib.request.urlopen(req, timeout=30) as r:
        resp = json.loads(r.read())
    if not resp.get("ok"):
        raise RuntimeError(f"Bot API error: {resp}")


def main():
    config = load_json("config.json", {"channels": [], "extensions": [".ipa"]})
    state = load_json("state.json", {"last_id": {}, "apps": {}})
    exts = tuple(e.lower() for e in config.get("extensions", [".ipa"]))
    first_run = not state["last_id"]
    new_count = 0

    for channel in config["channels"]:
        page = fetch_preview(channel)
        posts = parse_posts(page, channel)
        if not posts:
            print(f"{channel}: no file posts found (page layout changed?)",
                  file=sys.stderr)
            continue
        last_seen = state["last_id"].get(channel, 0)
        fresh = [p for p in posts if p["id"] > last_seen]
        state["last_id"][channel] = max(p["id"] for p in posts)

        for post in fresh:
            for f in post["files"]:
                if not f["name"].lower().endswith(exts):
                    continue
                key = app_key(f["name"])
                known = key in state["apps"]
                if first_run:
                    state["apps"][key] = f["name"]
                    continue
                tag = "更新" if known else "新应用"
                text = (
                    f"📱 {tag} IPA\n"
                    f"{f['name']}（{f['size']}）\n"
                    f"来源：@{channel}\n"
                    f"https://t.me/{channel}/{post['id']}"
                )
                send_bot(text)
                state["apps"][key] = f["name"]
                new_count += 1

    if first_run and not os.environ.get("DRY_RUN"):
        chans = "、".join("@" + c for c in config["channels"])
        send_bot(f"✅ IPA 监控已开始：{chans}\n之后有新 .ipa 会发到这里。")

    (ROOT / "state.json").write_text(
        json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"done, notified {new_count} new IPA post(s)")


if __name__ == "__main__":
    main()
