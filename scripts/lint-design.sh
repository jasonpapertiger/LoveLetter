#!/bin/bash
# Fails when a UI view uses an unnamed number in a layout or style modifier. Every value should be a design token
# (Space, Radius, Line, TypeScale, Glyph, Dot, Control, Tone) or a named Theme / PaneLayout constant.
#   Allowed: 0 and 1 (on/off, identity), arithmetic with * or / (halves, doubles, scales), and any line marked
#   "// design: <reason>" (a deliberate, explained exception).
#   Not checked: Theme.swift and UI/DesignSystem (where values are named), LayoutProbe.swift (debug only).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UI="$ROOT/LoveLetter/UI"
found=0
while IFS= read -r file; do
  python3 - "$file" <<'PY' || found=1
import re, sys
path = sys.argv[1]
mods = r'\.(padding|frame|offset|cornerRadius|opacity|lineWidth|scaleEffect|blur)\(|spacing: |size: |cornerRadius: |lineWidth: '
num = re.compile(r'(?<![A-Za-z_0-9.*/])(?<![*/] )-?\d+(?:\.\d+)?(?![A-Za-z_\d])(?!\s*\*)')
bad = []
for n, line in enumerate(open(path, encoding='utf-8'), 1):
    code = line.split('//')[0]
    if '// design:' in line or not re.search(mods, code):
        continue
    for m in num.finditer(code):
        if m.group(0) in ('0', '1', '0.0', '1.0', '-1'):
            continue
        bad.append((n, m.group(0), line.strip()))
        break
for n, v, text in bad:
    print(f"{path}:{n}: error: unnamed design value {v}: {text[:120]}")
sys.exit(1 if bad else 0)
PY
done < <(find "$UI" -name '*.swift' ! -name 'Theme.swift' ! -name 'LayoutProbe.swift' ! -path '*/DesignSystem/*')
exit $found
