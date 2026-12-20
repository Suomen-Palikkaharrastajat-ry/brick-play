import json, re, sys, time, base64, zlib, datetime
from playwright.sync_api import sync_playwright
BASE = "http://localhost:5175/"
OUT = __import__("os").path.dirname(__import__("os").path.abspath(__file__)) + "/"
fx = json.load(open(OUT + "../../../tests/fixtures/competition-payloads.json"))
pl = {p["name"]: p for p in fx["payloads"]}
raw = base64.b64decode(pl["set-base"]["b64"])
co = zlib.compressobj(9, zlib.DEFLATED, -15)  # raw deflate like fflate deflateSync
comp = co.compress(raw) + co.flush()
HASH = "#b/" + base64.urlsafe_b64encode(comp).decode().rstrip("=")
log = []
def L(*a):
    s = " ".join(str(x) for x in a); print(s, flush=True); log.append(s)
results = {}
def check(name, cond, extra=""):
    results[name] = bool(cond); L(("PASS" if cond else "FAIL"), name, extra)

INIT = """
(() => { const O = window.WebSocket; window.__frames = [];
  window.__sent = [];
  window.WebSocket = function(u, p){ const ws = new O(u, p); window.__ws = ws;
    const os = ws.send.bind(ws); ws.send = d => { if (d!=='ping') window.__sent.push(String(d).slice(0,40)); return os(d); };
    ws.addEventListener('message', e => { if (typeof e.data==='string' && e.data!=='pong') { window.__frames.push(e.data.slice(0,300));
      try { const m = JSON.parse(e.data); if (m.type === 'seat' || m.type === 'names' || m.type === 'stage') (window.__meta = window.__meta || []).push({type: m.type, seat: m.seat, anon: m.anon, hasName: 'name' in m, shown: m.shown, names: m.names, stage: m.type === 'stage' ? m : undefined}); } catch {} } });
    return ws; };
  window.WebSocket.prototype = O.prototype; Object.assign(window.WebSocket, {OPEN:1,CLOSED:3,CONNECTING:0,CLOSING:2}); })();
"""
with sync_playwright() as p:
    b = p.chromium.launch(headless=True, args=["--no-sandbox","--disable-dev-shm-usage","--use-gl=swiftshader","--enable-unsafe-swiftshader","--ignore-gpu-blocklist"])
    def ctx(name):
        c = b.new_context(viewport={"width":1280,"height":800}, locale="fi-FI", accept_downloads=True)
        c.add_init_script(INIT)
        pg = c.new_page()
        pg.on("pageerror", lambda e: L(f"[{name}] pageerror", e))
        pg.on("console", lambda m: m.type=="error" and L(f"[{name}] console.error", m.text[:200]))
        return c, pg
    def frames(pg): return [json.loads(f) if f.startswith("{") else f for f in pg.evaluate("window.__frames")] if True else []
    def types(pg):
        out=[]
        for f in pg.evaluate("window.__frames"):
            try: out.append(json.loads(f+"" ) .get("type"))
            except Exception: out.append(re.findall(r'"type":"(\w+)"', f)[:1] and re.findall(r'"type":"(\w+)"', f)[0] + ":" + (re.findall(r'"code":"(\w+)"', f) or [""])[0])
        return out
    def errs(pg):
        return [ (re.findall(r'"code":"(\w+)"', f) or ["?"])[0] + "/" + (re.findall(r'"reason":"(\w+)"', f) or [""])[0] for f in pg.evaluate("window.__frames") if '"type":"error"' in f]

    # ---- host creates
    hc, host = ctx("host")
    host.goto(BASE + HASH); host.wait_for_timeout(8000)
    host.get_by_role("button", name=re.compile("Jaa|Share")).first.click()
    host.wait_for_selector('[data-testid="share-kind-game"]'); host.click('[data-testid="share-kind-game"]')
    host.wait_for_selector('[data-testid="game-settings"]')
    bases = host.eval_on_selector_all('[data-testid="game-base"] option', "os=>os.map(o=>o.value)")
    L("bases", bases)
    if "partial" in bases: host.select_option('[data-testid="game-base"]', "partial")
    host.fill('[data-testid="game-max-participants"]', "2")
    start = datetime.datetime.now() + datetime.timedelta(minutes=2)
    host.fill('[data-testid="game-start-time"]', start.strftime("%H:%M"))
    host.fill('[data-testid="game-build-minutes"]', "3")
    host.wait_for_timeout(300)
    host.screenshot(path=OUT+"01-share-dialog-settings.png")
    host.click('[data-testid="game-create"]')
    host.wait_for_selector('[data-testid="game-show-host-link"]', timeout=15000)
    host.screenshot(path=OUT+"02-share-dialog-created.png")
    urls = host.eval_on_selector_all("input", "is=>is.map(i=>i.value)")
    hostlink_visible = any("/host/" in u for u in urls)
    check("host link collapsed by default", not hostlink_visible)
    host.click('[data-testid="game-show-host-link"]'); host.wait_for_timeout(300)
    urls = host.eval_on_selector_all("input", "is=>is.map(i=>i.value)")
    L("urls", urls)
    hosturl = [u for u in urls if "/host/" in u][0]
    room = re.search(r"#/game/(\w+)/host", hosturl).group(1)
    part_url = BASE + "#/game/" + room
    # open host view
    host.screenshot(path=OUT+"02b-host-link-revealed.png")
    open_href = host.get_attribute('[data-testid="game-host-card-open"]', "href")
    check("'Open host view' leaves the key out of the address", open_href.endswith("#/game/" + room + "/host"), open_href)
    host = hc.new_page(); host.on("pageerror", lambda e: L("[host] pageerror", e))
    host.goto(hosturl); host.wait_for_timeout(3000)
    check("host url rewritten to /host (key removed)", host.url.endswith("#/game/" + room + "/host"), host.url)
    host.wait_for_selector('[data-testid="start-now"]', timeout=10000)
    check("host_ok -> host controls", True)
    # S2-3: the spectator link is never host, even in the browser holding the key
    screen = hc.new_page(); screen.on("pageerror", lambda e: L("[screen] pageerror", e))
    screen.goto(BASE + "#/game/" + room + "/watch"); screen.wait_for_timeout(3000)
    check("S2-3: /watch in the host's browser is a spectator (no host_auth, no host controls)",
          screen.locator('[data-testid="start-now"]').count() == 0
          and not any('"type":"host_auth"' in x for x in screen.evaluate("window.__sent")))
    screen.close()
    # /host on a device without the key: spectator + "host key missing" notice
    mc, missing = ctx("nokey")
    missing.goto(BASE + "#/game/" + room + "/host"); missing.wait_for_timeout(3000)
    check("/host without a stored key says the key is missing and has no host controls",
          missing.locator('[data-testid="competition-host-key-missing"]').count() == 1
          and missing.locator('[data-testid="start-now"]').count() == 0)
    missing.screenshot(path=OUT+"02c-host-key-missing.png")
    mc.close()

    # ---- participants
    parts = []
    for i, nm in enumerate(["Aino", "Eetu", "Kolmas"]):
        c, pg = ctx("p%d"%(i+1))
        pg.goto(part_url + "/b/IGNORED"); 
        pg.wait_for_selector('[data-testid="name-input"]', timeout=15000)
        pg.fill('[data-testid="name-input"]', nm); pg.click('[data-testid="name-submit"]')
        pg.wait_for_timeout(2500)
        parts.append((c, pg))
    p1, p2, p3 = parts[0][1], parts[1][1], parts[2][1]
    t3 = p3.inner_text('[data-testid="game-overlay"]') if p3.locator('[data-testid="game-overlay"]').count() else ""
    check("third participant gets full", "full" in errs(p3) or "täynnä" in t3.lower(), f"{errs(p3)} {t3!r}")
    p3.screenshot(path=OUT+"03-third-full.png")
    check("p1 waiting locked", p1.locator('[data-testid="game-overlay"]').count() > 0)
    # clicking dock while waiting does nothing
    before = len([f for f in p1.evaluate("window.__frames")])
    sent = p1.evaluate("0")
    # a model before the start (devtools) gets not_started with its seq, not silence
    early = pl["set-base"]["b64"]
    p1.evaluate("b => window.__ws.send(JSON.stringify({type:'model', seq: 9999, b}))", early)
    p1.wait_for_timeout(1500)
    ns = [json.loads(f) for f in p1.evaluate("window.__frames") if '"not_started"' in f]
    check("model before start -> not_started with seq", any(m.get("seq") == 9999 and m.get("frame") == "model" and m.get("retryInMs", 0) > 0 for m in ns), ns)
    host.click('[data-testid="start-now"]'); host.wait_for_timeout(2500)
    check("start_now -> end-now button", host.locator('[data-testid="end-now"]').count() == 1)
    # ---- phase 2 F5: host +5 min while building
    def secs(pg, sel):
        m = re.search(r"(?:(\d+):)?(\d+):(\d\d)", pg.inner_text(sel)) if pg.locator(sel).count() else None
        return (int(m.group(1) or 0) * 3600 + int(m.group(2)) * 60 + int(m.group(3))) if m else None
    check("extend button only for the host", host.locator('[data-testid="extend-time"]').count() == 1 and p1.locator('[data-testid="extend-time"]').count() == 0)
    before_p1, before_host = secs(p1, '[data-testid="game-timer"]'), secs(host, '[data-testid="competition-phase"]')
    host.click('[data-testid="extend-time"]'); host.wait_for_timeout(2000)
    after_p1, after_host = secs(p1, '[data-testid="game-timer"]'), secs(host, '[data-testid="competition-phase"]')
    ext = [json.loads(f) for f in p1.evaluate("window.__frames") if '"type":"settings"' in f]
    check("extend -> settings with buildMinutes 8", any(m.get("settings", {}).get("buildMinutes") == 8 for m in ext), ext[-1:] if ext else ext)
    check("participant timer +5:00 (±3 s)", before_p1 is not None and after_p1 is not None and abs(after_p1 - before_p1 - 300 + 2) <= 3, (before_p1, after_p1))
    check("host timer +5:00 (±3 s)", before_host is not None and after_host is not None and abs(after_host - before_host - 300 + 2) <= 3, (before_host, after_host))
    check("+5 min toast for the participant", p1.locator("text=Lisäaikaa 5 minuuttia").count() > 0)
    host.screenshot(path=OUT+"15-host-extend.png")
    # place parts
    for pg in (p1, p2):
        btns = pg.locator('[aria-label^="Lisää"], [aria-label^="Add "]')
        L("dock buttons", btns.count())
        for k in range(min(2, btns.count())):
            btns.nth(k).click(); pg.wait_for_timeout(700)
    p1.wait_for_timeout(5000)
    for pg,n in ((p1,"p1"),(p2,"p2")):
        L(n, "save-state", pg.get_attribute('[data-testid="save-state"]', "data-saved") if pg.locator('[data-testid="save-state"]').count() else None, "errors", errs(pg))
    check("p1 saved after accepted", p1.get_attribute('[data-testid="save-state"]', "data-saved") == "true")
    sent_models = [x for x in p1.evaluate("window.__sent") if '"type":"model","seq":' in x]
    acks = [json.loads(f) for f in p1.evaluate("window.__frames") if '"type":"accepted"' in f]
    check("models carry seq and every accepted echoes one", len(sent_models) >= 1 and len(acks) >= 1 and all(isinstance(a.get("seq"), int) for a in acks), (len(sent_models), [a.get("seq") for a in acks]))
    p1.screenshot(path=OUT+"04-participant-building.png")

    # ---- late spectator
    sc, spec = ctx("spec")
    spec.goto(BASE + "#/game/" + room + "/watch"); spec.wait_for_timeout(4000)
    cards = spec.locator('[data-testid="competition-card"]')
    check("late spectator sees 2 cards", cards.count() == 2, cards.count())
    thumbs = spec.eval_on_selector_all('[data-testid="competition-card"] img', "is=>is.map(i=>i.src.slice(0,30))")
    L("thumbs", thumbs)
    # more edits -> spectator updates
    btns = p2.locator('[aria-label^="Lisää"], [aria-label^="Add "]')
    btns.nth(min(2, btns.count()-1)).click(); p2.wait_for_timeout(4000)
    sframes = [f for f in spec.evaluate("window.__frames") if '"type":"seat"' in f]
    check("spectator receives live seat updates", len(sframes) >= 3, len(sframes))
    spec.wait_for_timeout(12000)
    thumbs = spec.eval_on_selector_all('[data-testid="competition-card"] img', "is=>is.map(i=>i.src.slice(0,30))")
    check("spectator has thumbnails", sum(1 for t in thumbs if t.startswith("data:image/")) >= 1, thumbs)
    spec.screenshot(path=OUT+"05-spectator-grid-building.png")
    check("spectator has no export while building; the host has", spec.locator('[data-testid="export-mpd"]').count() == 0 and host.locator('[data-testid="export-mpd"]').count() == 1)

    # ---- phase 2 stage 2: names hidden by default, stage, spotlight, names toggle
    NAMES = ("Aino", "Eetu", "Kolmas")
    def meta(pg): return pg.evaluate("window.__meta || []")
    def has_name(pg): return [n for n in NAMES if n in pg.content()]
    seat_meta = [m for m in meta(spec) if m["type"] == "seat"]
    check("names hidden: spectator seat frames carry anon, never name", len(seat_meta) >= 2 and all(not m["hasName"] and isinstance(m.get("anon"), int) for m in seat_meta), seat_meta[:3])
    labels = spec.eval_on_selector_all('[data-testid="competition-card"]', "cs=>cs.map(c=>c.innerText.replace(/\\s+/g,' '))")
    check("names hidden: spectator grid shows only Rakennelma N", not has_name(spec) and all(re.search(r"Rakennelma \d+", t) for t in labels), labels)
    host_labels = host.eval_on_selector_all('[data-testid="competition-card"]', "cs=>cs.map(c=>c.innerText.replace(/\\s+/g,' '))")
    check("names hidden: the host sees the names with the neutral label", any(re.search(r"Aino #\d+ \(Rakennelma \d+\)", t) for t in host_labels), host_labels)
    check("participant sees own name while hidden", "Aino" in p1.inner_text('[data-testid="game-timer"]'))
    check("only the host has the presentation remote", host.locator('[data-testid="stage-remote-toggle"]').count() == 1 and spec.locator('[data-testid="stage-remote-toggle"]').count() == 0)
    # the projector: a second spectator in presentation mode
    pc, proj = ctx("projector")
    proj.goto(BASE + "#/game/" + room + "/watch"); proj.wait_for_timeout(4000)
    proj.click('[data-testid="presentation-toggle"]'); proj.wait_for_timeout(1500)
    check("projector presents the grid first", proj.get_attribute('[data-testid="competition-presentation"]', "data-stage-view") == "grid")
    host.click('[data-testid="stage-remote-toggle"]'); host.wait_for_selector('[data-testid="stage-remote"]')
    host.click('[data-testid="stage-view-spotlight"]'); proj.wait_for_timeout(1200)
    check("projector follows the host's stage to spotlight within ~1 s", proj.locator('[data-testid="competition-spotlight"]').count() == 1 and proj.locator('[data-testid="spotlight-canvas"] canvas').count() >= 1)
    proj.wait_for_timeout(4000)
    plabel = proj.inner_text('[data-testid="spotlight-label"]')
    check("spotlight label is neutral and no name is in the projector DOM", re.fullmatch(r"Rakennelma \d+", plabel.strip()) and not has_name(proj), (plabel, has_name(proj)))
    proj.screenshot(path=OUT+"11-spotlight.png")
    # pin the next build; a second spectator in presentation shows the same pinned build
    host.click('[data-testid="spotlight-next"]'); host.wait_for_timeout(1500)
    stages = [m["stage"] for m in meta(host) if m["type"] == "stage"]
    pinned = stages[-1]["spotlight"]["seat"] if stages else None
    check("host next -> stage_set pin broadcast", pinned is not None and stages[-1]["view"] == "spotlight", stages[-1:] if stages else stages)
    spec.click('[data-testid="presentation-toggle"]'); spec.wait_for_timeout(3000)
    seats_shown = [pg.get_attribute('[data-testid="competition-spotlight"]', "data-seat") for pg in (spec, proj)]
    modes = [pg.get_attribute('[data-testid="spotlight-mode"]', "data-pinned") for pg in (spec, proj)]
    check("pin shown on both spectators", seats_shown == [str(pinned)] * 2 and modes == ["true", "true"], (pinned, seats_shown, modes))
    spec.screenshot(path=OUT+"13-spotlight-pinned.png")
    host.set_viewport_size({"width": 390, "height": 844}); host.wait_for_timeout(700)
    check("host remote is a bottom sheet on a phone", host.evaluate("getComputedStyle(document.querySelector('[data-testid=stage-remote]')).position") == "fixed")
    hh = host.evaluate("document.querySelector('[data-testid=competition-grid] header').getBoundingClientRect().height")
    check("phone: compact host header (<= 2 rows, secondary actions in the more menu)", hh <= 110 and host.locator('header [data-testid="export-mpd"]').count() == 0 and host.locator('header [data-testid="competition-more-toggle"]').count() == 1 and host.locator('header [data-testid="stage-remote-toggle"]').count() == 1, hh)
    host.screenshot(path=OUT+"12-host-remote-phone.png")
    # names on: everyone gets the names
    host.click('[data-testid="names-toggle"]'); proj.wait_for_timeout(2000)
    shown = [m for m in meta(proj) if m["type"] == "names"]
    check("names_set on -> names frame with every seat to spectators", bool(shown) and shown[-1]["shown"] is True and {n["name"] for n in shown[-1]["names"]} >= {"Aino", "Eetu"}, shown[-1:] if shown else shown)
    plabel = proj.inner_text('[data-testid="spotlight-label"]').strip()
    check("names on: the projector shows the name", plabel in ("Aino", "Eetu") and spec.inner_text('[data-testid="spotlight-label"]').strip() == plabel, plabel)
    check("names toggle reads on for the host", host.get_attribute('[data-testid="names-toggle"]', "aria-checked") == "true")
    proj.screenshot(path=OUT+"14-names-shown.png")
    host.set_viewport_size({"width": 1280, "height": 800})
    # back to the grid for the rest of the run
    host.click('[data-testid="stage-view-grid"]'); host.wait_for_timeout(1200)
    check("stage back to grid on the projector", proj.get_attribute('[data-testid="competition-presentation"]', "data-stage-view") == "grid")
    host.click('[data-testid="stage-remote-toggle"]')
    spec.click('[data-testid="presentation-toggle"]'); spec.wait_for_timeout(800)
    pc.close()

    # ---- devtools over-kit model
    over = pl["set-one-too-many"]["b64"]
    p1.wait_for_timeout(2500)
    p1.evaluate("b => window.__ws.send(JSON.stringify({type:'model', b}))", over)
    p1.wait_for_timeout(2500)
    e1 = errs(p1); L("p1 errors after over-kit", e1)
    check("over-kit rejected", any(e.startswith("rejected_build") for e in e1))
    check("resync received", any('"type":"resync"' in f for f in p1.evaluate("window.__frames")))
    toast = p1.locator("text=palautettiin").count()
    check("resync toast", toast > 0)
    p1.screenshot(path=OUT+"06-participant-resync.png")
    # paste / group blocked: Ctrl+C Ctrl+V
    p1.keyboard.press("Control+a"); p1.keyboard.press("Control+c"); p1.keyboard.press("Control+v"); p1.wait_for_timeout(3500)
    check("no rejection after paste attempt", sum(1 for e in errs(p1) if e.startswith("rejected")) == 1, errs(p1))

    # ---- kick p2
    host.wait_for_timeout(1000)
    host.locator('[data-testid="competition-card"][data-seat="2"] [data-testid="kick-seat-btn"]').click()
    host.click('[data-testid="kick-confirm-btn"]'); host.wait_for_timeout(2500)
    check("p2 kicked overlay", "kicked/" in errs(p2) and p2.locator('[data-testid="game-overlay"]').count() > 0, errs(p2))
    check("host grid has 1 card after kick", host.locator('[data-testid="competition-card"]').count() == 1)
    p2.screenshot(path=OUT+"07-kicked.png")
    # p3 reload now gets the freed seat
    p3.reload(); p3.wait_for_timeout(4000)
    if p3.locator('[data-testid="name-submit"]').count():
        p3.click('[data-testid="name-submit"]'); p3.wait_for_timeout(2500)
    check("p3 joins freed seat", any('"type":"joined"' in f for f in p3.evaluate("window.__frames")), errs(p3))

    # ---- end now
    host.click('[data-testid="end-now"]'); host.wait_for_timeout(4000)
    n_before = sum(1 for x in p1.evaluate("window.__sent") if '"model"' in x)
    btns = p1.locator('[aria-label^="Lisää"], [aria-label^="Add "]')
    if btns.count(): btns.first.click(force=True)
    p1.wait_for_timeout(4000)
    n_after = sum(1 for x in p1.evaluate("window.__sent") if '"model"' in x)
    check("p1 locked after end (no model sent)", n_after == n_before, (n_before, n_after))
    ov = p1.inner_text('[data-testid="game-overlay"]') if p1.locator('[data-testid="game-overlay"]').count() else ""
    L("p1 overlay after end", repr(ov))
    check("final saved overlay", "tallennettu" in ov.lower(), ov)
    p1.screenshot(path=OUT+"08-participant-ended.png")
    sp_bricks = spec.eval_on_selector_all('[data-testid="competition-card"]', "cs=>cs.map(c=>c.innerText.replace(/\\s+/g,' '))")
    # reload spectator after end
    spec.reload(); spec.wait_for_timeout(4000)
    after = spec.eval_on_selector_all('[data-testid="competition-card"]', "cs=>cs.map(c=>c.innerText.replace(/\\s+/g,' '))")
    L("spectator before/after reload", sp_bricks, after)
    check("spectator after reload still sees builds", len(after) >= 1 and sum(1 for t in spec.eval_on_selector_all('[data-testid="competition-card"] img', "is=>is.map(i=>i.src.slice(0,11))") if t=="data:image/")>=1)
    spec.screenshot(path=OUT+"09-spectator-after-end-reload.png")
    # ---- phase 2 F4: export after the end (spectator)
    seats_with_build = spec.locator('[data-testid="competition-card"]').count()
    with spec.expect_download() as dl:
        spec.click('[data-testid="export-mpd"]')
    mpd = open(dl.value.path(), encoding="utf-8").read()
    files = [l for l in mpd.splitlines() if l.startswith("0 FILE ")]
    L("mpd", dl.value.suggested_filename, files)
    builds = len(files) - 1
    check("export .mpd: main + one 0 FILE per build", dl.value.suggested_filename == f"kisa-{room}.mpd" and 1 <= builds <= seats_with_build and files[0] == f"0 FILE kisa-{room.lower()}.ldr", (len(files), seats_with_build))
    refs = [l for l in mpd.split("\n0 FILE ")[0].splitlines() if l.startswith("1 ")]
    check("export .mpd: labelled with the names now shown", "Aino" in mpd, [l for l in mpd.splitlines() if l.startswith("0 ") and "Aino" in l][:2])
    check("export .mpd: the main model references every build", len(refs) == builds and all(r.split()[-1] in [f.split()[-1] for f in files[1:]] for r in refs), refs)
    with spec.expect_download() as dl:
        spec.click('[data-testid="export-contact-sheet"]')
    png = open(dl.value.path(), "rb").read()
    check("export contact sheet: a PNG", dl.value.suggested_filename == f"kisa-{room}.png" and png[:8] == b"\x89PNG\r\n\x1a\n" and len(png) > 5000, (dl.value.suggested_filename, len(png)))
    open(OUT + "16-contact-sheet.png", "wb").write(png)
    spec.click('[data-testid="presentation-toggle"]'); spec.wait_for_timeout(1500)
    spec.screenshot(path=OUT+"10-presentation.png")
    head = spec.inner_text('[data-testid="competition-presentation"] header')
    check("presentation header says Aika loppui once", head.count("Aika loppui") == 1, repr(head))
    # inspect a card
    spec.click('[data-testid="presentation-toggle"]') if spec.locator('[data-testid="presentation-toggle"]').count() else None

    b.close()
L("SUMMARY", sum(results.values()), "/", len(results))
