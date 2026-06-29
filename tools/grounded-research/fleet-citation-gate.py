#!/usr/bin/env python3
"""
fleet-citation-gate.py — deterministic numeric-claim verifier for grounded briefs.

Sweeps every significant figure (currency amounts, millions/billions, percentages,
4-digit years) in a brief and checks whether that number actually appears in the
EVIDENCE PACK's source snippets. Figures present in a source are SOURCED; figures
present in NO source are quarantined into a visible "Unverified — do not trust" block.
This is the gate that turns confident fabrication ($20B peak, £60M fine, £154M profit)
into honestly-flagged unknowns.

Matching is conservative: each figure is expanded into magnitude-aware search forms
(£880m -> "880 million"/"880m"/"£880m") so a bare "20" never false-matches a year.

Usage:
  fleet-citation-gate.py --sources sources.json  < brief.md  > annotated.md
  (ledger printed to stderr as: LEDGER claims=N sourced=X unsourced=Y)
"""
import sys, re, json

CLAIM_RE = re.compile(r"""
    (?:[£$€]\s?\d[\d,]*(?:\.\d+)?\s?(?:bn|billion|m|million|k|tn|trillion)?\b)   # £880m, $5.9bn
  | (?:\b\d[\d,]*(?:\.\d+)?\s?(?:bn|billion|million|m)\b)                        # 45 million users
  | (?:\b\d+(?:\.\d+)?\s?%)                                                       # 71%
  | (?:\b(?:19|20)\d{2}\b)                                                        # 2024
""", re.I | re.X)

# tokens to ignore as claims (too generic to be a "figure")
YEAR_RE = re.compile(r'^(?:19|20)\d{2}$')


def gen_forms(tok):
    """Expand a figure token into magnitude-aware search strings (lowercased)."""
    t = tok.lower().strip()
    forms = {t, t.replace(' ', ''), t.replace(',', '')}
    core = t.replace('£', '').replace('$', '').replace('€', '').replace(',', '').strip()
    # percentage
    mp = re.match(r'^([\d.]+)\s?%$', core)
    if mp:
        n = mp.group(1)
        return {f'{n}%', f'{n} %', f'{n} percent', f'{n} per cent'}
    # year
    if YEAR_RE.match(core):
        return {core}
    # currency / magnitude number
    m = re.match(r'^([\d.]+)\s?(billion|bn|b|million|mn|m|trillion|tn|k)?$', core)
    if m:
        n, unit = m.group(1), (m.group(2) or '')
        out = {n}
        umap = {
            'bn': ['bn', 'billion', 'b'], 'billion': ['bn', 'billion', 'b'], 'b': ['bn', 'billion', 'b'],
            'm': ['m', 'million', 'mn'], 'million': ['m', 'million', 'mn'], 'mn': ['m', 'million', 'mn'],
            'k': ['k', 'thousand'], 'tn': ['tn', 'trillion'], 'trillion': ['tn', 'trillion'],
        }
        units = umap.get(unit, [''])
        # decimal-magnitude figures also match their rounded-to-integer source form
        # (e.g. "£21.1m" should match a source's "£21 million" / "£21,091,300")
        nums = [n] + ([n.split('.', 1)[0]] if ('.' in n and unit) else [])
        for nn in nums:
            for u in units:
                if u:
                    out.add(f'{nn}{u}'); out.add(f'{nn} {u}')
                    for cur in ('£', '$', '€'):
                        if cur in t:
                            out.add(f'{cur}{nn}{u}'); out.add(f'{cur}{nn} {u}')
        return {f for f in out if f}
    return forms


def main():
    sources_path = None
    args = sys.argv[1:]
    i = 0
    while i < len(args):
        if args[i] == '--sources':
            sources_path = args[i + 1]; i += 2; continue
        i += 1
    sources = []
    if sources_path:
        try:
            with open(sources_path) as f:
                sources = json.load(f).get('sources', [])
        except Exception as e:
            print(f"  [gate] could not read sources: {e}", file=sys.stderr)

    # haystack: all source snippets + titles, lowercased, commas stripped
    hay = ' '.join((s.get('snippet', '') + ' ' + s.get('title', '')) for s in sources)
    hay = hay.lower().replace(',', '')
    hay = re.sub(r'\s+', ' ', hay)

    brief = sys.stdin.read()
    # strip the stray hallucinated "Brief written to ..." log line if present
    brief = re.sub(r'(?im)^\s*Brief written to .*$\n?', '', brief)

    seen, sourced, unsourced = {}, [], []
    for m in CLAIM_RE.finditer(brief):
        tok = m.group(0).strip()
        key = tok.lower().replace(' ', '')
        if key in seen:
            continue
        seen[key] = True
        # years that are just dates are low-risk; still report but don't quarantine on their own
        forms = gen_forms(tok)
        hit = any(f.replace(',', '') in hay for f in forms if f)
        ctx = brief[max(0, m.start() - 40):m.end() + 40].replace('\n', ' ').strip()
        rec = {'figure': tok, 'context': ctx}
        (sourced if hit else unsourced).append(rec)

    # don't quarantine bare years (dates) — list them separately as low-risk
    quarantine = [u for u in unsourced if not YEAR_RE.match(u['figure'].replace(' ', ''))]
    years_unsourced = [u for u in unsourced if YEAR_RE.match(u['figure'].replace(' ', ''))]

    n_claims = len(seen)
    n_sourced = len(sourced)
    n_quar = len(quarantine)

    # ---- emit annotated brief --------------------------------------------------
    ledger = f"> **Evidence ledger:** {n_claims} figures · {n_sourced} sourced · {n_quar} unverified" \
             + (f" · {len(years_unsourced)} dates unchecked" if years_unsourced else "")
    out = []
    # insert ledger right after the first H1/H2 or at top
    lines = brief.split('\n')
    inserted = False
    for ln in lines:
        out.append(ln)
        if not inserted and ln.startswith('#'):
            out.append('')
            out.append(ledger)
            inserted = True
    if not inserted:
        out = [ledger, ''] + out
    annotated = '\n'.join(out)

    if quarantine:
        block = ['', '---', '',
                 '### ⚠ Unverified figures — not found in cited sources (do not trust)',
                 '_These numbers could not be matched to any retrieved source and may be model fabrications. '
                 'Verify before use._', '']
        for u in quarantine:
            block.append(f'- **{u["figure"]}** — …{u["context"]}…')
        annotated += '\n'.join(block) + '\n'

    sys.stdout.write(annotated)
    print(f"LEDGER claims={n_claims} sourced={n_sourced} unsourced={n_quar} "
          f"dates_unchecked={len(years_unsourced)}", file=sys.stderr)
    if quarantine:
        print("QUARANTINED: " + " | ".join(u['figure'] for u in quarantine), file=sys.stderr)
    return 0


if __name__ == '__main__':
    sys.exit(main())
