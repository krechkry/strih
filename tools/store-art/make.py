#!/usr/bin/env python3
"""App Store screenshots and the search poster for BOMBOCUT 1.4.

    python3 tools/store-art/make.py [--lang en,cs,sk] [--device iphone,ipad,poster] [--only presets,grid]

Reads raw app screens from ASSETS/_work/shots/<device>-<ui lang>/<mode>.png (made by shoot.sh) and the
feature icons from ASSETS/_work/icons (symbols.swift). Writes ASSETS/<lang>/<device>/NN_name.png.
Each slide is an HTML page rendered by headless Chrome at the exact App Store size. Stdlib only.
"""
import argparse, html, json, math, os, random, shutil, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
ASSETS = os.path.abspath(os.path.join(REPO, "..", "..", "..", "..", "assets", "BOMBOCUT-store-art-1.4")) \
    if "/.claude/worktrees/" in REPO else os.path.abspath(os.path.join(REPO, "..", "assets", "BOMBOCUT-store-art-1.4"))
ASSETS = os.environ.get("STORE_ART_OUT", ASSETS)
WORK = os.path.join(ASSETS, "_work")
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
SVG = os.path.join(REPO, "art", "memes", "svg")
FONT = os.path.join(REPO, "Bombocut", "Fonts", "Inter.ttf")

sys.path.insert(0, HERE)
from features import FEATURES  # noqa: E402

SIZES = {"iphone": (1206, 2622), "ipad": (2064, 2752), "poster": (3840, 2560)}
# the app's UI language per store language (the app has English and Czech; Slovak phones get Czech here,
# it is one tap away in the app and closer than English)
UI = {"en": "en", "cs": "cs", "sk": "cs"}

