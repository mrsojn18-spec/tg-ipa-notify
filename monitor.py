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

# Only verified product sites belong here. GitHub, App Store, Telegram,
# download mirrors and generic documentation pages are not websites.
WEBSITES = {
    "account atlas": "https://huichen.dev/account-atlas/",
    "aidoku": "https://aidoku.app",
    "andarium": "https://kernarium.com/andarium/",
    "apollo for reddit": "https://apolloapp.io/",
    "apollo reborn": "https://apolloreborn.app/",
    "apollo": "https://apolloreborn.app/",
    "bitchord": "https://bitchord.zolsia.com/",
    "carwithin": "https://www.carwithin.top/",
    "oneduo": "https://oneduo.app",
    "douduo": "https://oneduo.app",
    "guoduo": "https://oneduo.app",
    "dusklight": "https://twilitrealm.dev",
    "lokey": "https://lokeyink.com/",
    "husk": "https://itslevii.dev/husk",
    "ireloc": "https://ireloc.com",
    "lilite": "https://www.liuliu.life",
    "lsx4": "https://lsx45.app/",
    "nuvio": "https://nuvio.tv",
    "playport": "https://playport.dev/",
    "spotube": "https://spotube.org",
    "swipt": "https://swipt.io",
    "twindesk": "https://twindesk.org",
    "unbound": "https://unbound.rip/docs",
    "utm": "https://getutm.app/",
    "sidekite": "https://sidekite.zhosix.com/",
    "altstore": "https://altstore.io/",
    "sidestore": "https://sidestore.io/",
    "livecontainer": "https://www.livecontainer.site/",
    "moviepilot": "https://movie-pilot.org/",
    "dantotsu": "https://dantotsu.app/",
    "dartotsu": "https://dantotsu.app/",
    "animeko": "https://www.myani.org/",
    "ehpanda": "https://ehpanda.app/",
    "dolphinios": "https://dolphinios.oatmealdome.me/",
    "kazumi": "https://kazumi.app/",
    "mornye": "https://mornye.com/",
    "serverbox": "https://serverbox.lolli.tech/",
    "tsumiru": "https://tsumiru.app/",
    "breeze": "https://breezeapp.lol/",
    "nekogram": "https://nekogram.app/",
    "anilabx": "https://anilabx.xyz/",
    "neko music": "https://music.nekocore.cn/",
    "jellify": "https://jellify.app/",
    "streamyfin": "https://streamyfin.app/",
    "manic emu": "https://manicemu.site/",
    "lightnovelshelf": "https://novella.celia.sh/",
    "stash": "https://stash.ws/",
}


def website_for(name):
    """Return a manually verified official product site, if available."""
    normalized = _norm(name)
    for key, url in WEBSITES.items():
        key_norm = _norm(key)
        if normalized == key_norm:
            return url
    # Some Telegram filenames contain the app name plus build labels.
    for key, url in WEBSITES.items():
        key_norm = _norm(key)
        if len(key_norm) >= 5 and normalized.startswith(key_norm):
            return url
    return ""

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


MIN_OS_RE = re.compile(r"iOS\s*(\d+(?:\.\d+){0,2})\s*\+?", re.I)
BUILD_LABEL_RE = re.compile(
    r"(?:[-_ ]?(?:NFB|Ryuk)\d+[A-Za-z0-9]*|"
    r"[-_ ]?b\d+(?=[-_ ]|$)|[-_ ]?(?:unsigned|arm64|ios|arm)(?=[-_ ]|$))",
    re.I,
)
TRAILING_BUILD_RE = re.compile(r"[-_ ]b\d+(?=\s|$)", re.I)
BARE_BUILD_RE = re.compile(r"(?<![0-9A-Za-z])b\d+(?=\s|$)", re.I)
CHINESE_BUILD_RE = re.compile(
    r"(?<=[\u4e00-\u9fff])(?:\s+)?(?:\d+(?:\.\d+)+|\d{2,4})(?=\s|$)")
