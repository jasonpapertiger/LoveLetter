#!/usr/bin/env python3
"""Benchmark history, coverage map and bug trends for LoveLetter, drawn into one page: Benchmarks/report.html.

  bench_report.py record <runs dir> <Benchmarks dir>     merge a bench run, append it to history.jsonl
  bench_report.py coverage <xccov.json> <Benchmarks dir> save the coverage map from an xccov report
  bench_report.py report <Benchmarks dir>                redraw report.html (reads git and crash logs too)
  bench_report.py accept <Benchmarks dir>                approve the newest run by hand (a slowdown on purpose)

Called by scripts/bench.sh and scripts/coverage.sh. Standard library only (macOS's python3).
"""
import datetime as dt
import glob
import html
import json
import os
import re
import statistics
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], capture_output=True, text=True).stdout.strip()


# ---------------------------------------------------------------- areas

AREAS = [  # (area, file-path pattern), first match wins
    ("Inbox list", r"UI/(ThreadListView|Swipe|SenderAvatar)\.swift"),
    ("Reading", r"UI/(ReadingView|ConversationView|HTMLMessageView|PaperGrain)\.swift|Sync/ConversationLayout|Shared/(HTMLSanitizer|MailSplitter|RichText|InlineImageStore)"),
    ("Composer", r"UI/ReplyComposer|App/Composer|GmailService/MIMEBuilder|Shared/ReplyDrafter|Sync/(ScheduledSends|DemoOutbox)"),
    ("Sidebar", r"UI/SidebarView"),
    ("Settings", r"UI/SettingsView|App/ReaderSettings"),
    ("Assistant", r"Assistant|ClaudeRunner|PitchClassifier"),
    ("Sync", r"Sync/|App/AppModel\.swift"),
    ("Gmail API", r"GmailService/"),
    ("Sign-in", r"Auth/|UI/SignInView"),
    ("People", r"People|GoogleContacts"),
    ("Design system", r"UI/(DesignSystem|Theme|Formatters|RootView|MailView|LayoutProbe)"),
    ("Other", r"."),
]
VIEW_AREAS = {"Inbox list", "Reading", "Composer", "Sidebar", "Settings", "Assistant", "Sign-in", "Design system"}


def area_of(path):
    for name, pattern in AREAS:
        if re.search(pattern, path):
            return name
    return "Other"


# ---------------------------------------------------------------- approval

# What a run must meet to be approved. A run fails a check when it's worse than the recent approved builds by more
# than both the percentage and the amount (so noise on small numbers doesn't fail it), or past the hard limit.
CHECKS = [  # (metric, label, unit, higher is better, allowed %, allowed amount, hard limit)
    ("launch_ms", "Launch", "ms", False, 20, 60, 1000),
    ("scroll_p95_ms", "Inbox scroll p95", "ms", False, 25, 2, 16.7),
    ("anim_inbox_scroll_fps", "Inbox scroll on screen", "fps", True, 10, 6, 55),
    ("open_text_median_ms", "Open a text email", "ms", False, 20, 15, 250),
    ("open_html_median_ms", "Open an HTML email", "ms", False, 20, 15, 300),
    ("anim_dropped_total", "Dropped frames", "frames", False, 25, 30, None),
    ("scroll_memory_peak_mb", "Peak memory while scrolling", "MB", False, 20, 50, None),
    ("scroll_memory_growth_mb", "Memory growth over 3 passes", "MB", False, None, None, 20),
]
BASELINE_RUNS = 5


def judge(metrics, history):
    """Compares a run with the median of the last few approved runs. Returns (approved, checks)."""
    earlier = [h for h in history if h.get("verdict", {}).get("approved", True)][-BASELINE_RUNS:]
    checks = []
    for key, label, unit, higher, pct, amount, limit in CHECKS:
        if key not in metrics:
            continue
        value = metrics[key]
        past = [h["metrics"][key] for h in earlier if key in h.get("metrics", {})]
        baseline = statistics.median(past) if past else None
        reasons = []
        if limit is not None and (value < limit if higher else value > limit):
            reasons.append(f"past the limit of {limit} {unit}")
        if baseline is not None and pct is not None:
            worse = (baseline - value) if higher else (value - baseline)
            if worse > amount and worse > abs(baseline) * pct / 100:
                reasons.append(f"{worse:.1f} {unit} worse than recent builds ({baseline:.1f})")
        checks.append({"metric": key, "label": label, "unit": unit, "value": round(value, 2),
                       "baseline": None if baseline is None else round(baseline, 2),
                       "ok": not reasons, "why": "; ".join(reasons)})
    return all(c["ok"] for c in checks), checks