# slide: (file name, kind, app screen, character, EN, CS, SK); each text is (headline, subline)
SLIDES = [
    ("01_captions", "shot", "presets", "03_shocked",
     ("Captions write themselves.", "12 looks, 25 languages, offline."),
     ("Titulky se napíšou samy.", "12 stylů, 25 jazyků, bez internetu."),
     ("Titulky sa napíšu samy.", "12 štýlov, 25 jazykov, bez internetu.")),
    ("02_effects", "shot", "effects", "04_explosion_cat",
     ("Effects that hit different.", "Dadcam, VHS, Stop Motion, Camera Shake. Keep favorites, apply to all clips."),
     ("Efekty, které to rozjedou.", "Dadcam, VHS, Stop motion, Třesení kamery. Oblíbené a Použít na všechny klipy."),
     ("Efekty, ktoré to rozbalia.", "Dadcam, VHS, Stop motion, Trasenie kamery. Obľúbené a Použiť na všetky klipy.")),
    ("03_autotune", "shot", "autotune", "02_camera_grin",
     ("Autotune your voice.", "Plus Vocoder and Robo. All on your iPhone."),
     ("Autotune na tvůj hlas.", "K tomu Vocoder a Robo. Všechno v iPhonu."),
     ("Autotune na tvoj hlas.", "K tomu Vocoder a Robo. Všetko v iPhone.")),
    ("04_dadcam", "shot", "dadcam", "09_ipod_float",
     ("Dadcam. Like it's 2006.", "Soft glow, little stars, 360p charm."),
     ("Dadcam jako z roku 2006.", "Jemná záře, hvězdičky, kouzlo 360p."),
     ("Dadcam ako z roku 2006.", "Jemná žiara, hviezdičky, čaro 360p.")),
    ("05_transitions", "shot", "transitions", "07_smug_cat",
     ("Transitions with real motion blur.", "Flash, Glitch, Light Leak, Subject Slide In and more."),
     ("Přechody se skutečným motion blurem.", "Záblesk, Glitch, Light leak, Vjezd postavy a další."),
     ("Prechody so skutočným motion blurom.", "Záblesk, Glitch, Light leak, Vjazd postavy a ďalšie.")),
    ("06_automix", "shot", "automix", "14_thumbs_up_cat",
     ("Auto Mix in one tap.", "Voice, music and effects balanced for TikTok, Reels or YouTube."),
     ("Auto mix na jedno ťuknutí.", "Hlas, hudba a efekty vyvážené pro TikTok, Reels i YouTube."),
     ("Auto mix na jedno ťuknutie.", "Hlas, hudba a efekty vyvážené pre TikTok, Reels aj YouTube.")),
    ("07_speed", "shot", "speed", "05_investigating",
     ("Speed curves and keyframes.", "Smooth ramps, like the pros."),
     ("Rychlostní křivky a keyframy.", "Plynulé zrychlení jako u profíků."),
     ("Rýchlostné krivky a keyframy.", "Plynulé zrýchlenie ako u profíkov.")),
    ("08_more_grid", "grid", None, "08_nerd_cat",
     ("Way more inside than you'd expect.", "And every bit of it is good."),
     ("Uvnitř je toho víc, než čekáš.", "A všechno to fakt funguje."),
     ("Vnútri je toho viac, než čakáš.", "A všetko to naozaj funguje.")),
    ("08_more_sphere", "sphere", None, "08_nerd_cat",
     ("Way more inside than you'd expect.", "And every bit of it is good."),
     ("Uvnitř je toho víc, než čekáš.", "A všechno to fakt funguje."),
     ("Vnútri je toho viac, než čakáš.", "A všetko to naozaj funguje.")),
    ("09_sync", "sync", "home", "06_train_duo",
     ("Start on iPhone. Finish on iPad.", "Projects sync through your own iCloud. Never through us."),
     ("Začni na iPhonu. Dodělej na iPadu.", "Projekty se synchronizují přes tvůj vlastní iCloud. Nikdy přes nás."),
     ("Začni na iPhone. Dokonči na iPade.", "Projekty sa synchronizujú cez tvoj vlastný iCloud. Nikdy cez nás.")),
    ("10_export", "shot", "export", "10_absolute_cinema",
     ("Export up to 4K. No subscription.", "Works offline. Pay once, keep it."),
     ("Export až ve 4K. Bez předplatného.", "Funguje offline. Jednou zaplatíš a máš to."),
     ("Export až v 4K. Bez predplatného.", "Funguje offline. Raz zaplatíš a máš to.")),
    # spares: not in the set of 10, shown on the contact sheet to swap in
    ("x_voiceover", "shot", "voiceover", "11_deadpan",
     ("Record a voiceover live.", "3, 2, 1 and talk while the video plays."),
     ("Namluv komentář živě.", "3, 2, 1 a mluv, zatímco video běží."),
     ("Nahovor komentár naživo.", "3, 2, 1 a hovor, kým video beží.")),
    ("x_bpm", "shot", "bpm", "14_thumbs_up_cat",
     ("Cut to the beat.", "Project BPM with a grid. Cuts, texts and sounds snap to it."),
     ("Stříhej do rytmu.", "BPM projektu s mřížkou. Střihy, texty i zvuky se přichytí."),
     ("Strihaj do rytmu.", "BPM projektu s mriežkou. Strihy, texty aj zvuky sa prichytia.")),
    ("x_stack", "shot", "stack", "12_suspicious",
     ("Stacks: move it all as one.", "Clips, texts and pictures together. Zoom and keyframe the lot."),
     ("Skupiny: všechno najednou.", "Klipy, texty a obrázky dohromady. Přibliž a animuj celek."),
     ("Skupiny: všetko naraz.", "Klipy, texty a obrázky spolu. Priblíž a animuj celok.")),
    ("x_cropcurve", "shot", "cropcurve", "05_investigating",
     ("Crop any shape you draw.", "Choppy or Smooth curve, soft edge, inverted."),
     ("Ořízni do jakéhokoli tvaru.", "Křivka sekaně nebo plynule, měkký okraj, obráceně."),
     ("Orež do akéhokoľvek tvaru.", "Krivka sekane alebo plynulo, mäkký okraj, obrátene.")),
]
LANGS = ["en", "cs", "sk"]