VERSION_TOKEN_RE = re.compile(
    r"(?<![0-9A-Za-z])v?(?P<ver>\d+\.\d+(?:\.\d+){0,2}"
    r"(?:(?:\+|-)[0-9A-Za-z][0-9A-Za-z.\-]*)?)",
    re.I,
)
VERSION_SUFFIX_RE = re.compile(
    r"(?<=[0-9A-Za-z])(?:[-_](?:unsigned|arm64|ios|arm))+", re.I)
LEADING_BUILD_RE = re.compile(r"^[-_ ]?\d+(?=[-_ ])", re.I)


def _version_parts(filename):
    """Return (version, version_span) while excluding iOS minimum versions."""
    text = re.sub(r"iOS\s*\d+(?:\.\d+){0,2}\s*\+?", " ", filename, flags=re.I)
    candidates = []
    for m in VERSION_TOKEN_RE.finditer(text):
        value = m.group("ver")
        if re.fullmatch(r"\d{4,}", value):
            continue
        # A number attached directly to a letter is usually a build label,
        # e.g. IPCCWatch5.2.0 and LoonuFPSync3u_3.5.5. A Chinese source
        # label can directly precede the real version.
        previous = text[m.start() - 1:m.start()]
        if previous.isalpha() and not (
            m.start() >= 3 and text[m.start() - 3:m.start()] == "歌一刀"
        ):
            continue
        candidates.append((m.start(), m.end(), value))
    if not candidates:
        return "", None
    # Prefer a version immediately following a known Chinese source label.
    selected = None
    for candidate in candidates:
        start = candidate[0]
        if start >= 3 and text[start - 3:start] == "歌一刀":
            selected = candidate
            break
    if selected is None:
        selected = candidates[0]
    start, end, value = selected
    suffix = VERSION_SUFFIX_RE.match(text[end:])
    if suffix:
        end += suffix.end()
        value += suffix.group(0)
    return "v" + value, (start, end)