def accept(out):
    """Marks the newest run approved (a slowdown that's on purpose); it then counts toward the baseline."""
    path = os.path.join(out, "history.jsonl")
    lines = [json.loads(l) for l in open(path) if l.strip()]
    if not lines:
        print("bench: no runs to accept"); return
    lines[-1].setdefault("verdict", {})["approved"] = True
    lines[-1]["verdict"]["accepted_by_hand"] = True
    with open(path, "w") as f:
        f.writelines(json.dumps(l, sort_keys=True) + "\n" for l in lines)
    latest = os.path.join(out, "latest.json")
    if os.path.exists(latest):
        data = json.load(open(latest))
        data["entry"] = lines[-1]
        json.dump(data, open(latest, "w"))
    print(f"bench: {lines[-1]['commit']} accepted; it now counts toward the baseline")


# ---------------------------------------------------------------- record

def record(runs, out):
    full = json.load(open(os.path.join(runs, "full.json")))
    metrics = dict(full.get("metrics", {}))
    launches = [json.load(open(p)).get("metrics", {}) for p in sorted(glob.glob(os.path.join(runs, "launch-*.json")))]
    values = [m["launch_ms"] for m in launches if "launch_ms" in m]
    if values:
        metrics["launch_ms"] = statistics.median(values)
        metrics["launch_spread_ms"] = max(values) - min(values)
    animations = full.get("series", {}).get("animations", {})
    metrics["anim_dropped_total"] = sum(a.get("dropped", 0) for a in animations.values())
    entry = {
        "date": dt.datetime.now().isoformat(timespec="seconds"),
        "commit": git("rev-parse", "--short", "HEAD"),
        "subject": git("log", "-1", "--format=%s"),
        "branch": git("rev-parse", "--abbrev-ref", "HEAD"),
        "dirty": bool(git("status", "--porcelain", "--untracked-files=no")),
        "metrics": {k: round(v, 2) for k, v in metrics.items()},
    }
    path = os.path.join(out, "history.jsonl")
    history = [json.loads(l) for l in open(path) if l.strip()] if os.path.exists(path) else []
    approved, checks = judge(entry["metrics"], history)
    entry["verdict"] = {"approved": approved, "checks": checks}
    with open(os.path.join(out, "history.jsonl"), "a") as f:
        f.write(json.dumps(entry, sort_keys=True) + "\n")
    json.dump({"entry": entry, "series": full.get("series", {})}, open(os.path.join(out, "latest.json"), "w"))
    m = entry["metrics"]
    print(f"bench: launch {m.get('launch_ms', 0):.0f} ms · scroll p95 {m.get('scroll_p95_ms', 0):.1f} ms · "
          f"open text {m.get('open_text_median_ms', 0):.0f} ms / HTML {m.get('open_html_median_ms', 0):.0f} ms · "
          f"{m.get('anim_dropped_total', 0):.0f} dropped frames · scroll memory +{m.get('scroll_memory_growth_mb', 0):.0f} MB")
    if approved:
        print("bench: APPROVED, nothing got worse")
    else:
        print("bench: NOT APPROVED")
        for c in checks:
            if not c["ok"]:
                print(f"  {c['label']}: {c['value']} {c['unit']}, {c['why']}")
        print("  If that's on purpose: scripts/bench.sh --accept")
    open(os.path.join(out, ".verdict"), "w").write("approved" if approved else "rejected")


# ---------------------------------------------------------------- coverage

