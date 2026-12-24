---
name: install
description: "Install or update the Myrmion AI Factory in the current project"
disable-model-invocation: true
---

# Install or update the framework

The plugin carries the framework; `factory-sync.sh` is the only thing that delivers it. Never copy a framework file by hand. Speak the person's language, in plain words: never paste raw tool output.

Framework source: `${CLAUDE_PLUGIN_ROOT}`

## 1. Check the target

Run from the person's project:

```bash
T="$(git rev-parse --show-toplevel)" && echo "target: $T" && git -C "$T" status --porcelain | head -20
[ -d "$T/.context/templates/setup" ] && echo "installed: yes" || echo "installed: no"
[ -f "$T/.claude-plugin/marketplace.json" ] && [ -f "$T/scripts/factory-sync.sh" ] && echo "framework repository: yes"
[ -f "$T/scripts/gate.py" ] && (cd "$T" && PYTHONDONTWRITEBYTECODE=1 python3 scripts/gate.py branch-class --protected; echo "protected-branch exit: $?")
```

Stop, write nothing and say what to do when:

- there is no git repository: the person creates one (`git init`) or opens the right folder;
- the target is the framework repository itself;
- the project is installed and has uncommitted changes: commit or stash them first, so the update is one reviewable change;
- the project is installed and the protected-branch exit is not 0 (1 = protected, anything else = it could not judge): the person moves to a working branch first.

## 2. Show what would change

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/factory-sync.sh" "$(git rev-parse --show-toplevel)" --dry-run
```

A non-zero exit: stop and explain the reason it gives. Never add `--greenfield` to get past it.

Tell the person the framework version, and how many files would be added (`+`) and updated (`~`).

**Not installed before, and one or more files would be updated:** those files are the person's own, and the sync would replace them. List them and wait for the person's word. Without it, stop.

## 3. Deliver

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/factory-sync.sh" "$(git rev-parse --show-toplevel)" --force
```

Report the final counts. A non-zero exit or an error count: say the install is incomplete and why. Never report success over it.

## 4. Say what comes next

- **New project:** restart Claude Code in the project so its commands load, then type `/setup --init`.
- **Installed project:** review and commit the change, then type `/setup --upgrade`.

Do not run either, and do not commit.
