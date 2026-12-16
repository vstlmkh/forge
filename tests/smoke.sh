#!/usr/bin/env bash
# End-to-end check of the harness: install it into a throwaway repo, file a
# ticket and a note through the scripts, and prove that every gate fires.
#
#   tests/smoke.sh [workdir]
#
# Exits non-zero on the first failed expectation.
set -u

FORGE="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${1:-$(mktemp -d)}"
PASS=0
FAIL=0

ok()   { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
skip() { printf '  SKIP %s\n' "$1"; }   # never a pass - the harness's own rule
bad()  { FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; }
want() { # want <expected-rc> <label> -- <command...>
  local exp="$1" label="$2"; shift 3
  local out; out="$("$@" 2>&1)"; local rc=$?
  if [ "$rc" = "$exp" ]; then ok "$label (rc=$rc)"; else
    bad "$label (rc=$rc, expected $exp)"; printf '%s\n' "$out" | sed 's/^/       /'; fi
}

rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK" || exit 1
git init -q .
git config user.email forge@example.com
git config user.name forge

echo "== install"
"$FORGE/bin/forge" init "$WORK" --preset monorepo --name "Smoke" >/dev/null || exit 1
"$FORGE/bin/forge" agents "$WORK" >/dev/null || exit 1
want 0 "forge doctor is clean" -- python3 .claude/scripts/forge.py doctor
[ -f CLAUDE.md ] && ok "CLAUDE.md written" || bad "CLAUDE.md missing"
[ -f .claude/agents/api-engineer.md ] && ok "engineer agent rendered" || bad "engineer agent missing"
grep -q "{{" .claude/agents/api-engineer.md && bad "unrendered placeholder left in agent" \
  || ok "no placeholders left in the rendered agent"

echo "== empty tracker"
want 0 "agile index on an empty tracker" -- python3 .claude/scripts/agile.py index
want 0 "kb index on an empty base" -- python3 .claude/scripts/kb.py index

echo "== artifacts"
TODAY=$(date +%F)
cat > docs/agile/backlog/EPIC-001-bootstrap.md <<EOT
---
id: EPIC-001
type: epic
title: Bootstrap the project
status: groomed
parent: null
priority: P2
scope: [api]
labels: []
created: $TODAY
updated: $TODAY
---

## Why

Something has to hold the first tasks.
EOT
cat > docs/agile/tasks/TASK-0001-first-task.md <<EOT
---
id: TASK-0001
type: task
title: Return a health endpoint
status: todo
parent: EPIC-001
scope: api
priority: P2
assignee: null
claimed_at: null
branch: null
pr: null
merge_sha: null
blocked_by: []
spec: null
spec_waiver: null
docs: []
docs_waiver: null
labels: []
created: $TODAY
updated: $TODAY
---

## Goal

Prove the pipeline end to end.

## Acceptance criteria

- [ ] (REQ-0001) GET /health returns 200 with {"status":"ok"}.

## Log
EOT
want 0 "a well-formed epic and task lint clean" -- python3 .claude/scripts/agile.py lint
want 0 "next-id advances" -- python3 .claude/scripts/agile.py next-id task
[ "$(python3 .claude/scripts/agile.py next-id task)" = "TASK-0002" ] \
  && ok "next-id is TASK-0002" || bad "next-id did not advance"

echo "== the spec gate"
[ -d docs/agile/specs ] && ok "init creates the specs directory" || bad "no docs/agile/specs/"

# a ticket may not reach writing_tests unspecified
python3 - <<'PY2'
t = "docs/agile/tasks/TASK-0001-first-task.md"
s = open(t).read().replace("status: todo", "status: writing_tests")
s = s.replace("assignee: null", "assignee: qa")
open(t, "w").write(s)
PY2
OUT="$(python3 .claude/scripts/agile.py lint 2>&1)"; RC=$?
[ "$RC" = 2 ] && printf '%s' "$OUT" | grep -q "spec" \
  && ok "writing_tests without a spec is rejected" \
  || { bad "the spec gate did not fire"; printf '%s\n' "$OUT" | sed 's/^/       /'; }

want 1 "spec new refuses an unknown ticket" -- python3 .claude/scripts/agile.py spec new TASK-9999
want 0 "spec new scaffolds the spec" -- python3 .claude/scripts/agile.py spec new TASK-0001
[ -f docs/agile/specs/TASK-0001.md ] && ok "the spec file exists" || bad "spec new wrote nothing"
want 3 "spec new refuses to clobber" -- python3 .claude/scripts/agile.py spec new TASK-0001
want 2 "a skeleton spec is not agreed" -- python3 .claude/scripts/agile.py spec check TASK-0001
[ "$(python3 .claude/scripts/agile.py next-req TASK-0001)" = "REQ-0001" ] \
  && ok "next-req starts at REQ-0001" || bad "next-req did not start at REQ-0001"

# the user's answers go into the file, not into the next prompt
want 1 "spec answer refuses a question that does not exist" -- \
  python3 .claude/scripts/agile.py spec answer TASK-0001 Q7="never asked"
want 1 "spec answer refuses an empty answer" -- \
  python3 .claude/scripts/agile.py spec answer TASK-0001 Q1=
want 0 "spec answer writes the answer into the spec" -- \
  python3 .claude/scripts/agile.py spec answer TASK-0001 Q1="200, and a | in the text"
grep -q '200, and a \\| in the text' docs/agile/specs/TASK-0001.md \
  && ok "the answer is in the file, with the pipe escaped" \
  || bad "spec answer did not write the cell"

# fill the brief the way qa would at gate 1, and point the ticket at it
python3 - <<'PY2'
p = "docs/agile/specs/TASK-0001.md"
s = open(p).read()
s = s.replace("status: drafting", "status: agreed")
s = s.replace(
    "| _REQ-0001_ | _what must be true when this is done_ | _question_ "
    "| _user / kb:<note> / code:<path:line>_ |",
    "| REQ-0001 | GET /health answers 200 with a status field. | agreed | user |\n"
    "| REQ-0002 | It answers within 50ms. | deferred | user |")
s = s.replace("| Q1 | REQ-0001 | _the question_ | _filled in when the user answers_ |",
              "| Q1 | REQ-0001 | Which status code? | 200. |")
s = s.replace("| ID | Deferred because | Becomes |\n|---|---|---|\n",
              "| ID | Deferred because | Becomes |\n|---|---|---|\n"
              "| REQ-0002 | no load harness yet | NO-TICKET (measured elsewhere) |\n")
s = s.replace("_Behaviour, boundaries and contracts, written against the REQ ids above. Say\n"
              "what is explicitly out of scope - that is what stops the ticket growing._",
              "GET /health answers 200 and a JSON body carrying a status field. "
              "Latency is out of scope.")
open(p, "w").write(s)

t = "docs/agile/tasks/TASK-0001-first-task.md"
s = open(t).read().replace("spec: null", "spec: specs/TASK-0001.md")
open(t, "w").write(s)
PY2
want 0 "a filled, agreed spec checks clean" -- python3 .claude/scripts/agile.py spec check TASK-0001
[ "$(python3 .claude/scripts/agile.py next-req TASK-0001)" = "REQ-0003" ] \
  && ok "next-req advances past the brief" || bad "next-req did not advance"

# a brief nothing traces back to is decoration
sed -i.bak 's/- \[ \] (REQ-0001) GET/- [ ] GET/' docs/agile/tasks/TASK-0001-first-task.md
OUT="$(python3 .claude/scripts/agile.py lint 2>&1)"; RC=$?
[ "$RC" = 2 ] && printf '%s' "$OUT" | grep -q "REQ-0001" \
  && ok "an untagged acceptance criterion is rejected" \
  || { bad "the traceability rule did not fire"; printf '%s\n' "$OUT" | sed 's/^/       /'; }
mv docs/agile/tasks/TASK-0001-first-task.md.bak docs/agile/tasks/TASK-0001-first-task.md

# an orphan spec outlives a ticket that was renamed or deleted
cp docs/agile/specs/TASK-0001.md docs/agile/specs/TASK-0404.md
OUT="$(python3 .claude/scripts/agile.py lint 2>&1)"; RC=$?
[ "$RC" = 2 ] && printf '%s' "$OUT" | grep -q "TASK-0404" \
  && ok "an orphan spec is rejected" || bad "the orphan spec was accepted"
rm -f docs/agile/specs/TASK-0404.md

# back to todo so the docs gate below starts where it used to
python3 - <<'PY2'
t = "docs/agile/tasks/TASK-0001-first-task.md"
s = open(t).read().replace("status: writing_tests", "status: todo")
s = s.replace("assignee: qa", "assignee: null")
open(t, "w").write(s)
PY2
want 0 "the specified ticket lints clean again" -- python3 .claude/scripts/agile.py lint

echo "== the gates and the handoff payload"
want 1 "gates refuses a gate that does not exist" -- python3 .claude/scripts/agile.py gates 9
[ "$(python3 .claude/scripts/agile.py gates | grep -c '^Gate')" = 6 ] \
  && ok "there are six gates" || bad "the gate table is not six rows"
want 1 "handoff needs a gate" -- python3 .claude/scripts/agile.py handoff TASK-0001
want 0 "handoff renders gate 1" -- python3 .claude/scripts/agile.py handoff TASK-0001 --gate 1
want 2 "handoff refuses a gate the ticket cannot reach" -- \
  python3 .claude/scripts/agile.py handoff TASK-0001 --gate 4
OUT="$(python3 .claude/scripts/agile.py handoff TASK-0001 --gate 1)"
printf '%s' "$OUT" | head -2 | grep -q '<gate n="1"' \
  && ok "the contract opens the payload" || bad "handoff buried the contract"
printf '%s' "$OUT" | head -20 | grep -q "<must_not>" \
  && ok "the prohibitions are in the first screen" || bad "the prohibitions are not up front"
printf '%s' "$OUT" | tail -20 | grep -q "<anchor" \
  && ok "the contract is repeated in the last screen" || bad "handoff lost the anchor"
# nothing inert may follow the anchor - that is the whole layout rule
printf '%s' "$OUT" | sed -n '/<anchor/,$p' | grep -qE '^<(reference|steps|quoted)' \
  && bad "reference material follows the anchor" \
  || ok "the anchor is the last thing in the payload"
printf '%s' "$OUT" | grep -q '^</gate>$' \
  && ok "the payload closes the gate element" || bad "the payload is not well formed"
printf '%s' "$OUT" | grep -q "api" \
  && ok "handoff reads the scope from forge.json" || bad "handoff did not resolve the scope"
printf '%s' "$OUT" | grep -q "Prove the pipeline end to end" \
  && bad "handoff pasted the ticket body instead of its path" \
  || ok "handoff carries paths, not pasted file bodies"
printf '%s' "$OUT" | grep -q 'section="## Questions"' \
  && ok "gate 1 renders the answers back from the file" \
  || bad "gate 1 did not carry the answers"
# quoted material names the file it came from, so an agent can tell what it was
# told from what it was shown - and can go and read the rest of it
printf '%s' "$OUT" | grep -q '<quoted source="docs/agile/specs/' \
  && ok "quoted blocks name their source file" \
  || bad "the payload quotes a file without saying which"

echo "== handback: what actually came back"
want 1 "handback needs a gate" -- python3 .claude/scripts/agile.py handback TASK-0001
want 1 "handback refuses a gate that does not exist" -- \
  python3 .claude/scripts/agile.py handback TASK-0001 --gate 9
OUT="$(python3 .claude/scripts/agile.py handback TASK-0001 --gate 1)"; RC=$?
[ "$RC" = 2 ] && ok "handback fails a gate that did not land" \
  || { bad "handback passed a gate that did not land"; printf '%s\n' "$OUT" | sed 's/^/       /'; }
printf '%s' "$OUT" | grep -q "writing_tests" \
  && ok "handback names the exit condition that is missing" \
  || bad "handback did not say what was missing"
printf '%s' "$OUT" | grep -q "not checked here" \
  && ok "handback says what it did not check" \
  || bad "handback hid its own limits"
want 0 "handback passes gate 6 when every carryover row is argued" -- \
  python3 .claude/scripts/agile.py handback TASK-0001 --gate 6

echo "== the docs gate"
# a claim made now, not a literal date - a hardcoded one ages past
# stale_claim_hours and turns this fixture into a time bomb
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)" python3 - <<'PY'
import os
p = "docs/agile/tasks/TASK-0001-first-task.md"
s = open(p).read().replace("status: todo", "status: review")
s = s.replace("branch: null", "branch: feat/health").replace("pr: null", "pr: https://example.com/pr/1")
s = s.replace("assignee: null", "assignee: qa").replace(
    "claimed_at: null", "claimed_at: " + os.environ["NOW"])
