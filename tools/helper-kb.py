#!/usr/bin/env python3
"""Builds the Helper's knowledge base (Bombocut/Helper/Knowledge.json) from the app itself, so it can only say
what is really there:

- tools: every ToolButton / ToolLabel in the editor's bottom bar (Editor/EditorView.swift), with what has to be
  selected for it to show and whether it is Advanced (Pro) only
- tips: the tips shown while importing and exporting (Home/ImportWait.swift)
- switches: every OnOffRow with a description (settings and panels)

English comes from the code, Czech from Localizable.xcstrings. Nothing is written by hand except the few
sentences that say where a tool is (CONTEXTS below).

  python3 tools/helper-kb.py           writes Knowledge.json
  python3 tools/helper-kb.py --check   fails when Knowledge.json is out of date, a Czech text is missing,
                                       or a guide points at an anchor that isn't in the app (CI runs this)
"""
import json, re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "Bombocut"
OUT = APP / "Helper" / "Knowledge.json"

# What has to be selected for each bottom bar, and how a guide gets there. `until` is a tool that only that
# bar has, so the Helper knows the user got there.
CONTEXTS = {
    "none": {"until": "Text",
             "en": "Tap an empty spot on the timeline so nothing is selected, then find it in the tools at the bottom.",
             "cs": "Ťukni do prázdného místa v timeline, ať není nic vybrané, a najdeš ho v nástrojích dole."},
    "clip": {"until": "Filters",
             "en": "Select a clip on the timeline, then find it in the tools at the bottom.",
             "cs": "Vyber klip v timeline a najdeš ho v nástrojích dole."},
    "layer": {"until": "Composite",
              "en": "Select a text, picture or video layer above your clips, then find it in the tools at the bottom.",
              "cs": "Vyber text, obrázek nebo video ve vrstvách nad klipy a najdeš ho v nástrojích dole."},
    "captions": {"until": "Style",
                 "en": "Select the captions on the timeline, then find it in the tools at the bottom.",
                 "cs": "Vyber titulky v timeline a najdeš ho v nástrojích dole."},
    "sound": {"until": "Fades",
              "en": "Select a sound or song on the timeline, then find it in the tools at the bottom.",
              "cs": "Vyber zvuk nebo písničku v timeline a najdeš ho v nástrojích dole."},
    "stack": {"until": "Open stack",
              "en": "Select a Stack on the timeline, then find it in the tools at the bottom.",
              "cs": "Vyber Stack v timeline a najdeš ho v nástrojích dole."},
    "adjustment": {"until": "Opacity",
                   "en": "Select an adjustment layer on the timeline, then find it in the tools at the bottom.",
                   "cs": "Vyber vrstvu úprav v timeline a najdeš ho v nástrojích dole."},
}
# When a tool is in several bars, the guide goes to the first of these.
PRIORITY = ["clip", "none", "layer", "captions", "sound", "stack", "adjustment"]
PRO_NOTE = {"en": "Only in Advanced mode (Settings > Interface).", "cs": "Jen v režimu Pokročilý (Nastavení > Rozhraní)."}

# Panels that switches live in (file -> tool that opens it); settings files get "Settings > group".
PANELS = {
    "CaptionsSheet.swift": "Captions",
    "CropSheet.swift": "Crop",   # Invert lives in the crop (its own tool since 1.4 18)
    "FXSheet.swift": "Effects",
    "OverlaySheet.swift": "Edit",
}
# A few switches sit in a file with several panels.
PANEL_BY_TITLE = {"Remove noise": "Speech", "Enhance voice": "Speech"}
# Switches on the export page (opened by the Export button at the top right).
EXPORT_PAGE = {"HDR export", "BOMBOCUT end card"}
SETTINGS_FILES = {"UIMode.swift", "CloudSettings.swift", "DefaultsSettings.swift"}


def load_strings():
    d = json.loads((APP / "Localizable.xcstrings").read_text(encoding="utf-8"))
    cs = {}
    for k, v in d["strings"].items():
        u = v.get("localizations", {}).get("cs", {}).get("stringUnit", {})
        if u.get("value"):
            cs[k] = u["value"]
    return cs


CS = {}
MISSING = []


def both(en):
    if en not in CS:
        MISSING.append(en)
    return {"en": en, "cs": CS.get(en, en)}


LABEL = re.compile(r'label:\s*(?:[^"\n]*\?\s*)?"([^"]+)"(?:\s*:\s*"([^"]+)")?')


