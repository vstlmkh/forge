# forge

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/banner-dark.svg">
  <img alt="forge — the cycle a ticket goes through, and the three records behind it" src="assets/banner-light.svg">
</picture>

[![npm](https://img.shields.io/npm/v/@vstlmkh/forge?logo=npm&color=cb3837)](https://www.npmjs.com/package/@vstlmkh/forge)
[![downloads](https://img.shields.io/npm/dm/@vstlmkh/forge?color=cb3837)](https://www.npmjs.com/package/@vstlmkh/forge)
[![license](https://img.shields.io/npm/l/@vstlmkh/forge?color=blue)](LICENSE)
[![python](https://img.shields.io/badge/python-3.9%2B-3776AB?logo=python&logoColor=white)](https://www.python.org/)
[![node](https://img.shields.io/node/v/@vstlmkh/forge?logo=node.js&logoColor=white&color=339933&label=node)](https://nodejs.org/)
[![dependencies](https://img.shields.io/badge/dependencies-none-2ea44f)](package.json)
[![unpacked size](https://img.shields.io/npm/unpacked-size/@vstlmkh/forge?color=555)](https://www.npmjs.com/package/@vstlmkh/forge?activeTab=code)

A reusable agent harness for software projects: a six-gate, specification-first
development cycle, a Markdown tracker, a typed knowledge base, agents that
accumulate the rules each project teaches them, and the hooks that keep all of
it honest — installable into any repository in one command.

## Install

```bash
npx @vstlmkh/forge init --auto      # no install at all
npm install -g @vstlmkh/forge       # or keep `forge` on your PATH
```

The npm package is a shim: the CLI itself is Python 3.9+ with no dependencies,
exactly like the harness it installs. Node 16+ is only there to carry it.

Prefer no npm in the loop? The shell installer puts one git checkout in
`~/.forge` and one `forge` shim in `~/.local/bin`:

```bash
gh api repos/vstlmkh/forge/contents/install.sh -H "Accept: application/vnd.github.raw" | sh
```

or, if you would rather clone first:

```bash
git clone https://github.com/vstlmkh/forge.git ~/.forge && ~/.forge/install.sh
```

The repository is **private**, which rules out the usual
`curl … raw.githubusercontent.com/… | sh`: raw URLs do not see your git
credentials and answer 404. `gh api` authenticates over the API, and a plain
`git clone` over https works through whatever credential helper already holds
your token. Once the repository is public, the short form works too:

```bash
curl -fsSL https://raw.githubusercontent.com/vstlmkh/forge/master/install.sh | sh
```

Re-run the installer any time to update, or run `forge self-update` — which
knows whether it is looking at a git checkout or an npm install and says the
right thing for each. `FORGE_HOME`, `FORGE_BIN`, `FORGE_REF` and `FORGE_REPO`
override where it lands, which ref it tracks and where it clones from.

**On a machine with several GitHub accounts**, `gh repo clone` and
`git@github.com:…` both fail with *Repository not found*: they use the default
ssh key, which belongs to another account. The installer handles it — it tries
https, then `git@github.com`, then every `Host` alias in `~/.ssh/config` whose
`HostName` is `github.com`, and tells you which one worked. Nothing ever waits
on a credential prompt, so piping it into `sh` cannot hang.

## Use it in a project

```bash
cd /path/to/your/project
forge detect        # what forge thinks this repository is made of
forge init --auto   # install the harness from exactly that, asking nothing
```

Every command works through `npx @vstlmkh/forge …` just as well, if you would
rather not install anything.

### Choose the agent runtime

Claude Code remains the default. Select Kimi Code CLI, Hermes Agent or
Antigravity at install time:

```bash
forge init --auto                         # Claude Code: .claude/, CLAUDE.md
forge init --auto --runtime kimi          # Kimi Code CLI: .kimi-code/, AGENTS.md
forge init --auto --runtime hermes        # Hermes Agent: .hermes/, AGENTS.md
forge init --auto --runtime antigravity   # Antigravity: .agents/, AGENTS.md
```

The choice is recorded as `runtime` in `forge.json` and is honoured by `agents`,
`upgrade` and `doctor`. All runtimes share the same Python scripts under
`.claude/scripts/`; that path is an implementation detail kept stable so the
installed harness and existing configurations do not need two script locations.

Kimi discovers the role agents in `.kimi-code/agents/` and operating skills in
`.kimi-code/skills/`. Forge commands become manual Kimi skills: `/agile:work`
becomes `/skill:forge-agile-work`, `/kb:consult` becomes
`/skill:forge-kb-consult`, and `/forge:doctor` becomes `/skill:forge-doctor`.

Hermes discovers the operating skills in `.hermes/skills/` and the role briefs
in `.hermes/agents/`, and the managed block lands in `AGENTS.md`. Forge
commands become repo-local Hermes skills — `/agile:work` becomes
`forge-agile-work`, loaded by name — and a gate is dispatched with
`delegate_task`: the `handoff` payload as the goal, the agent's brief as the
context. Repo-local skills load only after `hermes skills trust` has been run
once in the clone; the `AGENTS.md` block says so.

Antigravity discovers custom subagents in `.agents/agents/`, workspace skills
in `.agents/skills/` and project-level lifecycle hooks in `.agents/hooks.json`,
with the managed block in `AGENTS.md`. Forge commands become workspace skills
automatically exposed as slash commands — `/agile:work` becomes
`/forge-agile-work`, `/kb:consult` becomes `/forge-kb-consult`, and
`/forge:doctor` becomes `/forge-doctor` — and a gate is dispatched via
`invoke_subagent` with `TypeName` set to the gate's agent. All six hooks
(`PreToolUse`, `PostToolUse`, `PreInvocation` and `Stop`) are wired into
`.agents/hooks.json` under the `"forge"` hook group.

Kimi Code CLI and Hermes both lack project-level write hooks, so neither
install writes `.claude/settings.json` or changes any global configuration.
Ask for ticket consent as instructed by `AGENTS.md`, run the `lint` and
`index` commands explicitly, and use `doctor` as the integrity check.
The six gates, handoff payloads and validators are the same in all four
runtimes.

`detect` reads `.gitmodules`, then looks for `package.json`, `pyproject.toml`,
`composer.json`, `go.mod`, `Cargo.toml` and `pubspec.yaml` — including one level
inside a submodule, where deployment repositories usually keep the application.
Out of that come the repositories, the scopes, a stack label and the real test,
lint, type and build commands the project already has. It guesses that those
commands work; `forge doctor` and you decide whether they do.

`forge init` without `--auto` asks instead — it still opens with what it
detected, so the usual answer is "yes, that's right".

Either way it writes `forge.json`, copies the harness into `.claude/`, scaffolds
`docs/agile/`, `docs/knowledge/` and `docs/lessons/`, renders one engineer agent per scope, and
adds a managed block to your `CLAUDE.md`. Nothing else in the project is
touched.

## What you get

| Piece | What it is |
|---|---|
| `docs/agile/` | backlog, task tracker and bug tracker as Markdown with YAML frontmatter; `INDEX.md` is generated |
| `docs/knowledge/` | eight-type knowledge base — business rules, incidents, decisions, contracts — with a generated coverage index |
| `docs/lessons/` | what the gates taught: one imperative line per rule, handed to the agent it binds, capped and ranked |
| `.claude/agents/` | `pm`, `qa`, and one engineer per code scope |
| `.claude/skills/` | the operating rules: artifacts, grooming, git, Definition of Done, knowledge, lessons |
| `.claude/commands/` | `/agile:*`, `/kb:*`, `/lessons:*`, `/forge:doctor` |
| `.claude/scripts/` | `agile.py`, `kb.py`, `lessons.py`, `forge.py` and five hooks — stdlib-only Python 3, no dependencies |
| `forge.json` | **the only project-specific file**: runtime, repositories, scopes, owning agents, and the Definition-of-Done matrix |

For `--runtime kimi`, the `.claude/agents/`, `.claude/skills/` and
`.claude/commands/` rows live under `.kimi-code/` instead, with commands exposed
as skills. For `--runtime hermes` they live under `.hermes/`, with commands
exposed as skills and agents as delegation briefs. For `--runtime antigravity`
they live under `.agents/`, with commands exposed as `/<skill-name>` skills,
custom subagents in `.agents/agents/` and lifecycle hooks in
`.agents/hooks.json`. Scripts and all four records keep the paths above.

## The cycle it enforces

Four properties are load-bearing, and all four are checked by a script rather
than trusted:

- **Test-first.** `qa` writes a failing test per acceptance criterion and proves
  it red *before* an engineer starts. There is no `todo -> in_progress`.
- **The tests are not the implementer's.** At the review gate `qa` diffs the test
  files against its own red commit; a loosened matcher or a deleted assertion is
  a rejection.
- **Nobody closes their own work.** An engineer stops at `review`, `qa` moves it
  to `verify`, and only the top-level session sets `done`.
- **A gap is named, not hidden.** `SKIPPED`, `NO-TEST`, `NO-DOCS` and
  `NO-LESSON` are the four waivers; each one must name what it falls back on,
  and `lint` refuses a ticket that reaches review having recorded neither a note
  nor a reason.
- **A bounced gate teaches something.** A ticket that goes backwards owes a
  rule, filed by whoever took that edge, at the moment they take it. Every agent
  is handed its scope's rules — one line each, capped at a dozen, ranked by how
  often they have mattered — at the start of every gate, and a rule nobody has
  needed in six months is reported as the context cost it has become.

## Everything project-specific lives in `forge.json`

```jsonc
{
  "repos":  { "backend": { "path": "backend", "branch": "master", "submodule": true } },
  "scopes": { "backend": { "repo": "backend", "agent": "backend-engineer",
                           "kb_scope": "backend", "stack": "Laravel 11",
                           "workdir": "backend/app" } },
  "checks": { "backend": [ { "id": "tests", "command": "composer test",
                             "cwd": "backend/app", "available": true } ] }
}
```

The scripts, skills, agents and commands read it; none of them hardcode a scope,
a branch or a command. That is what makes the same harness fit all three shapes
forge knows — a one-repository service (`--preset monorepo`), a super-repo with
submodules (`--preset submodules`), and a hub repository holding the tracker for
code repositories cloned beside it (`--preset siblings`) — and what lets the
Definition-of-Done matrix tighten itself: when a bootstrap ticket makes `mypy` real, flipping
`"available": false` to `true` is part of that ticket's acceptance criteria.

```bash
python3 .claude/scripts/forge.py scopes        # who implements what, and where
python3 .claude/scripts/forge.py checks api    # the matrix qa is bound by
python3 .claude/scripts/forge.py doctor        # does the config match the repo?
```

## Commands in a project that has the harness

```
/agile:board            what is going on
/agile:groom <request>  turn a request into tickets
/agile:next             what to work on
/agile:work <ID>        the six gates: spec → tests → implement → validate → document → board
/agile:close <ID>       merge, record the sha, close
/agile:bug <symptom>    file and triage a defect

/kb:consult <subject>   what do we already know?
/kb:new <finding>       file it, correctly typed and cross-linked
/kb:audit               gaps, misfilings, staleness, broken links
/forge:doctor           does the harness still match the repository?
```

## CLI

```
forge detect [TARGET]    print the shape forge infers, and change nothing
forge init [TARGET]      install — interactively, or --auto, or --preset NAME
forge agents [TARGET]    re-render the per-scope engineer agents from forge.json
forge upgrade [TARGET]   refresh scripts, skills, commands and specs in place
forge doctor [TARGET]    run the installed harness's self-check
forge self-update        pull the newest forge into ~/.forge
forge where              print where forge is installed
```

`upgrade` never touches `forge.json` except to record a policy a new gate needs,
leaves the per-scope engineer agents alone (pass `--agents` to re-render those
too), and rewrites only the `<!-- forge:begin -->` block in `CLAUDE.md`. Running
it twice leaves a zero diff.

## Repository layout

```
forge/
├── install.sh             clones into ~/.forge and links the shim; re-run to update
├── package.json           the npm package: @vstlmkh/forge
├── bin/forge              the CLI: detect, init, agents, upgrade, doctor
├── bin/forge.js           the npm shim that runs it
├── assets/logo.py         the mark -> logo-{light,dark}.svg, favicon.svg
├── assets/banner.py       regenerates the banners; imports the mark
├── template/              the payload that gets copied into a project
│   ├── .claude/           agents, skills, commands, scripts, settings
│   ├── docs/              the tracker, knowledge-base and lessons specifications
│   ├── CLAUDE.harness.md.tmpl
│   └── forge.example.*.json
├── docs/                  how the harness works and how to extend it
├── tests/smoke.sh         installs into a throwaway repo and proves every gate fires
├── CONTRIBUTING.md        how to file an issue and how to change forge itself
└── LICENSE                MIT
```

## Requirements

Python 3.9+ and git — plus Node 16+ only if you install through npm, which uses
it for nothing but the shim. No third-party packages, at install time or
afterwards —
the hooks run on every turn, so the harness refuses to own a dependency tree.
Updating forge never touches a project: a project picks up a new version when
you run `forge upgrade` in it.

## Tests

```bash
tests/smoke.sh
```

Installs into a temporary repository, files a ticket and a note through the
scripts, and asserts that each gate fires: the spec gate, the docs gate, the
lessons gate, the knowledge-base naming guard, the generated-index guard, the
byte-stability of all three indexes, and the one-working-tree rule.

## Attribution

forge signs the files it generates — the three `INDEX.md` boards, the managed
`CLAUDE.md` block, the rendered engineer agents — with one line and a link:

```markdown
_Kept by [forge](https://github.com/vstlmkh/forge)._
```

It signs nothing else. Not a commit, not a pull request, not a ticket, not a
knowledge-base note, not a file anyone on the project wrote. The line is plain
visible text, because the only honest mark to leave in somebody else's
repository is one they can read and delete — and a hidden one in a client
codebase is a liability for whoever installed it.

Turn it off entirely with `forge init --no-attribution`, or later:

```jsonc
{ "attribution": false }     // in forge.json; regenerate and every instance is gone
```

```bash
python3 .claude/scripts/forge.py credit   # what this project signs with, if anything
```

## Contributing

Issues and pull requests are welcome —
[CONTRIBUTING.md](CONTRIBUTING.md) is the whole of it. The short version:

- **a bug** is `forge where`, `forge version`, `forge detect .` and the shortest
  reproduction that still fails — in a throwaway repository, never a paste of a
  private one;
- **a stack forge does not recognise** is the cheapest contribution there is:
  one `_<lang>_checks()` function and one `MANIFESTS` entry in `bin/forge`,
  plus an assertion in `tests/smoke.sh`;
- **a new rule** has to name the failure it prevents, because every rule under
  `template/` is one an agent obeys in somebody else's repository forever;
- **nothing in `template/` may name a project, a stack, a branch, a scope or a
  command** — that is what keeps the payload identical everywhere and
  `forge upgrade` safe;
- **`tests/smoke.sh` has to pass**, and new behaviour needs a new assertion in
  it. A gate nobody tests is a gate that silently stops firing.

Before asking for a feature, check whether it is already a
[`forge.json` edit](docs/customizing.md) — most of them are. If it genuinely
cannot be expressed there, that is the feature request worth filing.

Security issues go to <vladislav.stelmakh02@gmail.com>, not to the tracker.

## License

MIT — see [LICENSE](LICENSE).

That covers everything under `template/` too, so the harness a project installs
carries the same terms. Installed files get no licence header: they land in
someone else's repository, and a per-file banner there would be noise.