SYNC_FUNCTIONS = re.compile(r"refresh|sync|triage|commit|undo|reconcile|trash|spam|setUnread|toggleUnread|toggleStar|"
                            r"deleteForever|emptyTrash|upsert|fetchThreads|trimCache|modify|label", re.I)


def coverage(report_path, out):
    report = json.load(open(report_path))
    target = next((t for t in report.get("targets", []) if t.get("name", "").startswith("LoveLetter.app")), None)
    if not target:
        target = next(t for t in report["targets"] if "Tests" not in t.get("name", ""))
    files = []
    for f in target.get("files", []):
        path = f["path"]
        rel = path.split("/LoveLetter/", 1)[-1] if "/LoveLetter/" in path else os.path.basename(path)
        rel = re.sub(r"^.*?(App|Auth|GmailService|Shared|Sync|UI)/", r"\1/", rel)
        functions = [{"name": fn["name"], "lines": fn["executableLines"], "covered": fn["coveredLines"]}
                     for fn in f.get("functions", []) if fn.get("executableLines", 0) > 0]
        files.append({"path": rel, "area": area_of(rel), "lines": f["executableLines"], "covered": f["coveredLines"],
                      "functions": functions})
    tests = sorted(os.path.basename(p)[:-6] for p in glob.glob(os.path.join(ROOT, "LoveLetterTests", "*.swift")))
    data = {"date": dt.datetime.now().isoformat(timespec="seconds"), "commit": git("rev-parse", "--short", "HEAD"),
            "files": files, "tests": tests}
    json.dump(data, open(os.path.join(out, "coverage.json"), "w"))
    total = sum(f["lines"] for f in files) or 1
    print(f"coverage: {sum(f['covered'] for f in files) / total * 100:.0f}% of {total} lines")


# ---------------------------------------------------------------- bugs and crashes

FIX_WORDS = re.compile(r"\b(fix(es|ed)?|bug|crash(es|ed)?|broken|wrong|regression|again|kept|stuck|lost|no longer|"
                       r"never|instead of|doesn.t|didn.t|wasn.t|isn.t|not clipped)\b", re.I)


def bug_history():
    """Fix commits by area and week (an area counts once per commit, from the app files it changed)."""
    log = git("log", "--since=26 weeks ago", "--format=@@%ad|%s", "--date=short", "--name-only")
    fixes = []
    for chunk in log.split("@@")[1:]:
        lines = chunk.strip().split("\n")
        date, subject = lines[0].split("|", 1)
        if not FIX_WORDS.search(subject):
            continue
        paths = [p for p in lines[1:] if p.startswith("LoveLetter/") and p.endswith(".swift")]
        for area in sorted({area_of(p) for p in paths}) or ["Other"]:
            fixes.append({"date": date, "area": area, "subject": subject})
    return fixes


def crash_history():
    """The app's crash reports on this Mac (crashes in the test host are left out)."""
    crashes = []
    for path in glob.glob(os.path.expanduser("~/Library/Logs/DiagnosticReports/LoveLetter*.ips")):
        try:
            head, body = open(path).read().split("\n", 1)
            header, report = json.loads(head), json.loads(body)
        except Exception:
            continue
        images = report.get("usedImages", [])
        if any("XCTest" in (i.get("name") or "") for i in images):
            continue
        thread = next((t for t in report.get("threads", []) if t.get("triggered")), {})
        source = next((fr.get("sourceFile") for fr in thread.get("frames", []) if fr.get("sourceFile", "").endswith(".swift")), "")
        crashes.append({"date": header.get("timestamp", "")[:10], "area": area_of(source) if source else "Other",
                        "file": os.path.basename(source)})
    return crashes


# ---------------------------------------------------------------- drawing

def esc(s):
    return html.escape(str(s), quote=True)