POSTER = {
    "en": ("BOMBOCUT", "Pro video editor. No subscription."),
    "cs": ("BOMBOCUT", "Profi střih videa. Bez předplatného."),
    "sk": ("BOMBOCUT", "Profi strih videa. Bez predplatného."),
}

LIME = "#E6FF5A"
BG = "#0D0E10"


# Chrome may not read ~/Desktop (a macOS privacy prompt nobody sees): every file it needs is copied to a
# staging folder in /tmp first, and the screenshot is written there too.
STAGE = tempfile.mkdtemp(prefix="bombo-store-")
_staged = {}


def url(p):
    if p not in _staged:
        dst = os.path.join(STAGE, "f%d%s" % (len(_staged), os.path.splitext(p)[1]))
        shutil.copyfile(p, dst)
        _staged[p] = dst
    return "file://" + _staged[p]


def css_base(w, h):
    return f"""
@font-face {{ font-family: Inter; src: url('{url(FONT)}'); font-weight: 100 900; }}
* {{ margin: 0; padding: 0; box-sizing: border-box; }}
html, body {{ width: {w}px; height: {h}px; background: {BG}; overflow: hidden; font-family: Inter, sans-serif; }}
.head {{ position: absolute; color: {LIME}; font-weight: 800; letter-spacing: -0.025em; line-height: 1.02; }}
.sub {{ position: absolute; color: rgba(255,255,255,0.62); font-weight: 600; letter-spacing: -0.01em; line-height: 1.25; }}
.char {{ position: absolute; }}
.frame {{ position: absolute; background: #000; overflow: hidden; }}
.frame img.screen {{ position: absolute; left: 0; top: 0; width: 100%; }}
"""


def head_block(w, h, device, text, char, lang):
    """Headline, subline and the character, top of the slide (the old sets' style)."""
    head, sub = text
    if device == "iphone":
        x, top, hw, fs, ss, cs = 80, 150, 770, 100, 44, 270
    else:
        x, top, hw, fs, ss, cs = 140, 150, 1400, 124, 56, 380
    # long headlines get a bit smaller so they stay on two lines
    if len(head) > 32:
        fs = int(fs * 0.84)
    elif len(head) > 26:
        fs = int(fs * 0.92)
    return f"""
<div class="head" style="left:{x}px; top:{top}px; width:{hw}px; font-size:{fs}px">{html.escape(head)}</div>
<div class="sub" id="sub" style="left:{x}px; width:{hw - 20}px; font-size:{ss}px">{html.escape(sub)}</div>
<img class="char" src="{url(os.path.join(SVG, char + '.svg'))}" style="right:{40 if device == 'iphone' else 90}px; top:{top - 40}px; width:{cs}px; height:{cs}px">
<script>
  // the subline sits right under the headline, whatever its line count
  window.L = [() => {{
    const hd = document.querySelector('.head'); const sb = document.getElementById('sub');
    sb.style.top = (hd.offsetTop + hd.offsetHeight + {int(ss * 0.6)}) + 'px';
    window.contentTop = sb.offsetTop + sb.offsetHeight;
  }}];
</script>
"""


def phone_frame(w, h, device, shot_path, top_gap=70):
    """The app screen in a device outline, cut off at the bottom edge like the old sets."""
    if device == "iphone":
        fw = 1000
        radius, border = 150, 14
    else:
        fw = 1760
        radius, border = 90, 16
    return f"""
<div class="frame" id="frame" style="left:{(w - fw) // 2}px; width:{fw}px; height:{h}px; border-radius:{radius}px {radius}px 0 0;
     border: {border}px solid #2f3324; border-bottom: none; box-shadow: 0 0 0 4px #15170f, 0 40px 120px rgba(230,255,90,0.08)">
  <img class="screen" src="{url(shot_path)}" style="border-radius:{radius - border}px {radius - border}px 0 0">
</div>
<script>
  L.push(() => {{ document.getElementById('frame').style.top = (window.contentTop + {top_gap}) + 'px'; }});
</script>
"""