def tool_occurrences():
    """(label, context, pro) for every tool in the bottom bars."""
    raw = (APP / "Editor" / "EditorView.swift").read_text(encoding="utf-8").split("\n")
    # a ToolButton whose label is on the next line: read the two as one
    src = []
    for l in raw:
        if src and ("ToolButton(" in src[-1] or "ToolLabel(" in src[-1]) and "label:" not in src[-1]:
            src[-1] = src[-1] + " " + l.strip()
        else:
            src.append(l)
    sections = []  # (start line, end marker, fixed context or None)
    for i, l in enumerate(src):
        if "private var toolScroller" in l:
            sections.append((i, None))
        elif "private func soundTools" in l:
            sections.append((i, "sound"))
        elif "private var adjustmentTools" in l:
            sections.append((i, "adjustment"))
        elif "private func stackTools" in l:
            sections.append((i, "stack"))
    out = []
    for start, fixed in sections:
        stack = []  # text of each open brace's line
        depth_started = False
        for l in src[start:]:
            ctx = fixed
            if ctx is None:
                # the row around all the bars (ToolRow(grouped: ... model.pick == nil) on the Mac) is not a branch
                joined = " ".join(x for x in stack if "ToolRow(" not in x)
                if "voiceover" in joined or "slip != nil" in joined or "model.pick" in joined:
                    ctx = "skip"
                elif "selectedAudioIndex" in joined:
                    ctx = "sound"
                elif "isAdjustment" in joined:
                    ctx = "adjustment"
                elif "selectedOverlayIndex" in joined:
                    ctx = "layer"
                elif "captionsSelected" in joined:
                    ctx = "captions"
                elif "selectedStackIndex" in joined:
                    ctx = "stack"
                elif "selectedIndex" in joined:
                    ctx = "clip"
                elif "} else {" in joined:
                    ctx = "none"
                else:
                    ctx = "skip"
            if ("ToolButton(" in l or "ToolLabel(" in l) and ctx != "skip":
                pro = any(re.search(r"\bif pro\b", s) for s in stack) or bool(re.search(r"\bif pro\b", l))
                for m in LABEL.finditer(l):
                    for lab in m.groups():
                        if lab:
                            out.append((lab, ctx, pro))
            for ch in l:
                if ch == "{":
                    stack.append(l)
                    depth_started = True
                elif ch == "}":
                    if stack:
                        stack.pop()
            if depth_started and not stack:
                break
    return out


def tips():
    src = (APP / "Home" / "ImportWait.swift").read_text(encoding="utf-8")
    return re.findall(r'ImportTip\(text: "([^"]+)"', src)


def switches():
    """(title, subtitle, where, tool) for every OnOffRow with a description."""
    out = []
    for f in sorted(APP.rglob("*.swift")):
        text = f.read_text(encoding="utf-8")
        for m in re.finditer(r'OnOffRow\(title:\s*"([^"]+)",\s*subtitle:\s*"([^"]+)"', text):
            title, sub = m.group(1), m.group(2)
            where, tool = None, None
            if f.name in SETTINGS_FILES:
                groups = re.findall(r'group\("([^"]+)"\)', text[:m.start()])
                group = groups[-1] if groups else {"CloudSettings.swift": "iCloud", "DefaultsSettings.swift": "Defaults"}.get(f.name)
                where = {"en": "Settings", "cs": CS.get("Settings", "Nastavení")}
                if group:
                    g = both(group)
                    where = {"en": where["en"] + " > " + g["en"], "cs": where["cs"] + " > " + g["cs"]}
            elif title in EXPORT_PAGE:
                where = {"en": "On the export page: tap Export at the top right.",
                         "cs": "Na stránce exportu: ťukni na Export vpravo nahoře."}
                tool = "@export"
            else:
                tool = PANEL_BY_TITLE.get(title) or PANELS.get(f.name)
                if tool:
                    t = both(tool)
                    where = {"en": "In the %s panel" % t["en"], "cs": "V panelu %s" % t["cs"]}
            out.append((title, sub, where, tool))
    return out


def strip_tip(s):
    s = re.sub(r"^Tip:\s*", "", s)
    return s[:1].upper() + s[1:]


