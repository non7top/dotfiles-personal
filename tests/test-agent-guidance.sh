#!/usr/bin/env bash
# Validate agent guidance files against Antigravity CLI (agy) constraints
# inside the disposable test container (make test-agent-guidance).
set -uo pipefail

REPO=${REPO:-/repo}
MAX_RULE_BYTES=24000

pass=0 fail=0
ok()  { echo "  ok: $1"; pass=$((pass + 1)); }
bad() { echo "  FAIL: $1"; fail=$((fail + 1)); }

echo "== global instructions size and encoding"
CLAUDE_MD="$REPO/claude/_CLAUDE.md"
bytes=$(wc -c < "$CLAUDE_MD")
if [ "$bytes" -le "$MAX_RULE_BYTES" ]; then
    ok "claude/_CLAUDE.md is $bytes bytes (<= $MAX_RULE_BYTES)"
else
    bad "claude/_CLAUDE.md is $bytes bytes (> $MAX_RULE_BYTES, agy truncates at 24KB)"
fi

if python3 - "$CLAUDE_MD" <<'PY'
import sys
with open(sys.argv[1], encoding="utf-8") as f:
    for lineno, line in enumerate(f, 1):
        for ch in line:
            if ord(ch) > 126:
                print(f"line {lineno}: non-ASCII {ch!r} (U+{ord(ch):04X})", file=sys.stderr)
                sys.exit(1)
PY
then
    ok "claude/_CLAUDE.md uses ASCII only"
else
    bad "claude/_CLAUDE.md contains non-ASCII characters"
fi

echo "== gemini symlink and skills config"
GEMINI_AGENTS="$REPO/gemini/_AGENTS.md"
if [ -L "$GEMINI_AGENTS" ] && [ "$(readlink -f "$GEMINI_AGENTS")" = "$(readlink -f "$CLAUDE_MD")" ]; then
    ok "gemini/_AGENTS.md resolves to claude/_CLAUDE.md"
else
    bad "gemini/_AGENTS.md does not resolve to claude/_CLAUDE.md"
fi

SKILLS_JSON="$REPO/gemini/skills.json"
if python3 - "$SKILLS_JSON" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    data = json.load(f)
entries = data.get("entries") or []
assert any(e.get("path") == "~/.claude/skills" for e in entries), "missing ~/.claude/skills entry"
PY
then
    ok "gemini/skills.json is valid and includes ~/.claude/skills"
else
    bad "gemini/skills.json is invalid or missing ~/.claude/skills"
fi

echo "== skill frontmatter and size"
if python3 - "$REPO/claude/_skills" "$MAX_RULE_BYTES" <<'PY'
import os, sys, yaml

skills_dir = sys.argv[1]
max_bytes = int(sys.argv[2])
skip = {".trash", "synced"}
checked = 0
errors = []

for entry in sorted(os.listdir(skills_dir)):
    if entry in skip:
        continue
    full = os.path.join(skills_dir, entry)
    if not os.path.isdir(full):
        continue
    skill_md = os.path.join(full, "SKILL.md")
    if not os.path.isfile(skill_md):
        errors.append(f"{entry}: missing SKILL.md")
        continue
    size = os.path.getsize(skill_md)
    if size > max_bytes:
        errors.append(f"{entry}: SKILL.md is {size} bytes (> {max_bytes})")
    with open(skill_md, encoding="utf-8") as f:
        text = f.read()
    if not text.startswith("---\n"):
        errors.append(f"{entry}: SKILL.md missing YAML frontmatter")
        continue
    parts = text.split("---\n", 2)
    if len(parts) < 3:
        errors.append(f"{entry}: SKILL.md unclosed YAML frontmatter")
        continue
    meta = yaml.safe_load(parts[1]) or {}
    if meta.get("name") != entry:
        errors.append(f"{entry}: frontmatter name {meta.get('name')!r} != {entry!r}")
    desc = meta.get("description")
    if not isinstance(desc, str) or not desc.strip():
        errors.append(f"{entry}: frontmatter missing non-empty description")
    checked += 1

if checked == 0:
    errors.append("no skills found")
for e in errors:
    print(f"    {e}", file=sys.stderr)
sys.exit(1 if errors else 0)
PY
then
    ok "all skills have valid frontmatter and fit under $MAX_RULE_BYTES bytes"
else
    bad "skill validation failed"
fi

echo
echo "passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
