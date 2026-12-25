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
        dm = re.search(r'datetime="([^"]+)"', block)
        photos = re.findall(
            r"tgme_widget_message_photo_wrap[^>]*"
            r"background-image:url\('([^']+)'\)", block)
        if files or photos:
            posts.append({"id": msg_id, "files": files,
                          "photo": photos[0] if photos else "",
                          "date": dm.group(1) if dm else ""})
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




# Hand-checked corrections: search matching gets these wrong.
OVERRIDES = {
    "x_twitter": {
        "icon": "https://is1-ssl.mzstatic.com/image/thumb/Purple211/v4/d3/48/49/d3484936-afa9-2221-710e-468a8ce83cc0/ProductionAppIcon-0-0-1x_U007emarketing-0-8-0-85-220.png/100x100bb.jpg",
        "official": "https://apps.apple.com/us/app/x/id333903271",
        "official_kind": "App Store",
    },
    # Real Filza is not on the App Store; search hits a lookalike.
    "filza": {"official": "", "official_kind": ""},
    "filza_hidden": {"official": "", "official_kind": ""},
}

def _norm(s):
    return re.sub(r"[^0-9a-z\u4e00-\u9fff]", "", s.lower())


def fetch_icon(name):
    """Real app icon from the App Store search API, matched by name."""
    for country in ("CN", "US"):
        for term in (name.split("_")[0], name, name.replace("_", " ")):
            url = "https://itunes.apple.com/search?" + urllib.parse.urlencode(
                {"term": term, "entity": "software", "limit": 5,
                 "country": country})
            try:
                req = urllib.request.Request(url, headers=UA)
                with urllib.request.urlopen(req, timeout=15) as r:
                    results = json.loads(r.read()).get("results", [])
            except Exception:
                continue
            for res in results:
                track = _norm(res.get("trackName", ""))
                base = _norm(name.split("_")[0])
                if track.startswith(base) or base in track:
                    return (res.get("artworkUrl100", ""),
                            res.get("trackViewUrl", ""))
    return ("", "")



def fetch_github(name):
    """Open-source repo whose name matches the app; return Releases URL."""
    base = name.split("_")[0]
    url = "https://api.github.com/search/repositories?" + urllib.parse.urlencode(
        {"q": base, "per_page": 10})
    try:
        req = urllib.request.Request(url, headers={
            **UA, "Accept": "application/vnd.github+json"})
        with urllib.request.urlopen(req, timeout=15) as r:
            items = json.loads(r.read()).get("items", [])
    except Exception:
        return ""
    for it in items:
        if _norm(it.get("name", "")) == _norm(base):
            return it["html_url"] + "/releases"
    return ""


def _display_name(filename):
    stem = re.sub(r"\.ipa$", "", filename, flags=re.I)
    stem = re.sub(r"[-_ ]?v?\d+(\.\d+){1,3}.*$", "", stem)
    return stem.strip(" -_") or filename


def _version(filename):
    m = re.search(r"v?(\d+(\.\d+){1,3})", filename)
    return "v" + m.group(1) if m else ""


def _hue(text):
    return sum(text.encode()) * 37 % 360


