# Customizing a project's harness

Everything below is an edit to `forge.json` in the project, not to the harness.
After any of them, run:

```bash
python3 .claude/scripts/forge.py doctor
```

## Add a scope

```jsonc
"scopes": {
  "mobile": {
    "repo": "mobile",              // a key of `repos`, or null for a non-code scope
    "agent": "mobile-engineer",
    "kb_scope": "mobile",
    "stack": "Flutter 3, Dart",
    "workdir": "apps/mobile",
    "notes": "Golden tests regenerate with --update-goldens; never commit a stale golden."
  }
},
"checks": { "mobile": [ { "id": "tests", "title": "Tests",
                          "command": "flutter test", "cwd": "apps/mobile",
                          "available": true } ] },
"kb": { "scopes": ["api", "web", "mobile", "shared"] }
```

Then render the agent:

```bash
forge agents .            # writes .claude/agents/mobile-engineer.md
```

`doctor` will tell you if you forgot the agent file, the checks or the
knowledge-base scope.

## Make a check available

A check that does not exist yet still belongs in the matrix:

```jsonc
{ "id": "types", "title": "Types", "command": "mypy .", "cwd": "services/api",
  "available": false, "blocked_by": "TASK-0003", "note": "mypy is not configured yet" }
```

`qa` reports it as `SKIPPED (… — see TASK-0003)` rather than silently omitting
it. When TASK-0003 lands, flipping `"available"` to `true` is one of that
ticket's own acceptance criteria — the gate tightens itself as the tooling
arrives.

## Switch off a policy

```jsonc
"policy": {
  "spec_first": true,          // the cycle's speccing stage, and gate 1
  "test_first": true,          // the cycle's writing_tests stage
  "require_docs": true,        // the docs:/NO-DOCS gate at review
  "require_lessons": true,     // the lessons:/NO-LESSON gate at verify
  "lesson_budget": 12,         // rules handed to one agent at the top of a gate
  "lesson_stale_days": 180,    // when lint asks for a rule to be confirmed or retired
  "stale_claim_hours": 24,     // when lint warns about an abandoned claim
  "ticket_consent": "ask",     // "off" lets an agent open a ticket unprompted
  "models": {                  // the tier each rendered agent runs on
    "pm": "opus", "qa": "sonnet", "qa_spec": "opus", "engineer": "sonnet"
  }
},
"git": { "pull_requests": false }   // for a project that merges locally
```

`require_docs: false` turns the knowledge-base gate into a convention instead of
a check. Think twice: it is the gate that stops a codebase relearning the same
rule every quarter.

`require_lessons: false` does the same to the lessons gate. `lesson_budget` is
the one number to tune rather than switch off: it is how many one-line rules
reach a single agent at the top of a gate, and raising it past a dozen or so
stops being free — everything handed over is context the agent does not spend on
the ticket, and a hand-off nobody finishes reading enforces nothing. If a scope
is permanently over budget, `/lessons:retro` is the answer, not a bigger number.

`spec_first: false` lets a ticket reach `writing_tests` with no agreed brief,
and restores the old `todo -> writing_tests` edge. **It exists for one
situation**: `forge upgrade` sets it on a project that has tickets in flight, so
that the new invariants arrive as warnings rather than turning a healthy board
red mid-ticket. `agile.py lint` names the tickets that would fail and
`forge doctor` keeps asking; turn it on once the board has drained.

`ticket_consent: "off"` removes the prompt an operator gets before a *new*
ticket is written under `backlog/`, `tasks/` or `bugs/` — the one that carries
the ID, the scope and the title. The default asks, because an agent opens
tickets far more readily than a person does: a `qa` run that trips over an
unrelated defect, a `pm` that splits one request into six tasks, an engineer
that spots a follow-up. Each is defensible on its own and collectively they turn
the board from the set of things the project decided to do into the set of
things an agent noticed. Turn it off for an unattended project, where nobody is
there to answer and the prompt would simply stall the run. Editing an existing
ticket is never prompted.

`models` chooses the tier each rendered agent runs on, and takes effect on
`forge agents --force`. Claude Code uses `opus`, `sonnet` or `haiku`;
Antigravity honours `inherit`, `flash`, `flash_lite` or `pro` and omits Claude
tier names so subagents default to `inherit`. Kimi Code CLI and Hermes ignore
this mapping; select their model with the runtime's own `--model` flag or
`/model` command. Gate 1 is the only gate that is pure judgement — there
is nothing to run, and a plausible-sounding brief looks exactly like a correct
one — which is why `qa_spec` defaults to the strongest tier while the gates that
check things do not.

## Two repositories, or twenty

`repos` is a map of working trees, and forge knows three shapes. Scopes that
share a repository share its working tree, and `lint` will not let two of them
be in flight at once — that is a property of git checkouts, not a policy you can
configure away.

| Shape | `repos` | Start from |
|---|---|---|
| **Monorepo** | one entry, `"path": "."` | `--preset monorepo` |
| **Super-repo** | itself plus one entry per submodule, each `"submodule": true` | `--preset submodules` |
| **Hub** | itself (`"path": "."`, `"role": "harness"`) plus one entry per code repository cloned beside it, each `"path": "../name"` and `"submodule": false` | `--preset siblings` |

The hub shape puts the tracker, the knowledge base and the lessons in their own
repository and leaves every code repository to develop independently. Two rules
make it work:

- **Only the hub has a `forge.json`.** forge resolves its root from `--root`,
  then `$CLAUDE_PROJECT_DIR`, then the location of the script being run, each
  walking upward. With no local config the first two find nothing and the third
  lands in the hub, which is how a code repository reaches the board at all:

  ```bash
  python3 ../hub/.claude/scripts/agile.py show TASK-0231
  ```

  A second `forge.json` in a code repository captures every command run inside
  it and quietly keeps a second board. `forge doctor` now fails on this, and on
  a declared repository that is not where `path` says it is.

- **The guard hooks only fire where the hub is the project root.** Run the gates
  from the hub with the code repository attached
  (`cd hub && claude --add-dir ../backend`); a session rooted in the code
  repository can read the board but nothing protects it from a bad write.

## Move the tracker or the knowledge base

```jsonc
"paths": { "tracker": "docs/tracker", "kb": "docs/brain" }
```

Everything follows: the scripts, the hooks, the guards and the generated
indexes. Prose in the specs still says `docs/agile` in places — the scripts are
the authority.

## Disown a competing knowledge directory

If an org-wide plugin or another tool wants to write notes under a different
convention into the same repository, name its directory:

```jsonc
"kb": { "forbidden_dirs": ["docs/wiki"] }
```

A `PreToolUse` hook then denies every write there and explains which convention
this project actually uses. Two conventions over one kind of content is how a
knowledge base dies.

## Turn the attribution off

```jsonc
"attribution": false
```

forge puts one line with a link into the files it generates — both `INDEX.md`
boards, the managed `CLAUDE.md` block, the rendered agents. Setting this to
`false` and regenerating removes every instance; `forge.py credit` tells you
what the project currently signs with. Nothing forge did not write is ever
touched, so no ticket, note or commit carries it either way.

## Change what the agents are called

`agent` on a scope names the subagent file. Rename it, re-run `forge agents .`,
delete the old file, and update any ticket whose `assignee` still carries the
old name — `lint` will list them.
