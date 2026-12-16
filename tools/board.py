#!/usr/bin/env python3
"""Safe kanban board updates for the chief (stdlib only).

The board page keeps its state as JSON in <script type="application/json" id="state">. Hand edits break it easily
(a raw Windows path is an invalid JSON escape; a note containing "</script>" would end the script tag), so every
change goes through this tool.

The local copy lives at one fixed path, BOARD below (store/board/board.html, private and uncommitted), next to
version.txt (the live version id it matches), ops/ (the OPS files you applied), backup/ (the last 10 copies) and
agent-log.md. FILE is optional: leave it out and BOARD is used.

Usage:
  python tools/board.py [FILE] where                    path, recorded live version, card count (start of every session)
  python tools/board.py [FILE] check                    validate only
  python tools/board.py [FILE] show [col]               list cards (optionally one column)
  python tools/board.py [FILE] apply OPS.json [--write] apply ops; dry run unless --write
  python tools/board.py [FILE] stamp VERSION            record the version id your publish returned
  python tools/board.py pull DOWNLOADED.html VERSION    validate a fresh copy of the live page and make it BOARD

OPS.json is a JSON list. Write it with the Write tool, not a shell heredoc. Ops:
  {"op": "add",  "card": {"id": "S1", "col": "next", "tag": "engine", "owner": "eng", "title": "...", "note": "..."}}
  {"op": "set",  "id": "S1", "col": "done", "note": "..."}      any card fields except id
  {"op": "note+", "id": "S1", "text": "Landed abc1234."}        append to the note
  {"op": "del",  "id": "S1"}
  {"op": "log",  "agent": "eng", "card": "S1", "outcome": "fail", "friction": "..."}   one line in agent-log.md (on --write)
Paths in notes: use forward slashes (C:/Users/...). A backslash in JSON must be doubled, or OPS.json fails to load,
which is the point: nothing is written then.

Cards carry no dates: order within a column is priority, first is next.

After --write: publish FILE (publish_files with its path, base_version = version.txt), then `stamp` the new version.
"""
import json, re, sys, os, tempfile, datetime, hashlib, shutil

COLS = {"next", "doing", "waiting", "done"}
TAGS = {"engine", "app", "audio", "ci", "store", "harness"}
OWNERS = {"you", "chief", "eng"}
KEYS = ["id", "col", "tag", "owner", "title", "note"]
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BOARD = os.path.join(ROOT, "store", "board", "board.html")
AGENT_LOG = os.path.join(ROOT, "store", "board", "agent-log.md")
CMDS = {"where", "check", "show", "apply", "stamp", "pull"}
STATE = re.compile(r'(<script type="application/json" id="state">)(.*?)(</script>)', re.S)


def load_text(h, name="page"):
    m = STATE.search(h)
    if not m:
        sys.exit(f"{name}: no state script found")
    return h, m, json.loads(m.group(2))


def load(path):
    return load_text(open(path, encoding="utf-8").read(), path)


def problems(s):
    out, seen = [], set()
    for c in s.get("cards", []):
        cid = c.get("id", "?")
        if cid in seen:
            out.append(f"{cid}: duplicate id")
        seen.add(cid)
        for k in KEYS:
            if not isinstance(c.get(k), str):
                out.append(f"{cid}: '{k}' missing or not a string")
        for k in c:
            if k not in KEYS:
                out.append(f"{cid}: unknown field {k!r} (the page doesn't show it; put it in the note)")
        if c.get("col") not in COLS:
            out.append(f"{cid}: col {c.get('col')!r} not in {sorted(COLS)}")
        if c.get("tag") not in TAGS:
            out.append(f"{cid}: tag {c.get('tag')!r} not in {sorted(TAGS)}")
        if c.get("owner") not in OWNERS:
            out.append(f"{cid}: owner {c.get('owner')!r} not in {sorted(OWNERS)}")
        if not str(c.get("title", "")).strip():
            out.append(f"{cid}: empty title")
        text = str(c.get("note", "")) + str(c.get("title", ""))
        if "\\" in text:
            out.append(f"{cid}: backslash in text (use forward slashes in paths)")
        if re.search(r"[\x00-\x08\x0b-\x1f\x7f]", text):
            out.append(f"{cid}: control character in text")
    return out


def dump(s):
    j = json.dumps(s, ensure_ascii=False, indent=None)
    # Keep the JSON safe inside <script>: no '<', '>' or '&' as raw characters (all still valid JSON).
    return j.replace("<", "\\u003c").replace(">", "\\u003e").replace("&", "\\u0026")


def apply(s, ops, lines):
    cards = s["cards"]
    by = {c["id"]: c for c in cards}
    log = []
    for o in ops:
        op = o.get("op")
        if op == "log":
            row = [datetime.date.today().isoformat()] + [str(o.get(k, "")).replace("|", "/").replace("\n", " ").strip()
                                                         for k in ("agent", "card", "outcome", "friction")]
            lines.append(" | ".join(row))
            log.append(f"log: {' | '.join(row[1:])[:80]}")
        elif op == "add":
            c = {k: o["card"].get(k, "") for k in KEYS}
            extra = [k for k in o["card"] if k not in KEYS]
            if extra:
                sys.exit(f"add {c['id']}: unknown field(s) {extra}")
            if c["id"] in by:
                sys.exit(f"add: id {c['id']} already exists")
            cards.append(c); by[c["id"]] = c
            log.append(f"+ {c['id']} [{c['col']}] {c['title'][:70]}")
        elif op in ("set", "note+", "del"):
            c = by.get(o.get("id"))
            if not c:
                sys.exit(f"{op}: no card {o.get('id')!r}")
            if op == "del":
                cards.remove(c); del by[c["id"]]
                log.append(f"- {c['id']} {c['title'][:70]}")
            elif op == "note+":
                c["note"] = (c["note"].rstrip() + " " + o["text"]).strip()
                log.append(f"~ {c['id']} note += {o['text'][:60]}")
            else:
                for k, v in o.items():
                    if k in ("op", "id"):
                        continue
                    if k not in KEYS:
                        sys.exit(f"set {c['id']}: unknown field {k!r}")
                    log.append(f"~ {c['id']} {k}: {str(c[k])[:40]!r} -> {str(v)[:40]!r}")
                    c[k] = v
        else:
            sys.exit(f"unknown op {op!r}")
    s["updated"] = datetime.date.today().isoformat()
    return log