open(p, "w").write(s)
PY
OUT="$(python3 .claude/scripts/agile.py lint 2>&1)"; RC=$?
[ "$RC" = 2 ] && printf '%s' "$OUT" | grep -q "docs" \
  && ok "review with an empty docs: is rejected" \
  || { bad "the docs gate did not fire"; printf '%s\n' "$OUT" | sed 's/^/       /'; }

echo "== a knowledge-base note"
NOTE="$(python3 .claude/scripts/kb.py new business-rule api "health endpoint shape" \
        --ticket TASK-0001 --title "The health endpoint answers 200 with a status field" 2>/dev/null)"
[ -n "$NOTE" ] && ok "kb.py new created $NOTE" || bad "kb.py new produced nothing"
python3 - <<'PY'
import glob
p = glob.glob("docs/knowledge/api/business-rule/*.md")[0]
s = open(p).read()
s = s.replace("_State the rule as an imperative the code must obey. One rule per note._",
              "GET /health answers 200 and a JSON body carrying a `status` field.")
s = s.replace("_The product or legal reason. Without this the rule reads as an accident and gets refactored away._",
              "The load balancer removes an instance that answers anything else.")
s = s.replace("_The file and the layer that enforces it, and the test that guards it - or the fact that nothing does._",
              "services/api/routes/health.py, guarded by services/api/tests/test_health.py.")
open(p, "w").write(s)

t = "docs/agile/tasks/TASK-0001-first-task.md"
s = open(t).read().replace("docs: []",
    "docs:\n  - " + p.split("docs/knowledge/", 1)[1])
open(t, "w").write(s)
PY
want 0 "the ticket and the note now lint clean" -- python3 .claude/scripts/agile.py lint
want 0 "the knowledge base lints clean" -- python3 .claude/scripts/kb.py lint
want 0 "for-ticket resolves the note" -- python3 .claude/scripts/kb.py for-ticket TASK-0001
want 0 "find hits the note" -- python3 .claude/scripts/kb.py find health
want 2 "find reports a gap as exit 2" -- python3 .claude/scripts/kb.py find nonexistentsubject

echo "== lessons"
[ -f docs/lessons/README.md ] && ok "init installs the lessons convention" \
  || bad "docs/lessons/README.md missing"
want 0 "lessons.py roles prints the vocabulary" -- python3 .claude/scripts/lessons.py roles
python3 .claude/scripts/lessons.py for api-engineer | grep -q "none recorded yet" \
  && ok "an empty layer costs one line" || bad "the empty hand-off is not silent"

L1="$(python3 .claude/scripts/lessons.py new "migration check before pr" \
      --scope api --roles engineer --gate 3 --ticket TASK-0001 \
      --rule "Run every available check before asking for review, not after review asks." 2>/dev/null)"
[ -n "$L1" ] && ok "lessons.py new created $L1" || bad "lessons.py new produced nothing"
[ -f "docs/lessons/api/LESSON-0001 migration check before pr.md" ] \
  && ok "the id leads the filename" || bad "the lesson is not where the convention says"
want 2 "a skeleton body is rejected" -- python3 .claude/scripts/lessons.py lint

python3 - <<'PY2'
import glob
p = glob.glob("docs/lessons/api/*.md")[0]
s = open(p).read()
for frag, real in [
    ("_The failure this prevents", "The PR sat for a day while review ran the check the author had not."),
    ("_What to do differently", "`forge.py checks <scope>`, every available row, before the PR is opened."),
    ("_The ticket and the gate", "- TASK-0001, gate 3: review bounced it for an unrun check."),
]:
    line = next(l for l in s.splitlines() if l.startswith(frag))
    s = s.replace(line, real)
open(p, "w").write(s)
PY2
want 0 "a filled lesson lints clean" -- python3 .claude/scripts/lessons.py lint
python3 .claude/scripts/lessons.py for api-engineer | grep -q "LESSON-0001" \
  && ok "the engineer is handed its scope's rule" || bad "the hand-off missed the rule"
# the dispatch payload carries the rules, so obeying them is not a tool call away.
# gate 3 is the engineer's, which is who this rule addresses; handoff still renders
# the payload when the ticket cannot reach the gate, which is all this needs.
OUT="$(python3 .claude/scripts/agile.py handoff TASK-0001 --gate 3)"
printf '%s' "$OUT" | grep -q "<this_project_has_learned" \
  && ok "the handoff renders the lessons into the payload" \
  || bad "the payload left the lessons to a command the agent may skip"
printf '%s' "$OUT" | sed -n '/<this_project_has_learned/,$p' | grep -q "^<reference" \
  && ok "the lesson block sits in the binding half, before the reference" \
  || bad "the lesson block landed after the reference material"
python3 .claude/scripts/lessons.py for pm | grep -q "none recorded yet" \
  && ok "a rule addressed to engineers does not reach pm" || bad "roles are not filtered"
python3 .claude/scripts/lessons.py for qa --scope api | grep -q "none recorded yet" \
  && ok "roles filter independently of scope" || bad "qa was handed an engineer rule"

L2="$(python3 .claude/scripts/lessons.py new "waiver wording" --scope all --roles all \
      --rule "Record a skipped check as SKIPPED with its reason and ticket, never as a pass." \
      --ticket TASK-0001 2>/dev/null)"
python3 - <<'PY2'
import glob
p = [x for x in glob.glob("docs/lessons/all/*.md")][0]
s = open(p).read()
for frag, real in [
    ("_The failure this prevents", "A silently omitted row reads as a pass and the gate stops meaning anything."),
    ("_What to do differently", "Write `SKIPPED (<reason> - see TASK-000X)` in the verdict."),
    ("_The ticket and the gate", "- TASK-0001, gate 5: a row was omitted rather than recorded."),
]:
    line = next(l for l in s.splitlines() if l.startswith(frag))
    s = s.replace(line, real)
open(p, "w").write(s)
PY2
want 0 "two lessons lint clean" -- python3 .claude/scripts/lessons.py lint
[ "$(python3 .claude/scripts/lessons.py for api-engineer | grep -c '^  LESSON-')" = 2 ] \
  && ok "scope 'all' reaches every engineer" || bad "the 'all' scope did not reach the engineer"
OUT="$(python3 .claude/scripts/lessons.py for api-engineer --budget 1)"
printf '%s' "$OUT" | grep -q "withheld" \
  && ok "the budget caps the hand-off and says what it withheld" \
  || bad "the budget truncated in silence"
