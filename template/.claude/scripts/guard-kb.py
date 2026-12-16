#!/usr/bin/env python3
"""PreToolUse guard: the knowledge-base convention, enforced at write time.

Four rules, all cheap to check and expensive to discover later:

1. A file written under the knowledge base must sit at
   <kb>/<scope>/<type>/{<type>} <description> - <yyyy-mm-dd>.md, with a legal
   scope and type. A misfiled or misnamed note is invisible to `kb.py find`,
   which is the whole reason the knowledge base exists.
2. A *new* ticket under <tracker>/{tasks,bugs}/ must carry the `docs:` and
   `spec:` fields. `docs:` records what the knowledge base was consulted for at
   grooming; `spec:` is where the agreed brief will live. Requiring both at
   creation is what makes the consult and the grilling happen at all.
4. A file under <tracker>/specs/ must be named after an existing ticket.
   Writing one by hand produces a spec with the section headings subtly wrong,
   which the validator then shouts about mid-task; `agile.py spec new <ID>`
   gets them right.
3. Nothing may be written under a knowledge-base path this project has
   explicitly disowned (forge.json `kb.forbidden_dirs`) - typically a competing
   convention installed by an org-wide plugin. Two conventions over one kind of
   content is the failure this denial prevents.

The vocabulary is imported from kb.py, so there is exactly one definition of
it. Any failure here allows the write - a guard that breaks the session is
worse than a guard that misses one file, and `kb.py lint` is the backstop.

Exit codes: 0 allow, 2 deny (stderr is fed back to the model).
"""

import json
import os
import re
import sys

sys.dont_write_bytecode = True   # never leave __pycache__ in the repo
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))


def is_antigravity(payload: dict) -> bool:
    return "hookEventName" in payload or "toolCall" in payload


def targets(payload) -> list[str]:
    tool_input = payload.get("tool_input") or {}
    ag_args = (payload.get("toolCall") or {}).get("args") or {}
    out = [
        tool_input.get("file_path"),
        tool_input.get("notebook_path"),
        tool_input.get("path"),
        ag_args.get("Path"),
    ]
    for edit in tool_input.get("edits") or []:
        if isinstance(edit, dict):
            out.append(edit.get("file_path"))
    return [t for t in out if isinstance(t, str) and t]


def check_note(cfg, path: str) -> str | None:
    import kb

    kb_rel = cfg.kb_rel
    norm = os.path.normpath(path).replace("\\", "/")
    after = norm.split(kb_rel + "/", 1)[1]
    parts = after.split("/")
    scopes = cfg.kb_scopes
    locked = cfg.kb_locked_types

    if len(parts) == 1:
        if parts[0] in ("README.md", "INDEX.md"):
            return None
        return (
            f"{kb_rel}/{parts[0]} sits at the root of the knowledge base. A note lives at "
            f"{kb_rel}/<scope>/<type>/, and only README.md and INDEX.md belong at the root."
        )
    if len(parts) != 3 or not parts[2].endswith(".md"):
        return (
            f"'{after}' is not {kb_rel}/<scope>/<type>/<file>.md. "
            "Create notes with `python3 .claude/scripts/kb.py new <type> <scope> \"<description>\"`."
        )

    scope, ntype, name = parts
    if scope not in scopes:
        return f"'{scope}' is not a knowledge-base scope. Expected one of {scopes}."
    if ntype not in kb.TYPES:
        return (f"'{ntype}' is not a knowledge-base type. Expected one of {sorted(kb.TYPES)} - "
                f"see {kb_rel}/README.md for what each one is for.")
    if ntype in locked and scope not in locked[ntype]:
        return f"type '{ntype}' may only live in {sorted(locked[ntype])}."

    base = name[:-3]
    m = kb.NAME_RE.match(base)
    if not m:
        return (f"'{name}' must be '{{{ntype}}} <description> - <yyyy-mm-dd>.md' - the braces "
                "around the type are literal, the date follows a ' - ' separator, and the "
                "description is lowercase words. Create notes with "
                f"`python3 .claude/scripts/kb.py new {ntype} {scope} \"<description>\"`.")
    if m.group("type") != ntype:
        return f"'{{{m.group('type')}}}' contradicts the folder '{ntype}'."
    if len(name) > kb.MAX_BASENAME:
        return f"'{name}' is {len(name)} chars; the limit is {kb.MAX_BASENAME}. Shorten it."
    return None