def grid_block(w, h, device, lang, seed=7):
    """Variant A: a slightly irregular grid of every feature, fading out at the bottom."""
    li = LANGS.index(lang) + 1
    cols = 5 if device == "iphone" else 7
    tile = 182 if device == "iphone" else 236
    gap_x = (w - 70 * 2 - cols * tile) / (cols - 1)
    rnd = random.Random(seed)
    items = []
    feats = FEATURES[:]
    rows = math.ceil(len(feats) / cols)
    for k, f in enumerate(feats):
        r, c = divmod(k, cols)
        jx, jy, rot = rnd.uniform(-14, 14), rnd.uniform(-16, 16), rnd.uniform(-5, 5)
        x = 70 + c * (tile + gap_x) + jx
        y = r * (tile + 74) + jy + (tile * 0.28 if c % 2 else 0)
        hot = k < 16 or f[1] in ("No subscription", "Works offline", "iCloud sync")
        col = LIME if hot else "#ffffff"
        bg = "#1b1d12" if hot else "#16171a"
        items.append(f"""
<div style="position:absolute; left:{x:.0f}px; top:{y:.0f}px; width:{tile}px; transform:rotate({rot:.1f}deg); text-align:center">
  <div style="width:{tile}px; height:{tile}px; border-radius:{tile * 0.26:.0f}px; background:{bg}; border:2px solid rgba(255,255,255,0.06);
       display:flex; align-items:center; justify-content:center">
    <div style="width:{tile * 0.5:.0f}px; height:{tile * 0.5:.0f}px; background:{col};
         -webkit-mask: url('{url(os.path.join(WORK, 'icons', f[0] + '.png'))}') center/contain no-repeat"></div>
  </div>
  <div style="color:rgba(255,255,255,0.85); font-weight:700; font-size:{25 if device == 'iphone' else 32}px; margin-top:12px; line-height:1.1; letter-spacing:-0.01em">{html.escape(f[li])}</div>
</div>""")
    return f"""
<div id="grid" style="position:absolute; left:0; width:{w}px; height:{h}px;
     -webkit-mask-image: linear-gradient(to bottom, #000 0%, #000 52%, transparent 92%)">
  {''.join(items)}
</div>
<script>
  L.push(() => {{ document.getElementById('grid').style.top = (window.contentTop + 90) + 'px'; }});
</script>
"""