[ "$(printf '%s' "$OUT" | grep -c 'LESSON-')" -le 7 ] \
  && ok "the withheld line cannot grow without bound" \
  || bad "the withheld line enumerates everything it withheld"
[ "$(printf '%s' "$OUT" | grep -c '^  LESSON-')" = 1 ] \
  && ok "the budget is a hard cap" || bad "the budget did not cap"

want 0 "audit prints the decision queue" -- python3 .claude/scripts/lessons.py audit
python3 .claude/scripts/lessons.py audit | grep -q "Nothing here is a verdict" \
  && ok "audit decides nothing on its own" || bad "audit skipped its own disclaimer"
python3 .claude/scripts/lessons.py audit --budget 2>/dev/null | head -1 >/dev/null
OUT="$(python3 - <<'PY2'
import json, subprocess
c = json.load(open("forge.json")); c["policy"]["lesson_budget"] = 1
json.dump(c, open("forge.json", "w"), indent=2)
print(subprocess.run(["python3", ".claude/scripts/lessons.py", "audit"],
                     capture_output=True, text=True).stdout)
c["policy"]["lesson_budget"] = 12
json.dump(c, open("forge.json", "w"), indent=2)
PY2
)"
printf '%s' "$OUT" | grep -q "BELOW THE BUDGET" \
  && ok "audit names the rules the budget hides" || bad "audit hid the hidden rules"

for c in new retro lint; do
  [ -f ".claude/commands/lessons/$c.md" ] && ok "/lessons:$c is installed" \
    || bad "/lessons:$c is missing"
done