def fetch_oss(state):
    """Open-source apps tracked directly from each author's GitHub repo.

    The app list lives in apps.json (name/subtitle/icon/repo + seed data).
    Each run refreshes the 40 least-recently-checked repos via the GitHub
    Releases API and caches results in state["oss"], so all 145 repos are
    rechecked roughly every hour without hitting API rate limits.
    """
    import datetime
    apps = load_json("apps.json", [])
    cache = state.setdefault("oss", {})
    token = os.environ.get("GITHUB_TOKEN", "")
    headers = {**UA, "Accept": "application/vnd.github+json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    order = sorted(apps, key=lambda a: cache.get(a["repo"], {}).get("checked", ""))
    for app in order[:40]:
        repo = app["repo"]
        url = f"https://api.github.com/repos/{repo}/releases/latest"
        try:
            req = urllib.request.Request(url, headers=headers)
            with urllib.request.urlopen(req, timeout=10) as r:
                rel = json.loads(r.read())
        except Exception as e:
            print(f"oss {repo} failed: {e}", file=sys.stderr)
            if "403" in str(e) or "429" in str(e):
                break  # rate limited; keep seed/cache data this run
            cache.setdefault(repo, {})["checked"] = now
            continue
        ipa = [a for a in rel.get("assets", [])
               if a["name"].lower().endswith(".ipa")]
        if not ipa:
            cache.setdefault(repo, {})["checked"] = now
            continue
        # Prefer the asset whose name matches the previously known file.
        prev = cache.get(repo, {}).get("download", app["download"])
        prev_name = prev.rsplit("/", 1)[-1]
        asset = next((a for a in ipa if a["name"] == prev_name), ipa[0])
        cache[repo] = {
            "version": (rel.get("tag_name") or "").lstrip("v"),
            "date": rel.get("published_at", ""),
            "size": asset.get("size", 0),
            "download": asset.get("browser_download_url", ""),
            "checked": now,
        }
    out = []
    for app in apps:
        c = cache.get(app["repo"], {})
        size = c.get("size", app["size"]) or 0
        out.append({
            "name": app["name"], "subtitle": app["subtitle"],
            "icon": app["icon"],
            "version": c.get("version", app["version"]),
            "date": c.get("date", app["date"]),
            "size": f"{size / 1048576:.1f} MB" if size else "",
            "download": c.get("download", app["download"]),
            "min_os": app["min_os"],
            "repo": f"https://github.com/{app['repo']}",
        })
    return out


def _fmt_date(raw):
    import datetime
    if not raw:
        return ""
    try:
        dt = datetime.datetime.fromisoformat(
            raw.replace("Z", "+00:00")).astimezone(
                datetime.timezone(datetime.timedelta(hours=8)))
        return dt.strftime("%m-%d %H:%M")
    except ValueError:
        return raw[:10]


def _sort_key(raw):
    return raw or ""


def write_page(state, alt_apps):
    """Render docs/index.html: Telegram channel + AltGallery, newest first."""
    import datetime
    now = datetime.datetime.now(
        datetime.timezone(datetime.timedelta(hours=8))).strftime("%m-%d %H:%M")

    # Telegram items keyed by normalized app name for merging.
    tg = {}
    for it in state["catalog"].values():
        name = _display_name(it["file"])
        tg[_norm(name.split("_")[0])] = (name, it)

    cards_data = []
    used = set()
    for app in alt_apps:
        key = _norm(app["name"])
        entry = {
            "name": app["name"], "subtitle": app["subtitle"],
            "icon": app["icon"], "version": app["version"],
            "date": app["date"], "size": app["size"],
            "min_os": app["min_os"], "source": "alt",
            "buttons": [("下载 IPA", app["download"], "official"),
                        ("作者仓库", app.get("repo", ""), "")],
            "search": app["name"].lower(),
        }
        if key in tg:
            name, it = tg[key]
            used.add(key)
            entry["source"] = "both"
            entry["buttons"].append(
                ("Telegram", f"https://t.me/{it['channel']}/{it['post_id']}", ""))
            if _sort_key(it.get("date")) > _sort_key(entry["date"]):
                entry["date"] = it["date"]
        cards_data.append(entry)
    for key, (name, it) in tg.items():
        if key in used:
            continue
        buttons = []
        if it.get("official"):
            if it.get("official_kind") == "GitHub":
                buttons.append(("作者仓库",
                                it["official"].removesuffix("/releases"), ""))
            else:
                buttons.append((it.get("official_kind") or "官方",
                                it["official"], "official"))
        buttons.append(("Telegram",
                        f"https://t.me/{it['channel']}/{it['post_id']}", ""))
        cards_data.append({
            "name": name, "subtitle": it["file"],
            "icon": it.get("icon") or it.get("photo") or "",
            "version": _version(it["file"]).lstrip("v"),
            "date": it.get("date", ""), "size": it["size"],
            "min_os": "", "source": "tg", "buttons": buttons,
            "search": it["file"].lower(),
        })
    cards_data.sort(key=lambda x: _sort_key(x["date"]), reverse=True)

    cards = []
    for e in cards_data:
        if e["icon"]:
            icon_html = '<img class="icon" src="%s" alt="" loading="lazy">' % html.escape(e["icon"])
        else:
            icon_html = (
                '<div class="icon" style="background:linear-gradient(135deg,'
                'hsl(%d,75%%,55%%),hsl(%d,75%%,42%%))">%s</div>'
                % (_hue(e["name"]), (_hue(e["name"]) + 50) % 360,
                   html.escape(e["name"][:1].upper())))
        badges = "".join(
            '<span class="badge">%s</span>' % html.escape(b)
            for b in [("v" + e["version"]) if e["version"] else "",
                      e["size"],
                      ("iOS " + e["min_os"] + "+") if e["min_os"] else "",
                      _fmt_date(e["date"])] if b)
        buttons = "".join(
            '<a class="btn %s" href="%s">%s</a>'
            % (cls, html.escape(url), html.escape(label))
            for label, url, cls in e["buttons"] if url)
        cards.append(
            '<div class="card" data-name="%s" data-source="%s">%s'
            '<div class="body"><div class="name">%s</div>'
            '<div class="file">%s</div>'
            '<div class="badges">%s</div>'
            '<div class="btns">%s</div></div></div>' % (
                html.escape(e["search"]), e["source"], icon_html,
                html.escape(e["name"]), html.escape(e["subtitle"]),
                badges, buttons))

    page = """<!DOCTYPE html>
<html lang="zh"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="IPA 最新版">
<title>IPA 最新版</title>
<style>
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;margin:0;
padding:20px 16px 32px;min-height:100vh;color:#f2f3f7;
background:radial-gradient(120% 90% at 15% 0%,#2b3a67 0%,transparent 55%),
radial-gradient(120% 90% at 90% 10%,#5b2a6e 0%,transparent 50%),
linear-gradient(180deg,#0d1017,#0a0c11)}
h1{font-size:28px;margin:6px 2px 4px;letter-spacing:.5px}
.sub{color:#9aa3b2;font-size:13px;margin:0 2px 16px}
.search{width:100%;padding:12px 16px;border:none;border-radius:14px;
font-size:16px;color:#f2f3f7;outline:none;margin-bottom:12px;
background:rgba(255,255,255,.09);backdrop-filter:blur(14px);
-webkit-backdrop-filter:blur(14px)}
.search::placeholder{color:#7c8494}
.tabs{display:flex;gap:8px;margin-bottom:14px}
.tab{flex:1;padding:9px 0;text-align:center;font-size:14px;font-weight:600;
color:#9aa3b2;background:rgba(255,255,255,.07);border:1px solid rgba(255,255,255,.09);
border-radius:99px;cursor:pointer}
.tab.on{color:#fff;background:rgba(88,132,255,.35);border-color:rgba(120,160,255,.5)}
.card{display:flex;align-items:center;gap:14px;
background:rgba(255,255,255,.07);border:1px solid rgba(255,255,255,.09);
backdrop-filter:blur(14px);-webkit-backdrop-filter:blur(14px);
border-radius:20px;padding:14px 16px;margin-bottom:11px;
box-shadow:0 8px 24px rgba(0,0,0,.25)}
.icon{width:52px;height:52px;flex:none;border-radius:14px;object-fit:cover;display:flex;
align-items:center;justify-content:center;font-size:24px;font-weight:700;
color:#fff;box-shadow:inset 0 1px 0 rgba(255,255,255,.35),0 4px 12px rgba(0,0,0,.3)}
.body{flex:1;min-width:0}
.name{font-size:17px;font-weight:650;white-space:nowrap;overflow:hidden;
text-overflow:ellipsis}
.file{color:#9aa3b2;font-size:12px;margin-top:2px;white-space:nowrap;
overflow:hidden;text-overflow:ellipsis}
.badges{margin-top:7px;display:flex;gap:6px;flex-wrap:wrap}
.badge{font-size:11px;color:#cfd6e4;background:rgba(255,255,255,.1);
padding:3px 8px;border-radius:99px}
.btns{display:flex;gap:8px;margin-top:10px;flex-wrap:wrap}
.btn{font-size:13px;font-weight:600;color:#dbe4ff;text-decoration:none;
background:rgba(88,132,255,.22);border:1px solid rgba(120,160,255,.35);
padding:7px 14px;border-radius:99px}
.btn:active{background:rgba(88,132,255,.4)}
.btn.official{background:rgba(52,199,123,.2);border-color:rgba(52,199,123,.4);
color:#c9f5da}
.empty{color:#9aa3b2;text-align:center;padding:40px 0;display:none}
.foot{color:#5f6775;font-size:12px;text-align:center;margin-top:20px}
</style></head><body>
<h1>IPA 最新版</h1>
<p class="sub">共 COUNT 个 App · 更新于 NOW · 每 15 分钟自动检查</p>
<input class="search" id="q" type="search" placeholder="搜索 App">
<div class="tabs">
<div class="tab on" data-f="all">全部</div>
<div class="tab" data-f="tg">Telegram 频道</div>
<div class="tab" data-f="alt">开源源</div>
</div>
<div id="list">CARDS</div>
<div class="empty" id="empty">没找到</div>
<div class="foot">Telegram 频道 + 作者 GitHub 开源源</div>
<script>
var q=document.getElementById('q'),cards=document.querySelectorAll('.card'),
empty=document.getElementById('empty'),filter='all';
function apply(){
 var v=q.value.trim().toLowerCase(),shown=0;
 cards.forEach(function(c){
  var src=c.dataset.source;
  var hitSrc=filter==='all'||src===filter||src==='both';
  var hit=!v||c.dataset.name.indexOf(v)>=0;
  var show=hitSrc&&hit;
  c.style.display=show?'flex':'none';if(show)shown++;
 });
 empty.style.display=shown?'none':'block';
}
q.addEventListener('input',apply);
document.querySelectorAll('.tab').forEach(function(t){
 t.addEventListener('click',function(){
  document.querySelectorAll('.tab').forEach(function(x){x.classList.remove('on')});
  t.classList.add('on');filter=t.dataset.f;apply();
 });
});
</script>
</body></html>
""".replace("COUNT", str(len(cards_data))).replace("NOW", now).replace(
        "CARDS", "".join(cards))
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
        photo_by_id = {p["id"]: p["photo"] for p in posts if p.get("photo")}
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
                        "date": post.get("date", ""),
                        "photo": photo_by_id.get(post["id"] - 1, ""),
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

    for key, it in state["catalog"].items():
        if "official" not in it:
            it["icon"], store_url = fetch_icon(_display_name(it["file"]))
            it["official"] = store_url or fetch_github(
                _display_name(it["file"]))
            it["official_kind"] = ("App Store" if store_url else
                                   "GitHub" if it["official"] else "")
        if key in OVERRIDES:
            it.update(OVERRIDES[key])
    write_page(state, fetch_oss(state))
    (ROOT / "state.json").write_text(
        json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"done, notified {new_count} new IPA post(s)")


if __name__ == "__main__":
    main()
