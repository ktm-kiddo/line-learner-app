#!/bin/zsh
# Checks the App Store text in appstore/METADATA.md against App Store Connect's limits.
cd "$(dirname "$0")"
python3 - <<'PY'
import re
s = open("METADATA.md").read()
def block(heading):
    m = re.search(r"### " + re.escape(heading) + r"[^\n]*\n\n```\n(.*?)\n```", s, re.S)
    return m.group(1) if m else None
def cell(field):
    m = re.search(r"\| " + re.escape(field) + r" \| `([^`]*)`", s)
    return m.group(1) if m else None
checks = [("Name", cell("Name (30)"), 30, len), ("Subtitle", cell("Subtitle (30)"), 30, len),
          ("Promotional text", block("Promotional text"), 170, len), ("Description", block("Description"), 4000, len),
          ("Keywords (bytes)", block("Keywords"), 100, lambda t: len(t.encode())), ("Review notes", block("Notes"), 4000, len)]
bad = 0
for name, text, limit, measure in checks:
    if text is None: print(f"✘ {name}: not found"); bad += 1; continue
    n = measure(text); ok = n <= limit; bad += not ok
    print(f"{'✔' if ok else '✘'} {name}: {n}/{limit}")
kw = block("Keywords") or ""
if " " in kw: print("✘ Keywords: no spaces after commas"); bad += 1
exit(1 if bad else 0)
PY