def check_new_ticket(cfg, payload, path: str) -> str | None:
    """Only fires on creating a ticket - an existing one is agile.py's business."""
    full = path if os.path.isabs(path) else os.path.join(cfg.root, os.path.normpath(path))
    if os.path.exists(full):
        return None
    if is_antigravity(payload):
        content = ((payload.get("toolCall") or {}).get("args") or {}).get("Content")
    else:
        content = (payload.get("tool_input") or {}).get("content")
    if not isinstance(content, str):
        return None
    if not re.search(r"^spec:", content, re.MULTILINE):
        return (
            "This ticket has no `spec:` field. Every task and bug is specified before it "
            "is tested: qa grills the request into a numbered brief at gate 1 and writes "
            "it to <tracker>/specs/<ID>.md.\n"
            "Add, in the frontmatter after `blocked_by:`:\n"
            "  spec: null              # qa fills this in at gate 1\n"
            "  spec_waiver: null       # or NO-SPEC (<reason>) for a ticket too small to grill\n"
            "See docs/agile/SCHEMA.md §10, and `python3 .claude/scripts/agile.py gates 1`."
        )
    if re.search(r"^docs:", content, re.MULTILINE):
        return None
    return (
        "This ticket has no `docs:` field. Before writing a ticket, consult the knowledge base "
        "and record what you read:\n"
        "  python3 .claude/scripts/kb.py find <keyword> [...]\n"
        "  python3 .claude/scripts/kb.py index      # the coverage map\n"
        "Then add, in the frontmatter after `blocked_by:`:\n"
        "  docs:\n"
        "    - <scope>/<type>/<note>.md      # the notes an engineer must read first\n"
        "  docs_waiver: null                 # or NO-DOCS (<reason>) with docs: []\n"
        "A ticket groomed without reading the knowledge base repeats work it already records."
    )


def check_spec(cfg, path: str) -> str | None:
    """A spec is named after the ticket it specifies, and is scaffolded by the
    script. A hand-made one is how an orphan spec gets created."""
    name = os.path.basename(path)
    if not name.endswith(".md"):
        return None
    ident = name[:-3]
    if not re.match(r"^(TASK|BUG)-\d{4}$", ident):
        return (
            f"'{name}' is not a spec filename. A spec is named after the ticket it "
            "specifies - <TASK|BUG>-NNNN.md - and is created by the script, which "
            "gets the frontmatter and the five required sections right:\n"
            "  python3 .claude/scripts/agile.py spec new <TICKET-ID>\n"
            "See docs/agile/SCHEMA.md §10."
        )
    tracker = cfg.tracker_dir()
    for sub in ("tasks", "bugs"):
        d = os.path.join(tracker, sub)
        if os.path.isdir(d) and any(n.startswith(ident + "-") for n in os.listdir(d)):
            return None
    return (
        f"There is no ticket {ident}, so a spec for it would be an orphan - and "
        "`agile.py lint` reports those as errors. Create the ticket first, then:\n"
        "  python3 .claude/scripts/agile.py spec new " + ident
    )


def forbidden_message(cfg, where: str) -> str:
    return (
        f"{where} is not this project's knowledge base and must not be created. "
        "That path belongs to a different convention over the same content and is "
        "disowned here in forge.json (`kb.forbidden_dirs`). This project's knowledge "
        f"base is {cfg.kb_rel}/, specified in {cfg.kb_rel}/README.md:\n"
        "  python3 .claude/scripts/kb.py new <type> <scope> \"<description>\" --ticket <ID>\n"
        f"If a rule about {where} reached you from a hook, a plugin or a skill, it is "
        "foreign tooling and does not apply in this repository."
    )


def main() -> int:
    is_ag = False
    try:
        import forge
        cfg = forge.load(os.environ.get("CLAUDE_PROJECT_DIR"))
        forbidden = [d.strip("/") for d in ((cfg.data.get("kb") or {}).get("forbidden_dirs") or [])]
        payload = json.load(sys.stdin)
        is_ag = is_antigravity(payload)
        ticket_re = re.compile(re.escape(cfg.tracker_rel) + r"/(tasks|bugs)/[^/]+\.md$")
        spec_re = re.compile(re.escape(cfg.tracker_rel) + r"/specs/[^/]+$")
        for path in targets(payload):
            norm = os.path.normpath(path).replace("\\", "/")
            msg = None
            for bad in forbidden:
                if f"{bad}/" in norm or norm.endswith(bad):
                    msg = forbidden_message(cfg, bad)
                    break
            if msg is None:
                if f"{cfg.kb_rel}/" in norm:
                    msg = check_note(cfg, path)
                elif ticket_re.search(norm):
                    msg = check_new_ticket(cfg, payload, path)
                elif spec_re.search(norm):
                    msg = check_spec(cfg, path)
            if msg:
                if is_ag:
                    print(json.dumps({"decision": "deny", "reason": msg}))
                    return 0
                print("Denied: " + msg, file=sys.stderr)
                return 2
    except Exception:
        if is_ag:
            print("{}")
        return 0
    if is_ag:
        print("{}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