def sphere_block(w, h, device, lang):
    """Variant B: the feature icons on a ball, fading out towards its edges."""
    li = LANGS.index(lang) + 1
    n = len(FEATURES)
    R = 720 if device == "iphone" else 1050
    tile = 150 if device == "iphone" else 210
    # a Fibonacci sphere, turned so a nice spread faces us; only the front half is drawn
    pts = []
    golden = math.pi * (3 - math.sqrt(5))
    total = 150
    tilt = 0.35
    for i in range(total):
        y = 1 - (i / (total - 1)) * 2
        r = math.sqrt(1 - y * y)
        th = golden * i
        x, z = math.cos(th) * r, math.sin(th) * r
        y, z = y * math.cos(tilt) - z * math.sin(tilt), y * math.sin(tilt) + z * math.cos(tilt)
        if z > 0.02:
            pts.append((x, y, z))
    # the ones facing us get the headline features, the edges repeat the rest (faded, no labels)
    pts.sort(key=lambda p: -p[2])
    hot_names = ("Auto captions", "Effects", "Autotune", "Dadcam", "Transitions", "Auto Mix", "Speed curves",
                 "Keyframes", "12 caption presets", "No subscription", "iCloud sync", "Subject mask")
    order = [f for f in FEATURES if f[1] in hot_names] + [f for f in FEATURES if f[1] not in hot_names]
    out = []
    for k, (x, y, z) in enumerate(pts):
        f = order[k % n]
        s = 0.42 + 0.58 * z                      # nearer = bigger
        a = max(0.0, min(1.0, (z - 0.02) / 0.5)) # edge = faded
        px, py = x * R, y * R
        hot = f[1] in hot_names
        col = LIME if hot else "#ffffff"
        bg = "#1b1d12" if hot else "#16171a"
        label = f"""<div style="color:rgba(255,255,255,0.92); font-weight:700; font-size:{tile * 0.17:.0f}px; margin-top:10px; line-height:1.05; white-space:nowrap">{html.escape(f[li])}</div>""" if z > 0.72 and k < n else ""
        out.append((z, f"""
<div style="position:absolute; left:{px - tile / 2:.0f}px; top:{py - tile / 2:.0f}px; width:{tile}px; text-align:center;
     transform: scale({s:.3f}); opacity:{a:.3f}; z-index:{int(z * 100)}; display:flex; flex-direction:column; align-items:center">
  <div style="width:{tile}px; height:{tile}px; border-radius:{tile * 0.26:.0f}px; background:{bg}; border:2px solid rgba(255,255,255,0.07);
       display:flex; align-items:center; justify-content:center; box-shadow: 0 20px 40px rgba(0,0,0,0.5)">
    <div style="width:{tile * 0.5:.0f}px; height:{tile * 0.5:.0f}px; background:{col};
         -webkit-mask: url('{url(os.path.join(WORK, 'icons', f[0] + '.png'))}') center/contain no-repeat"></div>
  </div>{label}
</div>"""))
    out.sort(key=lambda t: t[0])
    return f"""
<div id="ball" style="position:absolute; left:{w / 2:.0f}px; width:0; height:0;
     ">
  <div style="position:absolute; left:{-R * 1.15:.0f}px; top:{-R * 1.15:.0f}px; width:{R * 2.3:.0f}px; height:{R * 2.3:.0f}px; border-radius:50%;
       background: radial-gradient(circle at 50% 45%, rgba(230,255,90,0.10), rgba(230,255,90,0.0) 62%)"></div>
  {''.join(t[1] for t in out)}
</div>
<script>
  L.push(() => {{
    const ballTop = window.contentTop + 60, ballRoom = {h} - ballTop;
    document.getElementById('ball').style.top = (ballTop + ballRoom / 2) + 'px';
  }});
</script>
"""


def sync_block(w, h, device, lang, shots_phone, shots_pad):
    """An iPad and an iPhone with the same projects, an iCloud between them."""
    ui = UI[lang]
    pad = os.path.join(shots_pad, "home.png")
    phone = os.path.join(shots_phone, "home.png")
    if device == "iphone":
        pw, ph_w, cloud = 1080, 560, 170
    else:
        pw, ph_w, cloud = 1700, 640, 230
    pad_h = pw * 2752 / 2064
    return f"""
<div id="sync" style="position:absolute; left:0; width:{w}px; height:{h}px">
  <div style="position:absolute; left:{w * 0.04:.0f}px; top:0; width:{pw}px; height:{pad_h:.0f}px; border-radius:{pw * 0.045:.0f}px;
       border:{pw * 0.016:.0f}px solid #2f3324; overflow:hidden; background:#000; box-shadow:0 0 0 4px #15170f">
    <img src="{url(pad)}" style="width:100%; display:block">
  </div>
  <div style="position:absolute; right:{w * 0.05:.0f}px; top:{pad_h * 0.46:.0f}px; width:{ph_w}px; height:{ph_w * 2622 / 1206:.0f}px;
       border-radius:{ph_w * 0.15:.0f}px; border:{ph_w * 0.03:.0f}px solid #2f3324; overflow:hidden; background:#000;
       box-shadow:0 0 0 4px #15170f, -30px 40px 80px rgba(0,0,0,0.7)">
    <img src="{url(phone)}" style="width:100%; display:block">
  </div>
  <div style="position:absolute; right:{w * 0.05 + ph_w * 0.5 - cloud * 0.5:.0f}px; top:{pad_h * 0.46 - cloud * 1.05:.0f}px; width:{cloud}px; height:{cloud}px;
       border-radius:50%; background:{LIME}; display:flex; align-items:center; justify-content:center; box-shadow:0 0 0 10px {BG}">
    <div style="width:{cloud * 0.6:.0f}px; height:{cloud * 0.6:.0f}px; background:#000;
         -webkit-mask: url('{url(os.path.join(WORK, 'icons', 'icloud.png'))}') center/contain no-repeat"></div>
  </div>
</div>
<script>
  L.push(() => {{ document.getElementById('sync').style.top = (window.contentTop + 110) + 'px'; }});
</script>
"""