want 0 "confirm bumps the counter" -- python3 .claude/scripts/lessons.py confirm LESSON-0002
grep -q "confirmations: 1" docs/lessons/all/*.md \
  && ok "the confirmation is written back" || bad "confirm did not persist"
[ "$(python3 .claude/scripts/lessons.py for api-engineer --budget 1 | grep '^  LESSON-')" \
  = "$(printf '  LESSON-0002  Record a skipped check as SKIPPED with its reason and ticket, never as a pass.')" ] \
  && ok "a confirmed rule outranks an unconfirmed one" || bad "confirmations do not rank"

want 1 "a rule may not supersede itself" -- \
  python3 .claude/scripts/lessons.py supersede LESSON-0001 --by LESSON-0001
want 0 "supersede records the replacement" -- \
  python3 .claude/scripts/lessons.py supersede LESSON-0001 --by LESSON-0002
python3 .claude/scripts/lessons.py for api-engineer | grep -q "LESSON-0001" \
  && bad "a superseded rule is still handed out" || ok "a superseded rule leaves the hand-off"
want 0 "the layer lints clean after supersession" -- python3 .claude/scripts/lessons.py lint

# the two limits that keep this layer affordable
python3 - <<'PY2'
import glob
p = glob.glob("docs/lessons/all/*.md")[0]
s = open(p).read()
old = next(l for l in s.splitlines() if l.startswith("rule: "))
open(p, "w").write(s.replace(old, "rule: " + "x" * 130))
PY2
OUT="$(python3 .claude/scripts/lessons.py lint 2>&1)"
printf '%s' "$OUT" | grep -q "rule" \
  && ok "a rule that does not fit on a line is rejected" || bad "the rule limit does not fire"
python3 - <<'PY2'
import glob
p = glob.glob("docs/lessons/all/*.md")[0]
s = open(p).read()
old = next(l for l in s.splitlines() if l.startswith("rule: "))
open(p, "w").write(s.replace(old,
    "rule: Record a skipped check as SKIPPED with its reason and ticket, never as a pass."))
PY2

want 0 "lessons index writes" -- python3 .claude/scripts/lessons.py index
cp docs/lessons/INDEX.md /tmp/forge-lessons-a
python3 .claude/scripts/lessons.py index >/dev/null
cmp -s /tmp/forge-lessons-a docs/lessons/INDEX.md && ok "lessons index is byte-stable" \
  || bad "lessons index is not byte-stable"

echo "== the carryover gate"
# at verify, every deferred requirement must have become a ticket or an argument
python3 - <<'PY2'
t = "docs/agile/tasks/TASK-0001-first-task.md"
text = open(t).read().replace("status: review", "status: verify")
open(t, "w").write(text)
p = "docs/agile/specs/TASK-0001.md"
text = open(p).read().replace("NO-TICKET (measured elsewhere)", "")
open(p, "w").write(text)
PY2
OUT="$(python3 .claude/scripts/agile.py lint 2>&1)"; RC=$?
[ "$RC" = 2 ] && printf '%s' "$OUT" | grep -q "REQ-0002" \
  && ok "a carryover row with no ticket blocks verify" \
  || { bad "the carryover gate did not fire"; printf '%s\n' "$OUT" | sed 's/^/       /'; }
python3 - <<'PY2'
p = "docs/agile/specs/TASK-0001.md"
text = open(p).read().replace(
    "| REQ-0002 | no load harness yet |  |",
    "| REQ-0002 | no load harness yet | NO-TICKET (measured elsewhere) |")
open(p, "w").write(text)
t = "docs/agile/tasks/TASK-0001-first-task.md"
text = open(t).read().replace("status: verify", "status: review")
open(t, "w").write(text)
PY2
want 0 "an argued NO-TICKET clears it" -- python3 .claude/scripts/agile.py lint

echo "== the lessons gate"
# at verify, a ticket says what it taught or argues that it taught nothing
python3 - <<'PY2'
t = "docs/agile/tasks/TASK-0001-first-task.md"
s = open(t).read().replace("status: review", "status: verify")
open(t, "w").write(s)
PY2
OUT="$(python3 .claude/scripts/agile.py lint 2>&1)"; RC=$?
[ "$RC" = 2 ] && printf '%s' "$OUT" | grep -q "NO-LESSON" \
  && ok "verify with no lesson and no waiver is rejected" \
  || { bad "the lessons gate did not fire"; printf '%s\n' "$OUT" | sed 's/^/       /'; }

python3 - <<'PY2'
t = "docs/agile/tasks/TASK-0001-first-task.md"
s = open(t).read().replace(
    "docs_waiver: null", "docs_waiver: null\nlessons: []\nlessons_waiver: no lesson here")
open(t, "w").write(s)
PY2
python3 .claude/scripts/agile.py lint 2>&1 | grep -q "lessons_waiver" \
  && ok "a waiver that is not NO-LESSON (<reason>) is rejected" \
  || bad "the waiver wording is not enforced"

python3 - <<'PY2'
t = "docs/agile/tasks/TASK-0001-first-task.md"
s = open(t).read().replace(
    "lessons_waiver: no lesson here", "lessons_waiver: NO-LESSON (ran clean)")
open(t, "w").write(s)
PY2
want 0 "an argued NO-LESSON clears it" -- python3 .claude/scripts/agile.py lint

python3 - <<'PY2'
t = "docs/agile/tasks/TASK-0001-first-task.md"
s = open(t).read().replace(
    "lessons: []\nlessons_waiver: NO-LESSON (ran clean)",
    "lessons: [LESSON-0404]\nlessons_waiver: null")
open(t, "w").write(s)
PY2
python3 .claude/scripts/agile.py lint 2>&1 | grep -q "LESSON-0404" \
  && ok "a lessons: entry that resolves to nothing is rejected" \
  || bad "an unresolvable lesson id was accepted"

python3 - <<'PY2'
t = "docs/agile/tasks/TASK-0001-first-task.md"
s = open(t).read().replace("lessons: [LESSON-0404]", "lessons: [LESSON-0002]")
open(t, "w").write(s)
PY2
want 0 "a resolvable lesson satisfies the gate" -- python3 .claude/scripts/agile.py lint
python3 - <<'PY2'
t = "docs/agile/tasks/TASK-0001-first-task.md"
s = open(t).read().replace("status: verify", "status: review")
s = s.replace("lessons: [LESSON-0002]\nlessons_waiver: null",
              "lessons: [LESSON-0002]\nlessons_waiver: null")
open(t, "w").write(s)
PY2
want 0 "the ticket lints clean back at review" -- python3 .claude/scripts/agile.py lint

echo "== the role agents are rendered"
for a in pm qa qa-spec; do
  [ -f ".claude/agents/$a.md" ] && ok "$a is rendered" || bad "$a is missing"
  grep -q "{{" ".claude/agents/$a.md" && bad "unrendered placeholder in $a" \
    || ok "no placeholders left in $a"
done
grep -q "^model: opus" .claude/agents/qa-spec.md \
  && ok "qa-spec takes its model from policy.models" \
  || bad "qa-spec did not get its model"
python3 - <<'PY2'
import json
c = json.load(open("forge.json"))
c.setdefault("policy", {}).setdefault("models", {})["qa"] = "haiku"
json.dump(c, open("forge.json", "w"), indent=2)
PY2
"$FORGE/bin/forge" agents "$WORK" --force >/dev/null 2>&1
grep -q "^model: haiku" .claude/agents/qa.md \
  && ok "policy.models overrides a role's model" || bad "policy.models was ignored"
python3 - <<'PY2'
import json
c = json.load(open("forge.json"))
c["policy"]["models"].pop("qa")
json.dump(c, open("forge.json", "w"), indent=2)
PY2
"$FORGE/bin/forge" agents "$WORK" --force >/dev/null 2>&1

echo "== generated indexes are byte-stable"
python3 .claude/scripts/agile.py index >/dev/null
cp docs/agile/INDEX.md /tmp/forge-index-a
python3 .claude/scripts/agile.py index >/dev/null
cmp -s /tmp/forge-index-a docs/agile/INDEX.md && ok "agile index is byte-stable" \
  || bad "agile index is not byte-stable"

echo "== hooks"
grep -q "The operator decides what goes on the board" CLAUDE.md \
  && ok "the managed CLAUDE.md block states the consent rule" \
  || bad "CLAUDE.md does not state the consent rule"
grep -q "guard-ticket.py" .claude/settings.json \
  && ok "settings.json registers the ticket-consent hook" \
  || bad "settings.json does not run guard-ticket.py"

hook() { printf '%s' "$2" | python3 ".claude/scripts/$1" >/dev/null 2>&1; echo $?; }
[ "$(hook guard-index.py '{"tool_input":{"file_path":"docs/agile/INDEX.md"}}')" = 2 ] \
  && ok "guard-index denies editing the board" || bad "guard-index let the board through"
[ "$(hook guard-index.py '{"tool_input":{"file_path":"docs/lessons/INDEX.md"}}')" = 2 ] \
  && ok "guard-index denies editing the lessons index" || bad "guard-index let the lessons index through"
[ "$(hook guard-index.py '{"tool_input":{"file_path":"docs/agile/tasks/TASK-0001-first-task.md"}}')" = 0 ] \
  && ok "guard-index allows a ticket" || bad "guard-index blocked a ticket"
[ "$(hook guard-kb.py '{"tool_input":{"file_path":"docs/knowledge/api/business-rule/notes.md"}}')" = 2 ] \
  && ok "guard-kb denies a misnamed note" || bad "guard-kb allowed a misnamed note"
[ "$(hook guard-kb.py '{"tool_input":{"file_path":"docs/knowledge/nope/business-rule/{business-rule} x y - 2026-10-03.md"}}')" = 2 ] \
  && ok "guard-kb denies an unknown scope" || bad "guard-kb allowed an unknown scope"
[ "$(hook guard-kb.py '{"tool_input":{"file_path":"docs/agile/tasks/TASK-0009-new.md","content":"---\nid: TASK-0009\nspec: null\n---\n"}}')" = 2 ] \
  && ok "guard-kb denies a new ticket with no docs:" || bad "guard-kb allowed a ticket with no docs:"
[ "$(hook guard-kb.py '{"tool_input":{"file_path":"docs/agile/tasks/TASK-0009-new.md","content":"---\nid: TASK-0009\ndocs: []\n---\n"}}')" = 2 ] \
  && ok "guard-kb denies a new ticket with no spec:" || bad "guard-kb allowed a ticket with no spec:"
[ "$(hook guard-kb.py '{"tool_input":{"file_path":"docs/agile/specs/notes.md"}}')" = 2 ] \
  && ok "guard-kb denies a misnamed spec" || bad "guard-kb allowed a misnamed spec"
[ "$(hook guard-kb.py '{"tool_input":{"file_path":"docs/agile/specs/TASK-0404.md"}}')" = 2 ] \
  && ok "guard-kb denies a spec for a ticket that does not exist" \
  || bad "guard-kb allowed an orphan spec"
[ "$(hook guard-kb.py '{"tool_input":{"file_path":"docs/agile/specs/TASK-0001.md"}}')" = 0 ] \
  && ok "guard-kb allows a real spec" || bad "guard-kb blocked a real spec"
NEWTICKET='{"tool_input":{"file_path":"docs/agile/tasks/TASK-0042-new.md","content":"---\nid: TASK-0042\ntitle: Something an agent noticed\nscope: api\n---\n"}}'
ask() { printf '%s' "$1" | python3 .claude/scripts/guard-ticket.py 2>/dev/null; }
ask "$NEWTICKET" | grep -q '"permissionDecision": "ask"' \
  && ok "guard-ticket asks the operator before a new ticket" \
  || bad "guard-ticket let a new ticket through unasked"
ask "$NEWTICKET" | grep -q "TASK-0042" \
  && ok "the prompt names the ticket it is asking about" \
  || bad "the prompt does not name the ticket"
[ -z "$(ask '{"tool_input":{"file_path":"docs/agile/tasks/TASK-0001-first-task.md","content":"x"}}')" ] \
  && ok "guard-ticket is silent on an existing ticket" \
  || bad "guard-ticket asked about an edit of an existing ticket"
[ -z "$(ask '{"tool_input":{"file_path":"docs/agile/specs/TASK-0001.md","content":"x"}}')" ] \
  && ok "guard-ticket is silent outside the ticket folders" \
  || bad "guard-ticket asked about a file that is not a ticket"
python3 - <<'PY2'
import json
c = json.load(open("forge.json"))
c.setdefault("policy", {})["ticket_consent"] = "off"
json.dump(c, open("forge.json", "w"), indent=2)
PY2
[ -z "$(ask "$NEWTICKET")" ] \
  && ok "policy.ticket_consent off restores the unprompted board" \
  || bad "ticket_consent off still prompted"
python3 - <<'PY2'
import json
c = json.load(open("forge.json"))
c["policy"].pop("ticket_consent")
json.dump(c, open("forge.json", "w"), indent=2)
PY2
BOUNCE='{"tool_input":{"file_path":"docs/agile/tasks/TASK-0001-first-task.md","old_string":"status: review","new_string":"status: in_progress"}}'
[ "$(hook lesson-nudge.py "$BOUNCE")" = 2 ] \
  && ok "lesson-nudge fires on a bounce" || bad "lesson-nudge missed a bounce"
printf '%s' "$BOUNCE" | python3 .claude/scripts/lesson-nudge.py 2>&1 | grep -q "lessons.py confirm" \
  && ok "the nudge offers confirming before filing" || bad "the nudge does not mention confirm"
FORWARD='{"tool_input":{"file_path":"docs/agile/tasks/TASK-0001-first-task.md","old_string":"status: in_progress","new_string":"status: review"}}'
[ "$(hook lesson-nudge.py "$FORWARD")" = 0 ] \
  && ok "lesson-nudge is silent on a forward move" || bad "lesson-nudge fired on a forward move"
ELSEWHERE='{"tool_input":{"file_path":"README.md","old_string":"status: review","new_string":"status: todo"}}'
[ "$(hook lesson-nudge.py "$ELSEWHERE")" = 0 ] \
  && ok "lesson-nudge ignores a file that is not a ticket" || bad "lesson-nudge fired outside the tracker"

echo "== upgrading a board that predates the spec gate"
OLD="$WORK/../forge-smoke-legacy-$$"
rm -rf "$OLD"; mkdir -p "$OLD"; (cd "$OLD" && git init -q .)
"$FORGE/bin/forge" init "$OLD" --preset monorepo --name Legacy >/dev/null 2>&1
  cd "$OLD" || exit 1
  cp "$WORK/docs/agile/backlog/EPIC-001-bootstrap.md" docs/agile/backlog/
  # a ticket written before `spec:` existed, caught mid-flight by the upgrade
  cat > docs/agile/tasks/TASK-0001-legacy.md <<EOT
---
id: TASK-0001
type: task
title: Written before the spec gate existed
status: in_progress
parent: EPIC-001
scope: api
priority: P2
assignee: api-engineer
claimed_at: $(date -u +%Y-%m-%dT%H:%M:%SZ)
branch: feat/legacy
pr: null
merge_sha: null
blocked_by: []
docs: []
docs_waiver: NO-DOCS (a fixture)
labels: []
created: $TODAY
updated: $TODAY
---

## Goal

Exist.

## Acceptance criteria

- [ ] it works

## Log

- $TODAY opened before the gate
EOT
  python3 - <<'PY2'
import json
c = json.load(open("forge.json"))
c["policy"].pop("spec_first", None)      # as an older forge.json would be
for k in ("require_lessons", "lesson_budget", "lesson_stale_days"):
    c["policy"].pop(k, None)
json.dump(c, open("forge.json", "w"), indent=2)
PY2
  "$FORGE/bin/forge" upgrade . >/dev/null 2>&1
  SF="$(python3 -c 'import json;print(json.load(open("forge.json"))["policy"]["spec_first"])')"
  [ "$SF" = "False" ] && ok "upgrade leaves the gate off while tickets are in flight" \
    || bad "upgrade turned the spec gate on under a live board (spec_first=$SF)"
  RL="$(python3 -c 'import json;print(json.load(open("forge.json"))["policy"]["require_lessons"])')"
  [ "$RL" = "False" ] && ok "upgrade leaves the lessons gate off while tickets are in flight" \
    || bad "upgrade turned the lessons gate on under a live board (require_lessons=$RL)"
  [ -f docs/lessons/README.md ] && ok "upgrade installs the lessons convention" \
    || bad "upgrade did not create docs/lessons/"
  OUT="$(python3 .claude/scripts/agile.py lint 2>&1)"; RC=$?
  [ "$RC" != 1 ] && ! printf '%s' "$OUT" | grep -q "ERROR" \
    && ok "a pre-gate board still lints without errors" \
    || { bad "upgrading broke a healthy board"; printf '%s\n' "$OUT" | sed 's/^/       /'; }
  printf '%s' "$OUT" | grep -q "spec_first" \
    && ok "lint says what turning the gate on would cost" \
    || bad "lint is silent about the disabled gate"
  python3 .claude/scripts/forge.py doctor 2>&1 | grep -q "spec_first" \
    && ok "doctor keeps asking for the gate to be turned on" \
    || bad "doctor does not mention the disabled gate"
  [ -d docs/agile/specs ] && ok "upgrade creates specs/ in an existing project" \
    || bad "upgrade did not create specs/"
cd "$WORK" || exit 1
rm -rf "$OLD"

echo "== detection and --auto"
FIX="$WORK/../forge-smoke-fixture-$$"
rm -rf "$FIX"; mkdir -p "$FIX/apps/web" "$FIX/services/api"
git -C "$FIX" init -q
cat > "$FIX/apps/web/package.json" <<'EOT'
{"name":"web","scripts":{"test":"jest","tsc":"tsc --noEmit","build":"next build"},
 "dependencies":{"next":"16.0.0"},"devDependencies":{"typescript":"5.6.0"}}
EOT
cat > "$FIX/services/api/pyproject.toml" <<'EOT'
[project]
name = "api"
dependencies = ["fastapi"]
[dependency-groups]
dev = ["pytest", "ruff"]
EOT
OUT="$("$FORGE/bin/forge" detect "$FIX" 2>&1)"
printf '%s' "$OUT" | grep -q "scope web" && printf '%s' "$OUT" | grep -q "scope api"   && ok "detect finds both parts of a mixed monorepo"   || { bad "detect missed a scope"; printf '%s\n' "$OUT" | sed 's/^/       /'; }
printf '%s' "$OUT" | grep -q "npm test" && printf '%s' "$OUT" | grep -q "pytest -q"   && ok "detect reads the real test commands" || bad "detect invented or missed a command"

"$FORGE/bin/forge" init "$FIX" --auto --name Fixture >/dev/null 2>&1
( cd "$FIX" && want 0 "a repo initialised with --auto passes doctor" -- \
    python3 .claude/scripts/forge.py doctor )
[ -f "$FIX/.claude/agents/web-engineer.md" ] && [ -f "$FIX/.claude/agents/api-engineer.md" ] \
  && ok "--auto renders an agent per detected scope" || bad "--auto skipped an agent"

echo "== Kimi Code runtime"
KIMI="$WORK/../forge-smoke-kimi-$$"
rm -rf "$KIMI"; mkdir -p "$KIMI/apps/web"
git -C "$KIMI" init -q
git -C "$KIMI" config user.email forge@example.com
git -C "$KIMI" config user.name forge
echo '{"name":"w","scripts":{"test":"jest"}}' > "$KIMI/apps/web/package.json"
"$FORGE/bin/forge" init "$KIMI" --auto --runtime kimi --name KimiSmoke >/dev/null 2>&1
[ "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["runtime"])' "$KIMI/forge.json")" = "kimi" ] \
  && ok "--runtime kimi is recorded in forge.json" || bad "Kimi runtime was not recorded"
[ -f "$KIMI/AGENTS.md" ] && [ ! -e "$KIMI/CLAUDE.md" ] \
  && ok "Kimi writes AGENTS.md instead of CLAUDE.md" || bad "Kimi instruction file is wrong"
for a in pm qa qa-spec web-engineer; do
  [ -f "$KIMI/.kimi-code/agents/$a.md" ] && ok "Kimi renders $a" || bad "Kimi did not render $a"
done
[ -f "$KIMI/.kimi-code/skills/project-knowledge/SKILL.md" ] \
  && ok "Kimi installs the operating skills" || bad "Kimi operating skills are missing"
[ -f "$KIMI/.kimi-code/skills/forge-agile-work/SKILL.md" ] \
  && ok "Claude commands become Kimi skills" || bad "Kimi work command is missing"
grep -q '^name: forge-agile-work$' "$KIMI/.kimi-code/skills/forge-agile-work/SKILL.md" \
  && grep -q '^type: flow$' "$KIMI/.kimi-code/skills/forge-agile-work/SKILL.md" \
  && ok "Kimi command skills have native frontmatter" || bad "Kimi command frontmatter is invalid"
grep -q '/skill:forge-agile-close' "$KIMI/AGENTS.md" \
  && ok "Kimi instructions use discovered skill commands" || bad "Kimi instructions kept Claude commands"
if grep -q '^model:' "$KIMI/.kimi-code/agents/pm.md"
then bad "Kimi agent kept Claude model metadata"
else ok "Kimi agent omits unsupported model metadata"; fi
[ ! -e "$KIMI/.claude/settings.json" ] && [ ! -e "$KIMI/.claude/commands" ] \
  && ok "Kimi installs no Claude commands or settings" || bad "Kimi installed Claude-only files"
want 0 "Kimi installation passes doctor" -- \
  python3 "$KIMI/.claude/scripts/forge.py" doctor --root "$KIMI"
mv "$KIMI/.kimi-code/agents/web-engineer.md" "$KIMI/.kimi-code/agents/web-engineer.md.off"
OUT="$(python3 "$KIMI/.claude/scripts/forge.py" doctor --root "$KIMI" 2>&1)"; RC=$?
[ "$RC" = 2 ] && printf '%s' "$OUT" | grep -q '.kimi-code/agents/web-engineer.md' \
  && ok "Kimi doctor checks the selected agent directory" \
  || bad "Kimi doctor did not catch a missing engineer"
mv "$KIMI/.kimi-code/agents/web-engineer.md.off" "$KIMI/.kimi-code/agents/web-engineer.md"
cp "$KIMI/.kimi-code/skills/agile-dod/SKILL.md" "$KIMI/.kimi-code/skills/agile-dod/SKILL.md.bak"
echo 'project-local addition' >> "$KIMI/.kimi-code/skills/agile-dod/SKILL.md"
"$FORGE/bin/forge" init "$KIMI" >/dev/null 2>&1
grep -q 'project-local addition' "$KIMI/.kimi-code/skills/agile-dod/SKILL.md" \
  && ok "Kimi init without --force preserves an edited skill" \
  || bad "Kimi init overwrote an edited skill without --force"
mv "$KIMI/.kimi-code/skills/agile-dod/SKILL.md.bak" "$KIMI/.kimi-code/skills/agile-dod/SKILL.md"
git -C "$KIMI" add -A
git -C "$KIMI" commit -qm 'test: installs Kimi harness'
"$FORGE/bin/forge" upgrade "$KIMI" --agents >/dev/null 2>&1
[ -z "$(git -C "$KIMI" status --porcelain)" ] \
  && ok "Kimi upgrade leaves an up-to-date install unchanged" \
  || bad "Kimi upgrade changed an up-to-date install"
"$FORGE/bin/forge" upgrade "$KIMI" --agents >/dev/null 2>&1
[ -z "$(git -C "$KIMI" status --porcelain)" ] \
  && ok "a second Kimi upgrade has zero diff" || bad "Kimi upgrade is not idempotent"
rm -rf "$KIMI"

echo "== Hermes runtime"
HERMES="$WORK/../forge-smoke-hermes-$$"
rm -rf "$HERMES"; mkdir -p "$HERMES/apps/web"
git -C "$HERMES" init -q
git -C "$HERMES" config user.email forge@example.com
git -C "$HERMES" config user.name forge
echo '{"name":"w","scripts":{"test":"jest"}}' > "$HERMES/apps/web/package.json"
"$FORGE/bin/forge" init "$HERMES" --auto --runtime hermes --name HermesSmoke >/dev/null 2>&1
[ "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["runtime"])' "$HERMES/forge.json")" = "hermes" ] \
  && ok "--runtime hermes is recorded in forge.json" || bad "Hermes runtime was not recorded"
[ -f "$HERMES/AGENTS.md" ] && [ ! -e "$HERMES/CLAUDE.md" ] \
  && ok "Hermes writes AGENTS.md instead of CLAUDE.md" || bad "Hermes instruction file is wrong"
for a in pm qa qa-spec web-engineer; do
  [ -f "$HERMES/.hermes/agents/$a.md" ] && ok "Hermes renders $a" || bad "Hermes did not render $a"
done
[ -f "$HERMES/.hermes/skills/project-knowledge/SKILL.md" ] \
  && ok "Hermes installs the operating skills" || bad "Hermes operating skills are missing"
[ -f "$HERMES/.hermes/skills/forge-agile-work/SKILL.md" ] \
  && ok "Claude commands become Hermes skills" || bad "Hermes work command is missing"
grep -q '^name: forge-agile-work$' "$HERMES/.hermes/skills/forge-agile-work/SKILL.md" \
  && grep -q '^description: ' "$HERMES/.hermes/skills/forge-agile-work/SKILL.md" \
  && ok "Hermes command skills have native frontmatter" || bad "Hermes command frontmatter is invalid"
if grep -q -e '^type:' -e '^model:' -e '^tools:' -e 'argument-hint' "$HERMES/.hermes/skills/forge-agile-work/SKILL.md" \
     || grep -q -e '^model:' -e '^tools:' "$HERMES/.hermes/agents/pm.md"
then bad "Hermes files kept Claude/Kimi-only metadata"
else ok "Hermes files omit unsupported metadata"; fi
grep -q '\$ARGUMENTS' "$HERMES/.hermes/skills/forge-agile-work/SKILL.md" \
  && bad "Hermes skill kept unsubstituted \$ARGUMENTS" || ok "Hermes skills replace \$ARGUMENTS"
grep -q 'forge-agile-close' "$HERMES/AGENTS.md" \
  && grep -q 'hermes skills trust' "$HERMES/AGENTS.md" \
  && grep -q 'delegate_task' "$HERMES/AGENTS.md" \
  && grep -q '.hermes/agents' "$HERMES/AGENTS.md" \
  && ok "Hermes instructions carry the skill, trust and dispatch notes" \
  || bad "Hermes instructions kept Claude mechanics"
if grep -q 'PreToolUse' "$HERMES/AGENTS.md"
then bad "Hermes instructions claim a hook that cannot fire"
else ok "Hermes instructions assert no project-level hooks"; fi
[ ! -e "$HERMES/.claude/settings.json" ] && [ ! -e "$HERMES/.claude/commands" ] \
  && ok "Hermes installs no Claude commands or settings" || bad "Hermes installed Claude-only files"
want 0 "Hermes installation passes doctor" -- \
  python3 "$HERMES/.claude/scripts/forge.py" doctor --root "$HERMES"
mv "$HERMES/.hermes/agents/web-engineer.md" "$HERMES/.hermes/agents/web-engineer.md.off"
OUT="$(python3 "$HERMES/.claude/scripts/forge.py" doctor --root "$HERMES" 2>&1)"; RC=$?
[ "$RC" = 2 ] && printf '%s' "$OUT" | grep -q '.hermes/agents/web-engineer.md' \
  && ok "Hermes doctor checks the selected agent directory" \
  || bad "Hermes doctor did not catch a missing engineer"
mv "$HERMES/.hermes/agents/web-engineer.md.off" "$HERMES/.hermes/agents/web-engineer.md"
cp "$HERMES/.hermes/skills/agile-dod/SKILL.md" "$HERMES/.hermes/skills/agile-dod/SKILL.md.bak"
echo 'project-local addition' >> "$HERMES/.hermes/skills/agile-dod/SKILL.md"
"$FORGE/bin/forge" init "$HERMES" >/dev/null 2>&1
grep -q 'project-local addition' "$HERMES/.hermes/skills/agile-dod/SKILL.md" \
  && ok "Hermes init without --force preserves an edited skill" \
  || bad "Hermes init overwrote an edited skill without --force"
mv "$HERMES/.hermes/skills/agile-dod/SKILL.md.bak" "$HERMES/.hermes/skills/agile-dod/SKILL.md"
git -C "$HERMES" add -A
git -C "$HERMES" commit -qm 'test: installs Hermes harness'
"$FORGE/bin/forge" upgrade "$HERMES" --agents >/dev/null 2>&1
[ -z "$(git -C "$HERMES" status --porcelain)" ] \
  && ok "Hermes upgrade leaves an up-to-date install unchanged" \
  || bad "Hermes upgrade changed an up-to-date install"
"$FORGE/bin/forge" upgrade "$HERMES" --agents >/dev/null 2>&1
[ -z "$(git -C "$HERMES" status --porcelain)" ] \
  && ok "a second Hermes upgrade has zero diff" || bad "Hermes upgrade is not idempotent"
rm -rf "$HERMES"

echo "== Antigravity runtime"
AGY="$WORK/../forge-smoke-antigravity-$$"
rm -rf "$AGY"; mkdir -p "$AGY/apps/web"
git -C "$AGY" init -q
git -C "$AGY" config user.email forge@example.com
git -C "$AGY" config user.name forge
echo '{"name":"w","scripts":{"test":"jest"}}' > "$AGY/apps/web/package.json"
"$FORGE/bin/forge" init "$AGY" --auto --runtime antigravity --name AgySmoke >/dev/null 2>&1
[ "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["runtime"])' "$AGY/forge.json")" = "antigravity" ] \
  && ok "--runtime antigravity is recorded in forge.json" || bad "Antigravity runtime was not recorded"
[ -f "$AGY/AGENTS.md" ] && [ ! -e "$AGY/CLAUDE.md" ] \
  && ok "Antigravity writes AGENTS.md instead of CLAUDE.md" || bad "Antigravity instruction file is wrong"
for a in pm qa qa-spec web-engineer; do
  [ -f "$AGY/.agents/agents/$a.md" ] && ok "Antigravity renders $a" || bad "Antigravity did not render $a"
done
grep -q '^subagent: true$' "$AGY/.agents/agents/pm.md" \
  && grep -q '^mainAgent: false$' "$AGY/.agents/agents/pm.md" \
  && ok "Antigravity agents declare subagent frontmatter" \
  || bad "Antigravity agents missing subagent/mainAgent frontmatter"
if grep -q -e '^tools:' -e '^model:' "$AGY/.agents/agents/pm.md"
then bad "Antigravity agent kept Claude tools or model metadata"
else ok "Antigravity agent omits Claude tools and model tiers"; fi
python3 - "$AGY/forge.json" <<'PY2'
import json, sys
p = sys.argv[1]
c = json.load(open(p))
c.setdefault("policy", {})["models"] = {"qa": "flash", "qa_spec": "opus"}
json.dump(c, open(p, "w"), indent=2)
PY2
"$FORGE/bin/forge" agents "$AGY" --force >/dev/null 2>&1
grep -q '^model: flash$' "$AGY/.agents/agents/qa.md" \
  && ! grep -q '^model:' "$AGY/.agents/agents/qa-spec.md" \
  && ok "Antigravity keeps Antigravity model tiers and strips Claude ones" \
  || bad "Antigravity model tier filtering failed"
python3 - "$AGY/forge.json" <<'PY2'
import json, sys
p = sys.argv[1]
c = json.load(open(p))
c["policy"].pop("models", None)
json.dump(c, open(p, "w"), indent=2)
PY2
"$FORGE/bin/forge" agents "$AGY" --force >/dev/null 2>&1
[ -f "$AGY/.agents/skills/project-knowledge/SKILL.md" ] \
  && ok "Antigravity installs the operating skills" || bad "Antigravity operating skills are missing"
[ -f "$AGY/.agents/skills/forge-agile-work/SKILL.md" ] \
  && ok "Claude commands become Antigravity skills" || bad "Antigravity work skill is missing"
grep -q '^name: forge-agile-work$' "$AGY/.agents/skills/forge-agile-work/SKILL.md" \
  && grep -q '^description: ' "$AGY/.agents/skills/forge-agile-work/SKILL.md" \
  && ok "Antigravity command skills have native frontmatter" || bad "Antigravity command frontmatter is invalid"
if grep -q -e '^type:' -e '^model:' -e '^tools:' -e 'argument-hint' "$AGY/.agents/skills/forge-agile-work/SKILL.md"
then bad "Antigravity skill kept Claude/Kimi-only metadata"
else ok "Antigravity skills omit unsupported metadata"; fi
grep -q '\$ARGUMENTS' "$AGY/.agents/skills/forge-agile-work/SKILL.md" \
  && bad "Antigravity skill kept unsubstituted \$ARGUMENTS" || ok "Antigravity skills replace \$ARGUMENTS"
grep -q '`ask_question`' "$AGY/.agents/skills/forge-agile-work/SKILL.md" \
  && ! grep -q 'AskUserQuestion' "$AGY/.agents/skills/forge-agile-work/SKILL.md" \
  && ok "Antigravity work skill uses ask_question" || bad "Antigravity work skill kept AskUserQuestion"
grep -q '/forge-agile-close' "$AGY/AGENTS.md" \
  && grep -q 'invoke_subagent' "$AGY/AGENTS.md" \
  && grep -q '.agents/agents' "$AGY/AGENTS.md" \
  && grep -q '.agents/hooks.json' "$AGY/AGENTS.md" \
  && grep -q 'PreToolUse' "$AGY/AGENTS.md" \
  && ok "Antigravity instructions carry skill, dispatch and hook notes" \
  || bad "Antigravity instructions missing expected notes"
[ -f "$AGY/.agents/hooks.json" ] \
  && [ ! -e "$AGY/.claude/settings.json" ] && [ ! -e "$AGY/.claude/commands" ] \
  && ok "Antigravity writes .agents/hooks.json and no Claude-only files" \
  || bad "Antigravity hooks or Claude-only file layout is wrong"
python3 - "$AGY/.agents/hooks.json" <<'PY2' \
  && ok "Antigravity hooks.json registers all forge lifecycle hooks" \
  || bad "Antigravity hooks.json is invalid or incomplete"
import json, sys
data = json.load(open(sys.argv[1]))
fg = data["forge"]
text = json.dumps(fg)
for needle in ("guard-index.py", "guard-kb.py", "guard-ticket.py",
               "kb-nudge.py", "lesson-nudge.py", "kb-context.py", "agile.py index"):
    assert needle in text, needle
for event in ("PreToolUse", "PostToolUse", "PreInvocation", "Stop"):
    assert event in fg, event
PY2
# Run all 6 hook scripts from .agents/ (Antigravity's hook CWD) with Antigravity JSON payloads
cat > "$AGY/docs/agile/tasks/TASK-0001-agy.md" <<EOT
---
id: TASK-0001
type: task
title: Antigravity hook test
status: review
parent: EPIC-001
scope: web
priority: P2
assignee: qa
claimed_at: null
branch: feat/agy
pr: https://example.com/pr/1
merge_sha: null
blocked_by: []
spec: null
spec_waiver: NO-SPEC (fixture)
docs: []
docs_waiver: null
labels: []
created: $TODAY
updated: $TODAY
---
EOT
agy_hook() { ( cd "$AGY/.agents" && printf '%s' "$2" | python3 "../.claude/scripts/$1" ); }
OUT="$(agy_hook guard-index.py '{"hookEventName":"PreToolUse","toolCall":{"name":"edit_file","args":{"Path":"docs/agile/INDEX.md"}}}')"
[ $? = 0 ] && printf '%s' "$OUT" | grep -q '"decision": "deny"' \
  && ok "Antigravity guard-index denies INDEX.md with exit 0 + JSON" \
  || bad "Antigravity guard-index failed ($OUT)"
OUT="$(agy_hook guard-index.py '{"hookEventName":"PreToolUse","toolCall":{"name":"edit_file","args":{"Path":"docs/agile/tasks/TASK-0001-agy.md"}}}')"
[ "$OUT" = "{}" ] && ok "Antigravity guard-index allows a ticket with {}" \
  || bad "Antigravity guard-index allow output wrong ($OUT)"
OUT="$(agy_hook guard-kb.py '{"hookEventName":"PreToolUse","toolCall":{"name":"write_file","args":{"Path":"docs/knowledge/web/business-rule/bad.md"}}}')"
[ $? = 0 ] && printf '%s' "$OUT" | grep -q '"decision": "deny"' \
  && ok "Antigravity guard-kb denies a misnamed note with exit 0 + JSON" \
  || bad "Antigravity guard-kb misnamed note failed ($OUT)"
OUT="$(agy_hook guard-kb.py '{"hookEventName":"PreToolUse","toolCall":{"name":"write_file","args":{"Path":"docs/agile/tasks/TASK-0009-new.md","Content":"---\nid: TASK-0009\nspec: null\n---\n"}}}')"
[ $? = 0 ] && printf '%s' "$OUT" | grep -q '"decision": "deny"' \
  && ok "Antigravity guard-kb denies a new ticket missing docs:" \
  || bad "Antigravity guard-kb new ticket check failed ($OUT)"
OUT="$(agy_hook guard-kb.py '{"hookEventName":"PreToolUse","toolCall":{"name":"write_file","args":{"Path":"docs/agile/specs/TASK-0001.md"}}}')"
[ "$OUT" = "{}" ] && ok "Antigravity guard-kb allows a real spec with {}" \
  || bad "Antigravity guard-kb real spec failed ($OUT)"
OUT="$(agy_hook guard-ticket.py '{"hookEventName":"PreToolUse","toolCall":{"name":"write_file","args":{"Path":"docs/agile/tasks/TASK-0042-new.md","Content":"---\nid: TASK-0042\ntitle: Spotted by agent\nscope: web\n---\n"}}}')"
[ $? = 0 ] && printf '%s' "$OUT" | grep -q '"decision": "ask"' && printf '%s' "$OUT" | grep -q 'TASK-0042' \
  && ok "Antigravity guard-ticket asks before a new ticket" \
  || bad "Antigravity guard-ticket failed ($OUT)"
OUT="$(agy_hook guard-ticket.py '{"hookEventName":"PreToolUse","toolCall":{"name":"write_file","args":{"Path":"docs/agile/tasks/TASK-0001-agy.md","Content":"x"}}}')"
[ "$OUT" = "{}" ] && ok "Antigravity guard-ticket is silent on an existing ticket" \
  || bad "Antigravity guard-ticket asked on existing ticket ($OUT)"
OUT="$(agy_hook kb-nudge.py '{"hookEventName":"PostToolUse","result":"Edited file.","toolCall":{"name":"edit_file","args":{"Path":"docs/agile/tasks/TASK-0001-agy.md"}}}')"
[ $? = 0 ] && printf '%s' "$OUT" | grep -q '"overwriteResult":' && printf '%s' "$OUT" | grep -q 'Edited file.' && printf '%s' "$OUT" | grep -q 'NO-DOCS' \
  && ok "Antigravity kb-nudge appends nudge via overwriteResult" \
  || bad "Antigravity kb-nudge failed ($OUT)"
OUT="$(agy_hook lesson-nudge.py '{"hookEventName":"PostToolUse","result":"Edited.","toolCall":{"name":"edit_file","args":{"Path":"docs/agile/tasks/TASK-0001-agy.md","Target":"status: review","Replacement":"status: in_progress"}}}')"
[ $? = 0 ] && printf '%s' "$OUT" | grep -q '"overwriteResult":' && printf '%s' "$OUT" | grep -q 'lessons.py confirm' \
  && ok "Antigravity lesson-nudge fires on Target/Replacement bounce" \
  || bad "Antigravity lesson-nudge Target/Replacement failed ($OUT)"
OUT="$(agy_hook lesson-nudge.py '{"hookEventName":"PostToolUse","result":"Edited.","toolCall":{"name":"edit_file","args":{"Path":"docs/agile/tasks/TASK-0001-agy.md","Edits":[{"Target":"status: review","Replacement":"status: in_progress"}]}}}')"
[ $? = 0 ] && printf '%s' "$OUT" | grep -q '"overwriteResult":' \
  && ok "Antigravity lesson-nudge fires on Edits list bounce" \
  || bad "Antigravity lesson-nudge Edits list failed ($OUT)"
OUT="$(agy_hook lesson-nudge.py '{"hookEventName":"PostToolUse","result":"Edited.","toolCall":{"name":"edit_file","args":{"Path":"docs/agile/tasks/TASK-0001-agy.md","Target":"status: in_progress","Replacement":"status: review"}}}')"
[ "$OUT" = "{}" ] && ok "Antigravity lesson-nudge is silent on a forward move" \
  || bad "Antigravity lesson-nudge fired on forward move ($OUT)"
OUT="$(agy_hook kb-context.py '{"hookEventName":"PreInvocation","invocationNum":0,"lastUserInput":"/forge-agile-work TASK-0001"}')"
[ $? = 0 ] && printf '%s' "$OUT" | grep -q '"injectSteps":' && printf '%s' "$OUT" | grep -q '.agents/skills/project-knowledge/SKILL.md' \
  && ok "Antigravity kb-context injects on PreInvocation invocationNum 0" \
  || bad "Antigravity kb-context failed ($OUT)"
OUT="$(agy_hook kb-context.py '{"hookEventName":"PreInvocation","invocationNum":1,"lastUserInput":"/forge-agile-work TASK-0001"}')"
[ "$OUT" = "{}" ] && ok "Antigravity kb-context debounces invocationNum > 0" \
  || bad "Antigravity kb-context re-injected on invocationNum 1 ($OUT)"
rm -f "$AGY/docs/agile/tasks/TASK-0001-agy.md"
want 0 "Antigravity installation passes doctor" -- \
  python3 "$AGY/.claude/scripts/forge.py" doctor --root "$AGY"
mv "$AGY/.agents/agents/web-engineer.md" "$AGY/.agents/agents/web-engineer.md.off"
OUT="$(python3 "$AGY/.claude/scripts/forge.py" doctor --root "$AGY" 2>&1)"; RC=$?
[ "$RC" = 2 ] && printf '%s' "$OUT" | grep -q '.agents/agents/web-engineer.md' \
  && ok "Antigravity doctor checks the selected agent directory" \
  || bad "Antigravity doctor did not catch a missing engineer"
mv "$AGY/.agents/agents/web-engineer.md.off" "$AGY/.agents/agents/web-engineer.md"
cp "$AGY/.agents/skills/agile-dod/SKILL.md" "$AGY/.agents/skills/agile-dod/SKILL.md.bak"
echo 'project-local addition' >> "$AGY/.agents/skills/agile-dod/SKILL.md"
"$FORGE/bin/forge" init "$AGY" >/dev/null 2>&1
grep -q 'project-local addition' "$AGY/.agents/skills/agile-dod/SKILL.md" \
  && ok "Antigravity init without --force preserves an edited skill" \
  || bad "Antigravity init overwrote an edited skill without --force"
mv "$AGY/.agents/skills/agile-dod/SKILL.md.bak" "$AGY/.agents/skills/agile-dod/SKILL.md"
python3 - "$AGY/.agents/hooks.json" <<'PY2'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["custom-user-hook"] = {"Stop": [{"type": "command", "command": "printf '{}'"}]}
json.dump(d, open(p, "w"), indent=2); open(p, "a").write("\n")
PY2
git -C "$AGY" add -A
git -C "$AGY" commit -qm 'test: installs Antigravity harness'
"$FORGE/bin/forge" upgrade "$AGY" --agents >/dev/null 2>&1
grep -q '"custom-user-hook"' "$AGY/.agents/hooks.json" \
  && ok "Antigravity upgrade preserves user-defined hook groups" \
  || bad "Antigravity upgrade dropped a user hook group"
[ -z "$(git -C "$AGY" status --porcelain)" ] \
  && ok "Antigravity upgrade leaves an up-to-date install unchanged" \
  || bad "Antigravity upgrade changed an up-to-date install"
"$FORGE/bin/forge" upgrade "$AGY" --agents >/dev/null 2>&1
[ -z "$(git -C "$AGY" status --porcelain)" ] \
  && ok "a second Antigravity upgrade has zero diff" || bad "Antigravity upgrade is not idempotent"
rm -rf "$AGY"

echo "== submodule layout"
SUB="$WORK/../forge-smoke-sub-$$"
rm -rf "$SUB"; mkdir -p "$SUB/backend/app" "$SUB/frontend"
git -C "$SUB" init -q
printf '[submodule "backend"]\n\tpath = backend\n\turl = git@example.com:a/b.git\n' > "$SUB/.gitmodules"
echo '{"name":"b","scripts":{"test":"phpunit"}}' > "$SUB/backend/app/composer.json"
OUT="$("$FORGE/bin/forge" detect "$SUB" 2>&1)"
printf '%s' "$OUT" | grep -q "super-repo with submodules" \
  && ok "detect recognises a super-repo" || bad "detect missed the submodules"
printf '%s' "$OUT" | grep -q "backend/app" \
  && ok "detect finds an application nested inside a submodule" \
  || bad "detect did not look inside the submodule"

echo "== the commit convention follows git.require_refs_trailer"
# The default is on: the payload, the managed block and the gate contract must
# all ask for a trailer.
grep -q 'Every code commit carries a `Refs:' CLAUDE.md \
  && ok "the managed block states the trailer rule when it is on" \
  || bad "the managed block lost the trailer rule"
python3 .claude/scripts/agile.py gates 3 | grep -q 'Commits .*Refs:' \
  && ok "gate 3 hands over the trailer shape" || bad "gate 3 did not name the trailer"

# Turn it off and the same three places must flip - no hand-editing, and
# `upgrade` must not put the trailer back.
TRAILER="$WORK/../forge-smoke-trailer-$$"
rm -rf "$TRAILER"; mkdir -p "$TRAILER/apps/web"
git -C "$TRAILER" init -q
echo '{"name":"w","scripts":{"test":"jest"}}' > "$TRAILER/apps/web/package.json"
"$FORGE/bin/forge" init "$TRAILER" --auto --name NoTrailer >/dev/null 2>&1
python3 - "$TRAILER/forge.json" <<'EOF'
import json, sys
p = sys.argv[1]
c = json.load(open(p))
c.setdefault("git", {})["require_refs_trailer"] = False
json.dump(c, open(p, "w"), indent=2)
EOF
"$FORGE/bin/forge" upgrade "$TRAILER" >/dev/null 2>&1
if grep -q 'Every code commit carries a `Refs:' "$TRAILER/CLAUDE.md"
then bad "upgrade put the Refs rule back into a project that turned it off"
else ok "the managed block drops the trailer rule when it is off"; fi
grep -q 'Every commit message is one line' "$TRAILER/CLAUDE.md" \
  && ok "the managed block states the one-line rule instead" \
  || bad "the managed block states no commit rule at all"
if ( cd "$TRAILER" && python3 .claude/scripts/agile.py gates 3 | grep -q 'Commits .*Refs:' )
then bad "gate 3 still demands a trailer the project turned off"
else ok "gate 3 drops the trailer from the contract too"; fi
( cd "$TRAILER" && python3 .claude/scripts/agile.py gates 3 | grep -q 'Commits .*one line' ) \
  && ok "gate 3 hands over the one-line shape" || bad "gate 3 named no commit shape"
if grep -rq 'Refs: {id}' "$TRAILER/.claude/scripts/agile.py"
then bad "the gate table still hard-codes a trailer"
else ok "the payload names no commit convention of its own"; fi
rm -rf "$TRAILER"

echo "== the siblings layout: a hub with code repositories beside it"
SIB="$WORK/../forge-smoke-sib-$$"
rm -rf "$SIB"; mkdir -p "$SIB/hub" "$SIB/mealplan-backend" "$SIB/mealplan-web"
git -C "$SIB/hub" init -q
"$FORGE/bin/forge" init "$SIB/hub" --preset siblings --name MealPlan >/dev/null 2>&1
[ -f "$SIB/hub/forge.json" ] \
  && ok "--preset siblings writes a hub forge.json" || bad "the siblings preset wrote nothing"
want 0 "doctor accepts a hub whose siblings are all present" \
  -- python3 "$SIB/hub/.claude/scripts/forge.py" doctor --root "$SIB/hub"

# The two failures a hub shape makes possible, and that doctor was blind to.
mv "$SIB/mealplan-web" "$SIB/web-moved"
OUT="$(python3 "$SIB/hub/.claude/scripts/forge.py" doctor --root "$SIB/hub" 2>&1)"
printf '%s' "$OUT" | grep -q "does not exist" \
  && ok "doctor names a declared repository that is not there" \
  || bad "doctor ignored a missing sibling"
mv "$SIB/web-moved" "$SIB/mealplan-web"

echo '{}' > "$SIB/mealplan-backend/forge.json"
OUT="$(python3 "$SIB/hub/.claude/scripts/forge.py" doctor --root "$SIB/hub" 2>&1)"
printf '%s' "$OUT" | grep -q "has its own forge.json" \
  && ok "doctor catches a code repository that would hijack the harness" \
  || bad "doctor allowed a second forge.json in a sibling"
rm "$SIB/mealplan-backend/forge.json"

# A sibling has no forge.json, so the hub's scripts must resolve to the hub from
# inside it - that is the whole mechanism the layout rests on.
OUT="$(cd "$SIB/mealplan-backend" && CLAUDE_PROJECT_DIR="$PWD" \
       python3 "$SIB/hub/.claude/scripts/forge.py" scopes 2>&1)"
printf '%s' "$OUT" | grep -q "backend" \
  && ok "a sibling with no forge.json reaches the hub's board" \
  || bad "the hub's scripts did not resolve to the hub from a sibling"
rm -rf "$SIB"

echo "== attribution"
grep -q "github.com/vstlmkh/forge" docs/agile/INDEX.md \
  && ok "the generated board carries the forge line" || bad "the board is unsigned"
grep -q "github.com/vstlmkh/forge" docs/knowledge/INDEX.md \
  && ok "the generated knowledge index carries it too" || bad "the knowledge index is unsigned"
grep -q "github.com/vstlmkh/forge" CLAUDE.md \
  && ok "the managed CLAUDE.md block carries it" || bad "the CLAUDE.md block is unsigned"
grep -q "github.com/vstlmkh/forge" .claude/agents/api-engineer.md \
  && ok "a rendered agent says what generated it" || bad "the rendered agent is unsigned"
for f in docs/agile/tasks/TASK-0001-first-task.md docs/agile/SCHEMA.md; do
  grep -q "github.com/vstlmkh/forge" "$f" && bad "forge signed $f, which it does not generate"
done
ok "nothing forge did not generate was signed"

OFF="$WORK/../forge-smoke-noattr-$$"
rm -rf "$OFF"; mkdir -p "$OFF/apps/web"
git -C "$OFF" init -q
echo '{"name":"w","scripts":{"test":"jest"}}' > "$OFF/apps/web/package.json"
"$FORGE/bin/forge" init "$OFF" --auto --name NoAttr --no-attribution >/dev/null 2>&1
( cd "$OFF" && python3 .claude/scripts/agile.py index >/dev/null 2>&1
  python3 .claude/scripts/kb.py index >/dev/null 2>&1 )
if grep -rq "github.com/vstlmkh/forge" "$OFF/docs" "$OFF/CLAUDE.md" "$OFF/.claude/agents" 2>/dev/null
then bad "--no-attribution left a mark behind"
else ok "--no-attribution removes every instance"; fi
rm -rf "$OFF"

echo "== installer"
INST="$WORK/../forge-smoke-install-$$"
rm -rf "$INST"
FORGE_REPO="$FORGE" FORGE_HOME="$INST/.forge" FORGE_BIN="$INST/bin" \
  sh "$FORGE/install.sh" >/dev/null 2>&1
[ -L "$INST/bin/forge" ] && ok "installer links a shim onto the bin dir" \
  || bad "installer did not create the shim"
# the installer clones a ref, so its version legitimately differs from an
# edited working tree - assert that the shim runs, not that it matches
case "$("$INST/bin/forge" version 2>/dev/null)" in
  [0-9]*.[0-9]*.[0-9]*) ok "the shim runs, and finds template/ through the symlink" ;;
  *) bad "the shim could not run" ;;
esac
FORGE_REPO="$FORGE" FORGE_HOME="$INST/.forge" FORGE_BIN="$INST/bin" \
  sh "$FORGE/install.sh" >/dev/null 2>&1 \
  && ok "re-running the installer updates in place" || bad "the installer is not re-runnable"
rm -rf "$FIX" "$SUB" "$INST"

echo "== npm packaging"
PKG_VERSION="$(node -p "require('$FORGE/package.json').version" 2>/dev/null || true)"
if [ -n "$PKG_VERSION" ]; then
  [ "$PKG_VERSION" = "$("$FORGE/bin/forge" version)" ] \
    && ok "package.json and the CLI agree on the version" \
    || bad "package.json says $PKG_VERSION, the CLI says $("$FORGE/bin/forge" version)"
else
  skip "version sync (node is not installed)"
fi

if [ -n "${npm_lifecycle_event:-}" ]; then
  # we are already inside `npm publish`/`npm test`; packing again from here
  # re-enters npm in the same directory and fails on its own lock
  skip "npm packaging (already running inside npm $npm_lifecycle_event)"
elif command -v npm >/dev/null 2>&1 && command -v node >/dev/null 2>&1; then
  NPM="$WORK/../forge-smoke-npm-$$"
  rm -rf "$NPM"; mkdir -p "$NPM/proj/apps/web"
  TGZ="$(cd "$FORGE" && npm pack --silent --pack-destination "$NPM" 2>/dev/null | tail -1)"
  if [ -n "$TGZ" ] && npm install --silent --prefix "$NPM/install" "$NPM/$TGZ" >/dev/null 2>&1; then
    SHIM="$NPM/install/node_modules/.bin/forge"
    [ -x "$SHIM" ] && ok "npm installs a forge shim" || bad "npm did not install the shim"
    [ "$("$SHIM" version 2>/dev/null)" = "$PKG_VERSION" ] \
      && ok "the npm shim runs the Python CLI" || bad "the npm shim did not run"
    git -C "$NPM/proj" init -q
    echo '{"name":"w","scripts":{"test":"jest"}}' > "$NPM/proj/apps/web/package.json"
    ( cd "$NPM/proj" && "$SHIM" init . --auto --name NpmTest >/dev/null 2>&1 \
      && python3 .claude/scripts/forge.py doctor >/dev/null 2>&1 ) \
      && ok "a project installed from the npm package passes doctor" \
      || bad "the packaged harness did not install cleanly"
    "$SHIM" self-update 2>&1 | grep -q "npm" \
      && ok "self-update tells an npm install to use npm" \
      || bad "self-update tried to git-pull an npm install"
  else
    bad "npm pack/install failed"
  fi
  rm -rf "$NPM"
else
  skip "npm packaging (node or npm is not installed)"
fi

echo
echo "passed $PASS, failed $FAIL   (workdir: $WORK)"
[ "$FAIL" = 0 ]