def _display_name(filename):
    stem = re.sub(r"\.ipa$", "", filename, flags=re.I)
    _, span = _version_parts(stem)
    if span:
        stem = stem[:span[0]] + " " + stem[span[1]:]
    # Remove iOS minimum version and common build/source labels.
    stem = MIN_OS_RE.sub(" ", stem)
    stem = BUILD_LABEL_RE.sub(" ", stem)
    # Chinese source labels such as 红薯液态 are not app names.
    stem = re.sub(r"红薯液态\d+(?:\.\d+)?", " ", stem)
    stem = re.sub(r"红薯液态", " ", stem)
    # Remove known Chinese source labels and any attached build number.
    stem = re.sub(r"歌一刀\s*\d+(?:\.\d+)+", " ", stem)
    stem = re.sub(r"歌一刀", " ", stem)
    # A version has already been extracted; remaining numeric tokens are
    # build numbers or source labels. Keep numbers embedded in app names.
    stem = re.sub(
        r"(?<=[A-Za-z\u4e00-\u9fff])(?:[-_ ]?)(?:\d+(?:\.\d+)+|\d{2,4})"
        r"(?=[-_ ]|$)",
        " ", stem)
    # A standalone build number can remain after the real version and source
    # label are removed, e.g. KMusic_ _22.2.
    stem = re.sub(
        r"(?<=[A-Za-z\u4e00-\u9fff])[-_ ]*\d+(?:\.\d+)+(?=\s|$)",
        " ", stem)
    # A build label may be attached directly to the version prefix, e.g.
    # LoonuFPSync3u_3.5.5. It can also appear before the app name, e.g.
    # Loon_3.5.5_3uFPSync.
    stem = re.sub(
        r"(?<=[A-Za-z])\d+[A-Za-z](?=[-_ ]\d+(?:\.\d+)+)", " ", stem)
    stem = re.sub(
        r"(?<=[A-Za-z])\s+\d+[A-Za-z](?=[-_ ]\d+(?:\.\d+)+)", " ", stem)
    stem = re.sub(
        r"(?<=[A-Za-z])\s+\d+[A-Za-z](?=[A-Z])", " ", stem)
    stem = re.sub(r"(?<![A-Za-z0-9])\d+[A-Za-z](?=[A-Z])", " ", stem)
    # A source/build label can sit between two parts of the app name.
    stem = re.sub(
        r"(?<=[A-Za-z])\s+\d+[A-Za-z](?=\s+[A-Za-z])", " ", stem)
    # A version number attached to the app name, e.g. IPCCWatch5.2.0.
    stem = re.sub(
        r"(?<=[A-Za-z])\d+(?:\.\d+){1,3}(?=[-_ ]|$)", " ", stem)
    # Remove a trailing build number after the real version was extracted.
    stem = re.sub(r"(?<=[A-Za-z])\s+\d+(?:\.\d+)+(?=\s|$)", " ", stem)
    stem = re.sub(r"(?<=[\u4e00-\u9fff])\s*\d+(?:\.\d+)+(?=\s|$)", " ", stem)
    # A build label embedded directly in the name, e.g. LoonuFPSync3u.
    stem = re.sub(r"(?<=[A-Za-z])\d+[A-Za-z](?=[-_ ]|$)", " ", stem)
    # Split an embedded build label from a following Latin app name.
    stem = re.sub(r"(?<=[A-Za-z])\d+[A-Za-z](?=[A-Z])", " ", stem)
    # A numeric build prefix can remain attached to a following Latin name.
    stem = re.sub(r"(?<=[A-Za-z])\d+(?=[A-Za-z])", " ", stem)
    stem = TRAILING_BUILD_RE.sub(" ", stem)
    stem = BARE_BUILD_RE.sub(" ", stem)
    # "b8" can remain attached to a Chinese name after version removal.
    stem = re.sub(
        r"(?<=[\u4e00-\u9fff])(?:[-_ ]?)b\d+(?=[-_ ]|$)",
        " ", stem, flags=re.I)
    # "App5.2.0" leaves "App5." after removing the version; keep the app name.
    stem = re.sub(r"(?<=[A-Za-z])\d+\.(?=\s|$)", "", stem)
    stem = re.sub(
        r"[-_ ]?(?:原版|纯净下载|发烫修复版|修复版|最新版|正式版|测试版|"
        r"秋名山|红薯液态\d+(?:\.\d+)?)",
        " ", stem, flags=re.I)
    stem = re.sub(r"[-_ ]+", " ", stem).strip(" -_")
    if re.fullmatch(r"Loon\s+FPSync", stem):
        stem = "LoonuFPSync"
    return stem or filename


def _version(filename):
    return _version_parts(filename)[0]


def _min_os(filename):
    m = MIN_OS_RE.search(filename)
    return m.group(1) if m else ""


def _normalize_size(size):
    """Keep Telegram's human size; normalize numeric bytes for sorting."""
    if isinstance(size, (int, float)):
        return f"{size / 1048576:.1f} MB" if size else ""
    return str(size or "").strip()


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


def _source_label(source):
    return {"tg": "Telegram", "alt": "GitHub", "both": "Telegram + GitHub"}.get(
        source, source)


def _card_from_alt(app):
    buttons = [("下载 IPA", app["download"], "official")]
    website = website_for(app["name"])
    if website:
        buttons.append(("官网", website, "website"))
    if app.get("repo"):
        buttons.append(("作者仓库", app["repo"], ""))
    return {
        "name": app["name"], "subtitle": app["subtitle"],
        "icon": app["icon"], "version": str(app.get("version") or "").lstrip("v"),
        "date": app["date"], "size": app["size"],
        "min_os": app.get("min_os", ""), "source": "alt",
        "website": website,
        "buttons": buttons,
        "search": app["name"].lower(),
    }