def poster_page(lang, shots):
    w, h = SIZES["poster"]
    title, sub = POSTER[lang]
    phones = [("presets", -9, -1020, 120), ("effects", 0, 0, 0), ("autotune", 9, 1020, 120)]
    fw = 760
    ph = ""
    for mode, rot, dx, dy in phones:
        ph += f"""
<div style="position:absolute; left:{w / 2 - fw / 2 + dx:.0f}px; top:{900 + dy}px; width:{fw}px; height:{fw * 2622 / 1206:.0f}px;
     transform: rotate({rot}deg); border-radius:{fw * 0.15:.0f}px; border:12px solid #2f3324; overflow:hidden; background:#000;
     box-shadow:0 0 0 4px #15170f, 0 40px 120px rgba(0,0,0,0.8); z-index:{3 if rot == 0 else 2}">
  <img src="{url(os.path.join(shots, mode + '.png'))}" style="width:100%; display:block">
</div>"""
    chars = [("10_absolute_cinema", -30, 1860, 700), ("04_explosion_cat", 3170, 1820, 720)]
    ch = "".join(f"""<img src="{url(os.path.join(SVG, c + '.svg'))}" style="position:absolute; left:{x}px; top:{y}px; width:{s}px; height:{s}px; z-index:4">"""
                 for c, x, y, s in chars)
    return f"""<!doctype html><html><head><meta charset="utf-8"><style>{css_base(w, h)}</style></head><body>
<div class="head" style="left:0; width:{w}px; text-align:center; top:190px; font-size:330px; letter-spacing:-0.03em">{title}</div>
<div class="sub" style="left:0; width:{w}px; text-align:center; top:560px; font-size:120px; color:{LIME}; font-weight:600">{html.escape(sub)}</div>
{ph}{ch}
<div style="position:absolute; left:0; right:0; bottom:0; height:420px; background:linear-gradient(to bottom, rgba(13,14,16,0), {BG}); z-index:3"></div>
</body></html>"""


def slide_page(slide, lang, device):
    name, kind, mode, char, *texts = slide
    text = texts[LANGS.index(lang)]
    w, h = SIZES[device]
    shots = os.path.join(WORK, "shots", f"{device}-{UI[lang]}")
    body = head_block(w, h, device, text, char, lang)
    if kind == "shot":
        body += phone_frame(w, h, device, os.path.join(shots, mode + ".png"))
    elif kind == "grid":
        body += grid_block(w, h, device, lang)
    elif kind == "sphere":
        body += sphere_block(w, h, device, lang)
    elif kind == "sync":
        body += sync_block(w, h, device, lang, os.path.join(WORK, "shots", f"iphone-{UI[lang]}"),
                           os.path.join(WORK, "shots", f"ipad-{UI[lang]}"))
    return f"""<!doctype html><html><head><meta charset="utf-8"><style>{css_base(w, h)}</style></head><body>{body}
<script>document.fonts.ready.then(() => L.forEach(f => f()));</script></body></html>"""