def main(a):
    try:
        sys.stdout.reconfigure(encoding="utf-8")  # Windows console is cp1252; cards use arrows and dashes
    except Exception:
        pass
    if not a:
        sys.exit(__doc__)
    if a[0] == "pull":
        return pull(a[1:])
    if a[0] in CMDS:
        a = [BOARD] + a
    if len(a) < 2:
        sys.exit(__doc__)
    path, cmd = a[0], a[1]
    vfile = os.path.join(os.path.dirname(os.path.abspath(path)), "version.txt")
    if cmd == "stamp":
        if len(a) < 3 or not re.fullmatch(r"[0-9A-Za-z_.:-]{4,80}", a[2]):
            sys.exit("stamp needs the version id the publish returned")
        open(vfile, "w", encoding="utf-8").write(a[2] + "\n")
        print(f"recorded live version {a[2]}")
        return
    if not os.path.exists(path):
        sys.exit(f"{path} missing: read the live board once, save it, and run `board.py pull <file> <version>`")
    h, m, s = load(path)
    if cmd == "where":
        v = open(vfile, encoding="utf-8").read().strip() if os.path.exists(vfile) else "(none: stamp after your next publish)"
        print(f"{path}\nrecorded live version: {v}\n{len(s['cards'])} cards, sha256 {hashlib.sha256(h.encode('utf-8')).hexdigest()[:12]}")
        print("compare with get_artifact's version: same = edit this file; different = pull a fresh copy first")
        return
    if cmd == "check":
        p = problems(s)
        print("\n".join(p) or f"ok: {len(s['cards'])} cards")
        sys.exit(1 if p else 0)
    if cmd == "show":
        col = a[2] if len(a) > 2 else None
        for c in s["cards"]:
            if col is None or c["col"] == col:
                print(f"{c['id']:>5} {c['col']:<8} {c['owner']:<6} {c['tag']:<8} {c['title'][:80]}")
        return
    if cmd == "apply":
        if len(a) < 3:
            sys.exit("apply needs the OPS.json path")
        before = set(problems(s))
        try:
            ops = json.load(open(a[2], encoding="utf-8"))
        except json.JSONDecodeError as e:
            sys.exit(f"{a[2]} is not valid JSON ({e}); nothing written. Paths: use forward slashes.")
        lines = []
        log = apply(s, ops, lines)
        new = [p for p in problems(s) if p not in before]
        print("\n".join(log))
        if new:
            sys.exit("NOT written, new problems:\n" + "\n".join(new))
        page = h[:m.start(2)] + dump(s) + h[m.end(2):]
        _, m2, s2 = load_text(page)
        if not (s2 == s and page.count("</script>") == h.count("</script>") and "</script>" not in m2.group(2)):
            sys.exit("NOT written: the page did not round-trip (state changed or a script tag was broken)")
        if "--write" not in a:
            print("dry run (add --write to save)")
            return
        d = os.path.dirname(os.path.abspath(path))
        backup(path)
        fd, tmp = tempfile.mkstemp(dir=d, suffix=".html")
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as f:
            f.write(page)
        os.replace(tmp, path)
        if lines:
            with open(AGENT_LOG, "a", encoding="utf-8") as f:
                f.write("\n".join(lines) + "\n")
        print(f"written: {path} ({len(s['cards'])} cards). Now publish it (publish_files, path above), then stamp.")
        return
    sys.exit(__doc__)


def backup(path):
    """Keep the last 10 copies of the board beside it."""
    bdir = os.path.join(os.path.dirname(os.path.abspath(path)), "backup")
    os.makedirs(bdir, exist_ok=True)
    shutil.copy2(path, os.path.join(bdir, datetime.datetime.now().strftime("%Y%m%d-%H%M%S-%f") + ".html"))
    for old in sorted(os.listdir(bdir))[:-10]:
        os.remove(os.path.join(bdir, old))


def pull(a):
    """Make a freshly downloaded copy of the live page the local BOARD, after the same checks apply uses."""
    if len(a) < 2:
        sys.exit("pull needs the downloaded file and the version id it came from")
    src, version = a[0], a[1]
    h, m, s = load(src)
    p = problems(s)
    if p:
        print("warning, the live board already has problems (fix them with ops):\n" + "\n".join(p[:20]))
    os.makedirs(os.path.join(os.path.dirname(BOARD), "ops"), exist_ok=True)
    if os.path.exists(BOARD):
        backup(BOARD)
    if os.path.abspath(src) != os.path.abspath(BOARD):
        shutil.copyfile(src, BOARD)
    open(os.path.join(os.path.dirname(BOARD), "version.txt"), "w", encoding="utf-8").write(version + "\n")
    print(f"{BOARD}: {len(s['cards'])} cards, live version {version}")


if __name__ == "__main__":
    main(sys.argv[1:])