def _card_from_tg(it):
    buttons = []
    website = it.get("website") or website_for(_display_name(it["file"]))
    if website:
        buttons.append(("官网", website, "website"))
    if it.get("official"):
        if it.get("official_kind") == "GitHub":
            buttons.append(("作者仓库",
                             it["official"].removesuffix("/releases"), ""))
        else:
            buttons.append((it.get("official_kind") or "官方",
                             it["official"], "official"))
    buttons.append(("Telegram",
                    f"https://t.me/{it['channel']}/{it['post_id']}", ""))
    return {
        "name": _display_name(it["file"]), "subtitle": it["file"],
        "icon": it.get("icon") or it.get("photo") or "",
        "version": str(it.get("version") or _version(it["file"])).lstrip("v"),
        "date": it.get("date", ""),
        "size": _normalize_size(it.get("size")),
        "min_os": it.get("min_os") or _min_os(it["file"]),
        "source": "tg", "website": website,
        "buttons": buttons,
        "search": it["file"].lower(),
    }


def build_cards(state, alt_apps):
    """Build merged cards plus separate Telegram/GitHub JSON records."""
    tg = {}
    for it in state["catalog"].values():
        name = _display_name(it["file"])
        tg[_norm(name.split("_")[0])] = (name, it)

    cards_data = []
    telegram_records = []
    github_records = []
    used = set()

    for app in alt_apps:
        entry = _card_from_alt(app)
        github_records.append(dict(entry))
        key = _norm(app["name"])
        if key in tg:
            name, it = tg[key]
            used.add(key)
            entry["source"] = "both"
            entry["buttons"].append(
                ("Telegram", f"https://t.me/{it['channel']}/{it['post_id']}", ""))
            if _sort_key(it.get("date")) > _sort_key(entry["date"]):
                entry["date"] = it["date"]
            if not entry["version"]:
                entry["version"] = str(it.get("version") or _version(it["file"])).lstrip("v")
            if not entry["size"]:
                entry["size"] = _normalize_size(it.get("size"))
            if not entry["min_os"]:
                entry["min_os"] = it.get("min_os") or _min_os(it["file"])
        cards_data.append(entry)

    for key, (name, it) in tg.items():
        card = _card_from_tg(it)
        telegram_records.append(dict(card))
        if key not in used:
            cards_data.append(card)

    cards_data.sort(key=lambda x: _sort_key(x["date"]), reverse=True)
    telegram_records.sort(key=lambda x: _sort_key(x["date"]), reverse=True)
    github_records.sort(key=lambda x: _sort_key(x["date"]), reverse=True)
    return cards_data, telegram_records, github_records


def write_page(state, alt_apps):
    """Render docs/index.html and split JSON data files."""
    import datetime
    now = datetime.datetime.now(
        datetime.timezone(datetime.timedelta(hours=8))).strftime("%m-%d %H:%M")

    cards_data, telegram_records, github_records = build_cards(state, alt_apps)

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
            for b in [_source_label(e["source"]),
                      ("v" + str(e["version"])) if e["version"] else "",
                      str(e["size"]),
                      ("iOS " + str(e["min_os"]) + "+") if e["min_os"] else "",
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
.btn.website{background:rgba(255,193,7,.16);border-color:rgba(255,193,7,.38);
color:#ffe6a3}
.empty{color:#9aa3b2;text-align:center;padding:40px 0;display:none}
.foot{color:#5f6775;font-size:12px;text-align:center;margin-top:20px}
</style></head><body>
<h1>IPA 最新版</h1>
<p class="sub">共 COUNT 个 App · 最近检查于 NOW · 每 15 分钟自动检查</p>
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
    (docs / "telegram-apps.json").write_text(
        json.dumps(telegram_records, ensure_ascii=False, indent=2),
        encoding="utf-8")
    (docs / "github-apps.json").write_text(
        json.dumps(github_records, ensure_ascii=False, indent=2),
        encoding="utf-8")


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
                        "file": f["name"],
                        "size": _normalize_size(f["size"]),
                        "version": _version(f["name"]).lstrip("v"),
                        "min_os": _min_os(f["name"]),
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
        website = website_for(_display_name(it["file"]))
        if website:
            it["website"] = website
    write_page(state, fetch_oss(state))
    (ROOT / "state.json").write_text(
        json.dumps(state, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"done, notified {new_count} new IPA post(s)")


if __name__ == "__main__":
    main()
