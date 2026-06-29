#!/usr/bin/env python3
"""
fleet-retrieve.py — turn sub-questions into a numbered EVIDENCE PACK with sources.

Part of the GROUNDED fleet-research pipeline. Calls OpenClaw's built-in web search
(`infer web search --json`, DuckDuckGo, no API key, no OpenRouter/429 path), strips the
EXTERNAL_UNTRUSTED_CONTENT guards, dedups by URL, and emits:
  - pack_text : a numbered [S1..Sn] evidence block to PREPEND to the model prompt
  - sources   : [{id,url,title,snippet,siteName}] used later by the citation gate

The search snippets already carry hard facts (e.g. Monzo's real "£15.4m FY24 PBT"),
so even snippet-only grounding eliminates the fabrication that ungrounded generation
produces. Optional --fetch pulls a little more body text from HTML pages via curl.

Usage:
  fleet-retrieve.py [--container NAME] [--per-q N] [--fetch] "subq1" "subq2" ...
  echo -e "subq1\\nsubq2" | fleet-retrieve.py        # one sub-question per stdin line
Prints a JSON object to stdout.
"""
import sys, os, re, json, subprocess

CONTAINER = "openclaw-main"
PER_Q = 4          # results kept per sub-question (before dedup)
MAX_SOURCES = 16   # hard cap on the evidence pack size
SNIPPET_MAX = 420
SEARCH_TIMEOUT = 60
FETCH = False
FETCH_TIMEOUT = 18
FETCH_MAX_CHARS = 1200

GUARD = re.compile(r'<<<\s*/?(?:END_)?EXTERNAL_UNTRUSTED_CONTENT[^>]*>>>', re.I)
TAGS = re.compile(r'<(script|style)[^>]*>.*?</\1>', re.I | re.S)
ANYTAG = re.compile(r'<[^>]+>')


def clean(s):
    """Strip the untrusted-content guards + boilerplate, collapse whitespace."""
    s = GUARD.sub(' ', s or '')
    s = re.sub(r'(?im)^\s*Source:\s*Web Search\s*$', ' ', s)
    s = s.replace('---', ' ')
    s = re.sub(r'\s+', ' ', s).strip()
    return s


def web_search(container, query):
    """Return a list of {title,url,snippet,siteName} for one query (or [] on failure)."""
    try:
        out = subprocess.run(
            ["docker", "exec", container, "node", "openclaw.mjs",
             "infer", "web", "search", "--query", query, "--json"],
            capture_output=True, text=True, timeout=SEARCH_TIMEOUT,
        )
        data = json.loads(out.stdout)
        results = data["outputs"][0]["result"]["results"]
    except Exception as e:
        print(f"  [retrieve] search failed for {query!r}: {e}", file=sys.stderr)
        return []
    items = []
    for r in results:
        url = (r.get("url") or "").strip()
        if not url:
            continue
        items.append({
            "title": clean(r.get("title"))[:200],
            "url": url,
            "snippet": clean(r.get("snippet"))[:SNIPPET_MAX],
            "siteName": (r.get("siteName") or "").strip(),
        })
    return items


def fetch_excerpt(container, url):
    """Best-effort extra body text from an HTML page via curl (skips PDFs)."""
    if url.lower().endswith(".pdf"):
        return ""
    try:
        out = subprocess.run(
            ["docker", "exec", container, "curl", "-sL", "-A", "Mozilla/5.0",
             "--max-time", str(FETCH_TIMEOUT), url],
            capture_output=True, text=True, timeout=FETCH_TIMEOUT + 5,
        )
        html = out.stdout or ""
    except Exception:
        return ""
    html = TAGS.sub(' ', html)
    text = ANYTAG.sub(' ', html)
    text = re.sub(r'&[a-z#0-9]+;', ' ', text)
    text = re.sub(r'\s+', ' ', text).strip()
    return text[:FETCH_MAX_CHARS]


def main():
    container, per_q, fetch = CONTAINER, PER_Q, FETCH
    args = sys.argv[1:]
    subqs = []
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--container":
            container = args[i + 1]; i += 2; continue
        if a == "--per-q":
            per_q = int(args[i + 1]); i += 2; continue
        if a == "--fetch":
            fetch = True; i += 1; continue
        subqs.append(a); i += 1
    if not subqs:
        subqs = [ln.strip() for ln in sys.stdin.read().splitlines() if ln.strip()]
    if not subqs:
        print(json.dumps({"pack_text": "", "sources": [], "n_sources": 0, "subquestions": []}))
        return 0

    by_url = {}   # url -> source dict (dedup, keep richest snippet)
    for q in subqs:
        for it in web_search(container, q)[:per_q]:
            u = it["url"]
            if u in by_url:
                if len(it["snippet"]) > len(by_url[u]["snippet"]):
                    by_url[u]["snippet"] = it["snippet"]
            else:
                by_url[u] = it
            if len(by_url) >= MAX_SOURCES:
                break

    sources = []
    for n, (u, it) in enumerate(by_url.items(), start=1):
        sid = f"S{n}"
        body = it["snippet"]
        if fetch:
            extra = fetch_excerpt(container, u)
            if extra and extra not in body:
                body = (body + " … " + extra)[: SNIPPET_MAX + FETCH_MAX_CHARS]
        sources.append({
            "id": sid, "url": u, "title": it["title"],
            "siteName": it["siteName"], "snippet": body,
        })

    lines = []
    for s in sources:
        site = f"({s['siteName']}) " if s["siteName"] else ""
        lines.append(f'[{s["id"]}] {site}{s["title"]} — "{s["snippet"]}" <{s["url"]}>')
    pack_text = "\n".join(lines)

    print(json.dumps({
        "pack_text": pack_text,
        "sources": sources,
        "n_sources": len(sources),
        "subquestions": subqs,
    }, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