def line_chart(points, title, unit, lower_is_better=True, width=300, height=110, labels=None):
    """points: list of numbers (one per build)."""
    if not points:
        return f'<figure class="card"><figcaption>{esc(title)}</figcaption><p class="empty">No runs yet</p></figure>'
    lo, hi = min(points), max(points)
    if hi == lo:
        hi = lo + 1
    pad = (hi - lo) * 0.15
    lo, hi = max(0, lo - pad), hi + pad
    n = len(points)
    def x(i): return 8 + (width - 16) * (i / (n - 1) if n > 1 else 0.5)
    def y(v): return height - 18 - (height - 30) * (v - lo) / (hi - lo)
    path = " ".join(f"{'M' if i == 0 else 'L'}{x(i):.1f},{y(v):.1f}" for i, v in enumerate(points))
    dots = "".join(f'<circle cx="{x(i):.1f}" cy="{y(v):.1f}" r="2.5"><title>{esc(labels[i] if labels else i)}: {v:.1f} {unit}</title></circle>'
                   for i, v in enumerate(points))
    last, change = points[-1], (points[-1] - points[-2]) if n > 1 else 0
    worse = (change > 0) == lower_is_better and abs(change) > 0.05 * max(abs(points[-2]) if n > 1 else 1, 1)
    trend = "" if n < 2 or change == 0 else f'<span class="{"bad" if worse else "good"}">{"+" if change > 0 else ""}{change:.1f}</span>'
    return (f'<figure class="card"><figcaption>{esc(title)}</figcaption>'
            f'<div class="big">{last:.1f}<small> {esc(unit)}</small> {trend}</div>'
            f'<svg viewBox="0 0 {width} {height}" class="chart"><path d="{path}" class="line"/>{dots}</svg></figure>')


def frame_strip(frames_ms, refresh_ms, width=620, height=90, budget_lines=(8.3, 16.7)):
    if not frames_ms:
        return '<p class="empty">No frames recorded</p>'
    top = max(max(frames_ms), budget_lines[-1] * 1.6)
    bw = (width - 4) / len(frames_ms)
    def y(v): return height - 4 - (height - 10) * min(v, top) / top
    bars = []
    for i, v in enumerate(frames_ms):
        cls = "bar bad" if v > refresh_ms * 1.5 else "bar"
        bars.append(f'<rect x="{2 + i * bw:.2f}" y="{y(v):.1f}" width="{max(bw - 0.6, 0.6):.2f}" height="{height - 4 - y(v):.1f}" class="{cls}"><title>{v:.1f} ms</title></rect>')
    rules = "".join(f'<line x1="0" x2="{width}" y1="{y(b):.1f}" y2="{y(b):.1f}" class="rule"/><text x="{width - 2}" y="{y(b) - 3:.1f}" class="tick" text-anchor="end">{b} ms</text>'
                    for b in budget_lines)
    return f'<svg viewBox="0 0 {width} {height}" class="chart wide">{rules}{"".join(bars)}</svg>'


def memory_chart(samples, width=620, height=150):
    if not samples:
        return '<p class="empty">No memory samples</p>'
    xs, ys = [s[0] for s in samples], [s[1] for s in samples]
    lo, hi = min(ys) * 0.95, max(ys) * 1.05
    def x(v): return 30 + (width - 36) * (v - xs[0]) / max(xs[-1] - xs[0], 1)
    def y(v): return height - 16 - (height - 26) * (v - lo) / max(hi - lo, 1)
    path = " ".join(f"{'M' if i == 0 else 'L'}{x(a):.1f},{y(b):.1f}" for i, (a, b) in enumerate(samples))
    passes = "".join(f'<line x1="{x(xs[0] + (xs[-1] - xs[0]) * k / 3):.1f}" x2="{x(xs[0] + (xs[-1] - xs[0]) * k / 3):.1f}" y1="6" y2="{height - 16}" class="rule"/>'
                     for k in (1, 2))
    labels = (f'<text x="2" y="{y(hi) + 10:.0f}" class="tick">{hi:.0f} MB</text>'
              f'<text x="2" y="{y(lo):.0f}" class="tick">{lo:.0f} MB</text>'
              + "".join(f'<text x="{x(xs[0] + (xs[-1] - xs[0]) * (k + 0.5) / 3):.0f}" y="{height - 3}" class="tick" text-anchor="middle">pass {k + 1}</text>' for k in range(3)))
    return f'<svg viewBox="0 0 {width} {height}" class="chart wide">{passes}{labels}<path d="{path}" class="line"/></svg>'


