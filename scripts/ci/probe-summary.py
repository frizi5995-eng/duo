"""Before/after table for scripts/ci/probe.sh. Usage: probe-summary.py old.jsonl new.jsonl <old label>"""
import json, sys


def load(path):
    rows = []
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if line.startswith("{"):
            rows.append(json.loads(line))
    return {r["url"]: r for r in rows}


old, new, label = load(sys.argv[1]), load(sys.argv[2]), sys.argv[3]


def rate(rows, kind, test):
    sel = [r for r in rows.values() if r["kind"] == kind]
    ok = sum(1 for r in sel if test(r))
    return ok, len(sel)


def fmt(x):
    ok, n = x
    return f"{ok}/{n}" if n else "–"


def mean(rows, key):
    v = [r[key] for r in rows.values() if isinstance(r.get(key), (int, float))]
    return sum(v) / len(v) if v else 0


has_title = lambda r: bool(r.get("title"))
has_image = lambda r: bool(r.get("imageDownloaded"))
has_price = lambda r: bool(r.get("price"))
reached = lambda r: bool(r.get("reached"))
errors = lambda r: not r.get("title") and not r.get("imageDownloaded")

print(f"### Extraction on real public links: {label} → this build\n")
print("Measured from a GitHub-hosted runner (datacenter address). Some sites answer a phone on a home connection")
print("differently, usually better; blocked sites stay blocked for both versions.\n")
print("| | " + label + " | this build |")
print("|---|---|---|")
for kind, name in [("trend", "Trends"), ("product", "Products")]:
    print(f"| {name}: title | {fmt(rate(old, kind, has_title))} | {fmt(rate(new, kind, has_title))} |")
    print(f"| {name}: picture downloaded | {fmt(rate(old, kind, has_image))} | {fmt(rate(new, kind, has_image))} |")
print(f"| Products: price | {fmt(rate(old, 'product', has_price))} | {fmt(rate(new, 'product', has_price))} |")
print(f"| Nothing found (blocked or empty) | {fmt(rate(old, 'product', errors))} | {fmt(rate(new, 'product', errors))} |")
print(f"| Requests per link (mean) | {mean(old, 'requests'):.1f} | {mean(new, 'requests'):.1f} |")
print(f"| Seconds per link (mean) | {mean(old, 'seconds'):.2f} | {mean(new, 'seconds'):.2f} |")

print("\n#### Per link (this build)\n")
print("| kind | site | title | price | was | image | req | s | notes |")
print("|---|---|---|---|---|---|---|---|---|")
for url, r in new.items():
    o = old.get(url, {})
    host = url.split("/")[2].replace("www.", "")
    notes = []
    if r.get("blocked"): notes.append("blocked")
    if r.get("unavailable"): notes.append("unavailable")
    if r.get("isRange"): notes.append("range")
    if r.get("availability") not in (None, "unknown"): notes.append(r["availability"])
    if r.get("duration"): notes.append(f"{r['duration']} s")
    if r.get("music"): notes.append("music")
    if r.get("hashtags"): notes.append("#" + " #".join(r["hashtags"][:3]))
    if r.get("categories"): notes.append("/".join(r["categories"]))
    title = (r.get("title") or "—").replace("|", "/")
    was = (o.get("price") or "—")
    print(f"| {r['kind']} | {host} | {title} | {r.get('price') or '—'} | {was} | {'✓' if r.get('imageDownloaded') else '—'} "
          f"| {r.get('requests')} | {r.get('seconds')} | {', '.join(notes)} |")

print("\n#### Titles before → after\n")
for url, r in new.items():
    o = old.get(url, {})
    if (o.get("title") or "") != (r.get("title") or ""):
        print(f"- {url.split('/')[2]}: “{o.get('title') or '—'}” → “{r.get('title') or '—'}”")