def build():
    global CS
    CS = load_strings()
    entries = []

    tip_texts = tips()
    occ = tool_occurrences()
    labels = []
    for lab, _, _ in occ:
        if lab not in labels:
            labels.append(lab)
    for lab in labels:
        ctxs = [c for c in PRIORITY if any(o[0] == lab and o[1] == c for o in occ)]
        primary = ctxs[0]
        pro = all(o[2] for o in occ if o[0] == lab and o[1] == primary)
        related = [t for t in tip_texts if re.search(r"\b" + re.escape(lab) + r"\b", t)][:2]
        en_text = " ".join(strip_tip(t) for t in related)
        cs_text = " ".join(strip_tip(both(t)["cs"]) for t in related)
        where = dict(CONTEXTS[primary])
        where = {"en": where["en"], "cs": where["cs"]}
        if pro:
            where = {k: where[k] + " " + PRO_NOTE[k] for k in where}
        entries.append({
            "id": "tool." + lab,
            "kind": "tool",
            "title": both(lab),
            "text": {"en": en_text, "cs": cs_text},
            "where": where,
            "anchor": "tool." + lab,
            "context": primary,
            "until": "tool." + CONTEXTS[primary]["until"],
            "contexts": ctxs,
            "pro": pro,
        })

    for t in tip_texts:
        b = both(t)
        entries.append({
            "id": "tip." + re.sub(r"[^a-z0-9]+", "-", strip_tip(t).lower())[:48].strip("-"),
            "kind": "tip",
            "title": None,
            "text": {"en": strip_tip(b["en"]), "cs": strip_tip(b["cs"])},
            "where": None, "anchor": None, "context": None, "until": None, "contexts": [], "pro": False,
        })

    for title, sub, where, tool in switches():
        ctx = None
        if tool == "@export":
            entries.append({
                "id": "switch." + re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-"),
                "kind": "switch", "title": both(title), "text": both(sub), "where": where,
                "anchor": "editor.export", "context": "editor", "until": None, "contexts": [], "pro": False,
            })
            continue
        if tool:
            ctx = next((c for c in PRIORITY if any(o[0] == tool and o[1] == c for o in occ)), None)
        entries.append({
            "id": "switch." + re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-"),
            "kind": "switch",
            "title": both(title),
            "text": both(sub),
            "where": where,
            "anchor": ("tool." + tool) if tool and ctx else None,
            "context": ctx,
            "until": ("tool." + CONTEXTS[ctx]["until"]) if ctx else None,
            "contexts": [ctx] if ctx else [],
            "pro": False,
        })

    # the same switch in two panels (Shadow in texts and captions...) only once
    seen, unique = set(), []
    for e in entries:
        if e["id"] in seen:
            continue
        seen.add(e["id"])
        unique.append(e)
    return {"version": 1, "source": "tools/helper-kb.py", "entries": unique}


def anchors_in_app():
    ids = set()
    consts = {}
    guides_src = (APP / "Helper" / "HelperGuides.swift").read_text(encoding="utf-8")
    for m in re.finditer(r'static let (\w+) = "([^"]+)"', guides_src):
        consts[m.group(1)] = m.group(2)
    for f in APP.rglob("*.swift"):
        for m in re.finditer(r"\.helperAnchor\(HelperAnchor\.(\w+)\)", f.read_text(encoding="utf-8")):
            if m.group(1) in consts:
                ids.add(consts[m.group(1)])
    # anchor: parameter of HelperButton
    for f in APP.rglob("*.swift"):
        for m in re.finditer(r"HelperButton\(anchor: HelperAnchor\.(\w+)", f.read_text(encoding="utf-8")):
            ids.add(consts[m.group(1)])
    for lab, _, _ in tool_occurrences():
        ids.add("tool." + lab)
    return ids, consts, guides_src


def check_guides():
    """Every anchor a guide or step points at has to be marked somewhere in the app."""
    ids, consts, src = anchors_in_app()
    problems = []
    for m in re.finditer(r"HelperAnchor\.(\w+)(?!\()", src):
        name = m.group(1)
        if name in consts and consts[name] not in ids:
            problems.append("anchor %s (%s) is used by a guide but no view is marked with it" % (name, consts[name]))
    for m in re.finditer(r'HelperAnchor\.tool\("([^"]+)"\)', src):
        if "tool." + m.group(1) not in ids:
            problems.append('tool "%s" is used by a guide but there is no such tool in the editor' % m.group(1))
    for c in CONTEXTS.values():
        if "tool." + c["until"] not in ids:
            problems.append('context tool "%s" is not in the editor' % c["until"])
    return sorted(set(problems))


def main():
    kb = build()
    text = json.dumps(kb, ensure_ascii=False, indent=1) + "\n"
    problems = check_guides()
    missing = sorted(set(MISSING))
    if "--check" in sys.argv:
        ok = True
        if not OUT.exists() or OUT.read_text(encoding="utf-8") != text:
            print("Knowledge.json is out of date: run python3 tools/helper-kb.py and commit it")
            ok = False
        for p in problems:
            print(p)
            ok = False
        for m in missing:
            print("no Czech text for: " + m)
            ok = False
        print("Helper knowledge: %d entries, %s" % (len(kb["entries"]), "OK" if ok else "PROBLEMS"))
        sys.exit(0 if ok else 1)
    OUT.write_text(text, encoding="utf-8")
    kinds = {}
    for e in kb["entries"]:
        kinds[e["kind"]] = kinds.get(e["kind"], 0) + 1
    print("wrote %s: %s" % (OUT.relative_to(ROOT), kinds))
    for p in problems:
        print("PROBLEM: " + p)
    for m in missing:
        print("no Czech text for: " + m)


if __name__ == "__main__":
    main()