def stacked_weeks(events, width=620, height=160):
    if not events:
        return '<p class="empty">Nothing recorded</p>'
    def week(d):
        day = dt.date.fromisoformat(d)
        return (day - dt.timedelta(days=day.weekday())).isoformat()
    weeks = sorted({week(e["date"]) for e in events})
    start = dt.date.fromisoformat(weeks[0])
    end = dt.date.fromisoformat(weeks[-1])
    all_weeks = [(start + dt.timedelta(weeks=i)).isoformat() for i in range((end - start).days // 7 + 1)]
    areas = sorted({e["area"] for e in events}, key=lambda a: -sum(1 for e in events if e["area"] == a))
    if len(areas) > 7:  # eight colours: the seven busiest areas, and the rest together
        rest = set(areas[7:])
        events = [dict(e, area="Everything else") if e["area"] in rest else e for e in events]
        areas = areas[:7] + ["Everything else"]
    counts = {w: {a: 0 for a in areas} for w in all_weeks}
    for e in events:
        counts[week(e["date"])][e["area"]] += 1
    top = max(sum(c.values()) for c in counts.values()) or 1
    bw = min((width - 40) / len(all_weeks), 44)
    bars = []
    for i, w in enumerate(all_weeks):
        base = height - 18
        for k, a in enumerate(areas):
            v = counts[w][a]
            if not v:
                continue
            h = (height - 30) * v / top
            base -= h
            bars.append(f'<rect x="{34 + i * bw:.1f}" y="{base:.1f}" width="{max(bw - 3, 2):.1f}" height="{h:.1f}" class="s{k % 8}"><title>Week of {w} · {esc(a)}: {v}</title></rect>')
        if len(all_weeks) <= 12 or i % max(1, len(all_weeks) // 8) == 0:
            bars.append(f'<text x="{34 + i * bw + bw / 2:.1f}" y="{height - 4}" class="tick" text-anchor="middle">{w[5:]}</text>')
    axis = f'<text x="0" y="14" class="tick">{top}</text><text x="0" y="{height - 18}" class="tick">0</text>'
    legend = "".join(f'<span><i class="s{k % 8}"></i>{esc(a)} {sum(1 for e in events if e["area"] == a)}</span>' for k, a in enumerate(areas))
    return f'<svg viewBox="0 0 {width} {height}" class="chart wide">{axis}{"".join(bars)}</svg><div class="legend">{legend}</div>'


def coverage_map(cov):
    if not cov:
        return '<p class="empty">No coverage yet: run <code>scripts/coverage.sh</code></p>'
    files = cov["files"]
    by_area = {}
    for f in files:
        by_area.setdefault(f["area"], []).append(f)
    def pct(c, l): return 100 * c / l if l else 0
    def tone(p): return "c0" if p < 1 else "c1" if p < 25 else "c2" if p < 50 else "c3" if p < 75 else "c4"
    blocks = []
    for area in sorted(by_area, key=lambda a: (a not in VIEW_AREAS, a)):
        group = sorted(by_area[area], key=lambda f: -f["lines"])
        lines, covered = sum(f["lines"] for f in group), sum(f["covered"] for f in group)
        tiles = "".join(
            f'<div class="tile {tone(pct(f["covered"], f["lines"]))}" style="flex-grow:{max(f["lines"], 20)}">'
            f'<b>{esc(os.path.basename(f["path"]).replace(".swift", ""))}</b><span>{pct(f["covered"], f["lines"]):.0f}%</span>'
            f'<title>{esc(f["path"])}: {f["covered"]} of {f["lines"]} lines</title></div>' for f in group if f["lines"])
        kind = "views" if area in VIEW_AREAS else "logic"
        blocks.append(f'<div class="area"><h4>{esc(area)} <small>{kind} · {pct(covered, lines):.0f}% of {lines} lines</small></h4><div class="tiles">{tiles}</div></div>')
    # Sync paths, function by function.
    rows, full = [], 0
    for f in files:
        if f["area"] not in ("Sync", "Gmail API"):
            continue
        for fn in f["functions"]:
            name = fn["name"]
            if not SYNC_FUNCTIONS.search(name) or "closure" in name or name.startswith(("variable initialization", "set #")) \
                    or name.endswith((".getter", ".setter")) or fn["lines"] < 3:
                continue
            p = pct(fn["covered"], fn["lines"])
            if p >= 100:
                full += 1
                continue
            rows.append((p, f'<tr><td><span class="dot {tone(p)}"></span>{esc(fn["name"][:70])}</td><td>{esc(os.path.basename(f["path"]))}</td>'
                            f'<td class="num">{p:.0f}%</td><td class="num">{fn["lines"]}</td></tr>'))
    rows.sort(key=lambda r: r[0])
    total = sum(f["lines"] for f in files) or 1
    covered = sum(f["covered"] for f in files)
    return (f'<p class="lede">{covered / total * 100:.0f}% of {total:,} app lines run under the tests '
            f'({len(cov.get("tests", []))} test files, commit {esc(cov["commit"])}).</p>'
            f'<div class="scale"><span class="c0">0</span><span class="c1">&lt;25</span><span class="c2">&lt;50</span><span class="c3">&lt;75</span><span class="c4">75+%</span></div>'
            + "".join(blocks)
            + f'<h3>Sync paths</h3><p class="note">Sync, triage and label functions that aren\u2019t fully tested, least tested first ({full} more are fully covered).</p>'
            + f'<table><tr><th>Function</th><th>File</th><th class="num">Covered</th><th class="num">Lines</th></tr>{"".join(r for _, r in rows)}</table>')


CSS = """
:root{--bg:#f6f2ea;--card:#fffdf8;--ink:#2b2620;--muted:#8a8073;--rule:#e4ddd0;--accent:#b0603a;--good:#4f7d5a;--bad:#b4473a;
--c0:#efe7da;--c1:#ecd2b8;--c2:#e2b48c;--c3:#a9b98f;--c4:#6f9a72;
--s0:#b0603a;--s1:#5a7d9a;--s2:#c9a14a;--s3:#6f9a72;--s4:#8d6a9f;--s5:#a8786a;--s6:#4f8f8c;--s7:#9a9a9a}
@media (prefers-color-scheme:dark){:root{--bg:#1d1a17;--card:#26221e;--ink:#ece5da;--muted:#9a9084;--rule:#3a342e;--accent:#e08a5e;
--c0:#332d27;--c1:#5a3f2c;--c2:#7a5634;--c3:#5a6b47;--c4:#4f7d5a}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.5 -apple-system,"SF Pro Text",system-ui,sans-serif}
main{max-width:1080px;margin:0 auto;padding:48px 24px 80px}h1{font:600 30px/1.2 "New York",Georgia,serif;margin:0 0 4px;letter-spacing:-.01em}
h2{font:600 20px/1.3 "New York",Georgia,serif;margin:56px 0 4px}h3{font-size:15px;margin:28px 0 6px}h4{font-size:13px;margin:18px 0 6px;font-weight:600}
h4 small,.note,.lede,figcaption,.sub{color:var(--muted)}.sub{margin:0 0 8px}.note{font-size:13px;margin:0 0 12px}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(230px,1fr));gap:14px;margin-top:16px}
.card{background:var(--card);border:1px solid var(--rule);border-radius:12px;padding:14px 16px 8px;margin:0}
figcaption{font-size:12px;letter-spacing:.02em}.big{font-size:24px;font-weight:600;font-variant-numeric:tabular-nums}.big small{font-size:12px;color:var(--muted);font-weight:400}
.big span{font-size:12px;font-weight:500;margin-left:4px}.good{color:var(--good)}.bad{color:var(--bad)}
.chart{width:100%;height:auto;display:block}.line{fill:none;stroke:var(--accent);stroke-width:1.8}circle{fill:var(--accent)}
.rule{stroke:var(--rule);stroke-dasharray:3 3}.tick{fill:var(--muted);font-size:10px}.bar{fill:var(--c3)}.bar.bad{fill:var(--bad)}
.panel{background:var(--card);border:1px solid var(--rule);border-radius:12px;padding:16px 18px;margin-top:14px}
.anims{display:grid;grid-template-columns:repeat(auto-fill,minmax(320px,1fr));gap:14px;margin-top:14px}.anims .panel{margin:0}
.anims h4{margin:0 0 6px;display:flex;justify-content:space-between}.anims h4 span{font-weight:400;color:var(--muted)}
.tiles{display:flex;flex-wrap:wrap;gap:4px}.tile{min-width:86px;border-radius:6px;padding:6px 8px;font-size:11px;display:flex;justify-content:space-between;gap:8px;color:var(--ink)}
.tile b{font-weight:500;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.c0{background:var(--c0)}.c1{background:var(--c1)}.c2{background:var(--c2)}.c3{background:var(--c3)}.c4{background:var(--c4);color:#fff}
.scale{display:flex;gap:2px;font-size:10px;margin:6px 0 4px}.scale span{padding:2px 8px;border-radius:4px}
.fail{background:var(--bad)}.verdict h3{margin:0 0 2px}.verdict.pass h3{color:var(--good)}.verdict.fail-panel h3{color:var(--bad)}
.dot{display:inline-block;width:8px;height:8px;border-radius:50%;margin-right:8px}
table{width:100%;border-collapse:collapse;font-size:12px}td,th{padding:5px 6px;border-bottom:1px solid var(--rule);text-align:left}th{color:var(--muted);font-weight:500}
.num{text-align:right;font-variant-numeric:tabular-nums}.empty{color:var(--muted);font-size:13px}
.legend{display:flex;flex-wrap:wrap;gap:12px;font-size:12px;color:var(--muted);margin-top:6px}.legend i{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:5px;vertical-align:-1px}
""" + "".join(f".s{k}{{fill:var(--s{k});background:var(--s{k})}}" for k in range(8))


def number(value):
    return "" if value is None else f"{value:g}"


def verdict_html(entry):
    verdict = entry.get("verdict")
    if not verdict:
        return ""
    approved = verdict.get("approved")
    title = ("Approved by hand" if verdict.get("accepted_by_hand") else "Approved: nothing got worse") if approved else "Not approved"
    rows = "".join(
        f'<tr><td><span class="dot {"c4" if c["ok"] else "fail"}"></span>{esc(c["label"])}</td>'
        f'<td class="num">{c["value"]:g} {esc(c["unit"])}</td>'
        f'<td class="num">{number(c["baseline"])}</td>'
        f'<td>{esc(c["why"]) if c["why"] else "ok"}</td></tr>' for c in verdict.get("checks", []))
    return (f'<div class="panel verdict {"pass" if approved else "fail-panel"}"><h3>{title}</h3>'
            f'<p class="note">Each run is compared with the median of the last {BASELINE_RUNS} approved runs, and with hard limits.</p>'
            f'<table><tr><th>Check</th><th class="num">This run</th><th class="num">Recent builds</th><th></th></tr>{rows}</table></div>')


def report(out):
    history = []
    path = os.path.join(out, "history.jsonl")
    if os.path.exists(path):
        history = [json.loads(l) for l in open(path) if l.strip()]
    latest = json.load(open(os.path.join(out, "latest.json"))) if os.path.exists(os.path.join(out, "latest.json")) else {}
    cov = json.load(open(os.path.join(out, "coverage.json"))) if os.path.exists(os.path.join(out, "coverage.json")) else None
    labels = [f'{h["commit"]}{"*" if h.get("dirty") else ""} · {h["date"][:10]} · {h["subject"][:40]}' for h in history]

    def series(key): return [h["metrics"].get(key, 0) for h in history]
    cards = [
        line_chart(series("launch_ms"), "Launch to first frame", "ms", labels=labels),
        line_chart(series("scroll_p95_ms"), "Inbox scroll, p95 frame", "ms", labels=labels),
        line_chart(series("anim_inbox_scroll_fps"), "Inbox scroll on screen", "fps", lower_is_better=False, labels=labels),
        line_chart(series("open_text_median_ms"), "Open a text email", "ms", labels=labels),
        line_chart(series("open_html_median_ms"), "Open an HTML email", "ms", labels=labels),
        line_chart(series("anim_dropped_total"), "Dropped frames, all animations", "frames", labels=labels),
        line_chart(series("scroll_memory_growth_mb"), "Memory growth over 3 scroll passes", "MB", labels=labels),
        line_chart(series("scroll_memory_peak_mb"), "Peak memory while scrolling", "MB", labels=labels),
    ]
    s = latest.get("series", {})
    entry = latest.get("entry", {})
    anims = s.get("animations", {})
    anim_html = "".join(
        f'<div class="panel"><h4>{esc(name)}<span>{a.get("dropped", 0)} dropped · {len(a.get("frame_ms", []))} frames</span></h4>'
        f'{frame_strip(a.get("frame_ms", []), a.get("refresh_ms", 16.7), width=320, height=70, budget_lines=(round(a.get("refresh_ms", 16.7), 1),))}</div>'
        for name, a in anims.items())
    fixes, crashes = bug_history(), crash_history()
    m = entry.get("metrics", {})
    page = f"""<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>LoveLetter Benchmarks</title><style>{CSS}</style></head><body><main>
<h1>LoveLetter, build by build</h1>
<p class="sub">{len(history)} benchmark runs. Newest: {esc(entry.get("commit", "none"))} on {esc(entry.get("date", "")[:16].replace("T", " "))}
{"(with uncommitted changes)" if entry.get("dirty") else ""}. Stress inbox of 5,000 conversations; Release build. Hover a point for its build.</p>
{verdict_html(entry)}
<div class="grid">{"".join(cards)}</div>

<h2>Inbox scroll, frame by frame</h2>
<p class="sub">Main-thread time for each of 300 scroll steps (newest run). Red bars miss a 60 Hz frame; the lower line is 120 Hz.
Median {m.get("scroll_median_ms", 0):.1f} ms, p95 {m.get("scroll_p95_ms", 0):.1f} ms, {m.get("scroll_slow_pct", 0):.1f}% over 16.7 ms.</p>
<div class="panel">{frame_strip(s.get("scroll_frame_ms", []), 16.7 / 1.5)}</div>

<h2>Animations</h2>
<p class="sub">Time between frames while each transition runs on screen. A red bar is a gap longer than one refresh: dropped frames.</p>
<div class="anims">{anim_html or '<p class="empty">No animation data yet</p>'}</div>

<h2>Memory while scrolling</h2>
<p class="sub">The whole inbox scrolled down and back up, three times. Each pass should level off; a staircase is a leak.
Grew {m.get("scroll_memory_growth_mb", 0):.1f} MB from the end of pass 1 to the end of pass 3; peak {m.get("scroll_memory_peak_mb", 0):.0f} MB.</p>
<div class="panel">{memory_chart(s.get("scroll_memory_mb", []))}</div>

<h2>Test coverage</h2>
<p class="sub">Which views and which sync paths the tests actually run. Tiles are sized by lines of code.</p>
<div class="panel">{coverage_map(cov)}</div>

<h2>Bugs and crashes by area</h2>
<p class="sub">Fixes by week, from commit messages that read as a fix, counted once for each area the commit changed.</p>
<div class="panel">{stacked_weeks(fixes)}</div>
<h3>Crashes</h3><p class="note">The app's crash reports on this Mac, by week and by where they crashed (test-run crashes left out).</p>
<div class="panel">{stacked_weeks(crashes)}</div>
</main></body></html>"""
    open(os.path.join(out, "report.html"), "w").write(page)


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "record":
        record(sys.argv[2], sys.argv[3])
    elif command == "coverage":
        coverage(sys.argv[2], sys.argv[3])
    elif command == "accept":
        accept(sys.argv[2])
    elif command == "report":
        report(sys.argv[2])
    else:
        print(__doc__)
        sys.exit(1)
