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


def bot_api(method, params):
    token = os.environ["BOT_TOKEN"]
    data = urllib.parse.urlencode(params).encode()
    req = urllib.request.Request(
        f"https://api.telegram.org/bot{token}/{method}", data=data)
    with urllib.request.urlopen(req, timeout=30) as r:
        resp = json.loads(r.read())
    if not resp.get("ok"):
        raise RuntimeError(f"Bot API {method} error: {resp}")
    return resp.get("result")


def send_bot(text):
    if os.environ.get("DRY_RUN"):
        print("[dry-run]", text)
        return -1
    result = bot_api("sendMessage", {
        "chat_id": os.environ["CHANNEL_ID"],
        "text": text,
        "disable_web_page_preview": "true",
    })
    return result["message_id"]


def copy_post(channel, post_id):
    """Copy the original post (file + caption) into the private channel.
    Returns the new message_id, or None if Telegram refuses (e.g. the bot
    cannot access the source). No file-size limit applies to copies."""
    if os.environ.get("DRY_RUN"):
        print(f"[dry-run] copyMessage @{channel}/{post_id}")
        return -1
    result = bot_api("copyMessage", {
        "chat_id": os.environ["CHANNEL_ID"],
        "from_chat_id": f"@{channel}",
        "message_id": post_id,
    })
    return result["message_id"]


def delete_post(message_id):
    if os.environ.get("DRY_RUN"):
        print(f"[dry-run] deleteMessage {message_id}")
        return
    try:
        bot_api("deleteMessage", {
            "chat_id": os.environ["CHANNEL_ID"],
            "message_id": message_id,
        })
    except Exception as e:  # old copy may already be gone; not fatal
        print(f"delete {message_id} failed: {e}", file=sys.stderr)


def write_page(state):
    """Render docs/index.html: latest IPA per app, newest first."""
    import datetime
    items = sorted(state["catalog"].values(),
                   key=lambda x: x["post_id"], reverse=True)
    now = datetime.datetime.now(
        datetime.timezone(datetime.timedelta(hours=8))).strftime("%Y-%m-%d %H:%M")
    cards = []
    for it in items:
        url = f"https://t.me/{it['channel']}/{it['post_id']}"
        cards.append(
            '<a class="card" href="{url}">'
            '<div class="name">{name}</div>'
            '<div class="meta">{size} · @{channel} · 点开下载</div></a>'.format(
                url=html.escape(url),
                name=html.escape(it["file"]),
                size=html.escape(it["size"]),
                channel=html.escape(it["channel"]),
            ))
    page = f"""<!DOCTYPE html>
<html lang="zh"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>IPA 最新版</title>
<style>
body{{font-family:-apple-system,sans-serif;background:#0f1115;color:#eee;
margin:0;padding:16px}}
h1{{font-size:20px;margin:4px 0 2px}}
.sub{{color:#8a8f98;font-size:13px;margin-bottom:14px}}
.card{{display:block;background:#1a1d24;border-radius:14px;padding:14px 16px;
margin-bottom:10px;color:#eee;text-decoration:none}}
.card:active{{background:#232733}}
.name{{font-size:15px;font-weight:600;word-break:break-all}}
.meta{{color:#8a8f98;font-size:13px;margin-top:4px}}
</style></head><body>
<h1>IPA 最新版</h1>
<div class="sub">每个 App 只显示最新版 · 更新于 {now}（北京时间）· 每 15 分钟自动检查</div>
{''.join(cards) if cards else '<div class="sub">暂无</div>'}
</body></html>
"""
    docs = ROOT / "docs"
    docs.mkdir(exist_ok=True)
    (docs / "index.html").write_text(page, encoding="utf-8")


def main():
    config = load_json("config.json", {"channels": [], "extensions": [".ipa"]})
    state = load_json("state.json", {"last_id": {}, "apps": {}})
    state.setdefault("posted", {})  # app_key -> message_id in private channel
    state.setdefault("catalog", {})  # app_key -> latest post info for the page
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

        # Catalog: latest post per app from everything currently visible,
        # so the web page is seeded even for posts seen before it existed.
        for post in posts:
            for f in post["files"]:
                if not f["name"].lower().endswith(exts):
                    continue
                key = app_key(f["name"])
                cur = state["catalog"].get(key)
                if not cur or post["id"] >= cur["post_id"]:
                    state["catalog"][key] = {
                        "file": f["name"], "size": f["size"],
                        "channel": channel, "post_id": post["id"],
                    }
                    state["apps"][key] = f["name"]

        for post in fresh:
            ipa_files = [f for f in post["files"]
                         if f["name"].lower().endswith(exts)]
            if not ipa_files:
                continue
            if first_run:
                for f in ipa_files:
                    state["apps"][app_key(f["name"])] = f["name"]
                continue
            # Copy the original post (file itself) into the private channel,
            # then delete each app's previous copy so only the latest stays.
            try:
                new_mid = copy_post(channel, post["id"])
            except Exception as e:
                print(f"copy @{channel}/{post['id']} failed: {e}",
                      file=sys.stderr)
                new_mid = None
            for f in ipa_files:
                key = app_key(f["name"])
                if new_mid is None:
                    tag = "更新" if key in state["apps"] else "新应用"
                    new_mid = send_bot(
                        f"📱 {tag} IPA\n"
                        f"{f['name']}（{f['size']}）\n"
                        f"来源：@{channel}\n"
                        f"https://t.me/{channel}/{post['id']}"
                    )
                    old_mid = state["posted"].get(key)
                    if old_mid and old_mid != new_mid:
                        delete_post(old_mid)
                    state["posted"][key] = new_mid
                else:
                    old_mid = state["posted"].get(key)
                    if old_mid and old_mid != new_mid:
                        delete_post(old_mid)
                    state["posted"][key] = new_mid
                state["apps"][key] = f["name"]
                new_count += 1

    if first_run and not os.environ.get("DRY_RUN"):
        chans = "、".join("@" + c for c in config["channels"])
        send_bot(f"✅ IPA 监控已开始：{chans}\n之后有新 .ipa 会发到这里。")

    write_page(state)
    (ROOT / "state.json").write_text(
        json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"done, notified {new_count} new IPA post(s)")


if __name__ == "__main__":
    main()