def render(page, size, out):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with tempfile.TemporaryDirectory(dir=STAGE) as td:
        p = os.path.join(td, "page.html")
        shot = os.path.join(td, "shot.png")
        with open(p, "w") as f:
            f.write(page)
        # Chrome writes the screenshot but does not always quit: wait for the file, then close it
        proc = subprocess.Popen([CHROME, "--headless", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1",
                                 "--no-first-run", "--no-default-browser-check", "--allow-file-access-from-files",
                                 f"--user-data-dir={os.path.join(td, 'prof')}", f"--window-size={size[0]},{size[1]}",
                                 "--virtual-time-budget=3000", f"--screenshot={shot}", "file://" + p],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        last, t0 = -1, time.time()
        while time.time() - t0 < 120:
            time.sleep(0.5)
            if proc.poll() is not None and not os.path.exists(shot):
                raise SystemExit("Chrome quit without a screenshot")
            if os.path.exists(shot):
                n = os.path.getsize(shot)
                if n > 0 and n == last:
                    break
                last = n
        else:
            proc.kill()
            raise SystemExit("Chrome timed out")
        proc.kill()
        proc.wait()
        # App Store wants no alpha: flatten to an opaque PNG
        subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "100", shot, "--out", shot + ".jpg"], capture_output=True, check=True)
        subprocess.run(["sips", "-s", "format", "png", shot + ".jpg", "--out", out], capture_output=True, check=True)
    print("made", os.path.relpath(out, ASSETS))


def contact_sheet(lang, device):
    """One picture with every slide of a set, numbered, for picking (spares and the two variants of 08 included)."""
    d = os.path.join(ASSETS, lang, device)
    files = sorted(f for f in os.listdir(d) if f.endswith(".png"))
    cols, tw = 5, 460
    th = int(tw * SIZES[device][1] / SIZES[device][0])
    rows = math.ceil(len(files) / cols)
    w, h = cols * (tw + 40) + 40, rows * (th + 110) + 60
    cells = "".join(f"""<div style="position:absolute; left:{40 + (k % cols) * (tw + 40)}px; top:{40 + (k // cols) * (th + 110)}px; width:{tw}px">
  <img src="{url(os.path.join(d, f))}" style="width:{tw}px; height:{th}px; border-radius:24px; display:block; border:2px solid #222">
  <div style="color:#fff; font:700 30px Inter; margin-top:14px">{html.escape(f[:-4].replace('_', ' '))}</div></div>""" for k, f in enumerate(files))
    page = f"""<!doctype html><html><head><meta charset="utf-8"><style>{css_base(w, h)} body {{ background:#000 }}</style></head>
<body>{cells}<script>window.L = [];</script><script>document.fonts.ready.then(() => L.forEach(f => f()));</script></body></html>"""
    render(page, (w, h), os.path.join(ASSETS, f"contact_{lang}_{device}.png"))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lang", default="en,cs,sk")
    ap.add_argument("--device", default="iphone,ipad,poster")
    ap.add_argument("--only", default="")
    ap.add_argument("--sheet", action="store_true", help="only the contact sheet of each set")
    a = ap.parse_args()
    only = [s for s in a.only.split(",") if s]
    if a.sheet:
        for lang in a.lang.split(","):
            for device in a.device.split(","):
                if device != "poster":
                    contact_sheet(lang, device)
        return
    for lang in a.lang.split(","):
        for device in a.device.split(","):
            if device == "poster":
                if not only or "poster" in only:
                    render(poster_page(lang, os.path.join(WORK, "shots", f"iphone-{UI[lang]}")), SIZES["poster"],
                           os.path.join(ASSETS, lang, f"search_{lang}_3840x2560.png"))
                continue
            for s in SLIDES:
                if only and not any(o in s[0] for o in only):
                    continue
                render(slide_page(s, lang, device), SIZES[device], os.path.join(ASSETS, lang, device, s[0] + ".png"))


if __name__ == "__main__":
    main()
