---
name: install
description: "Install or update the Myrmion AI Factory in the current project"
disable-model-invocation: true
---

# Install or update the framework

`check.py` decides, `factory-sync.sh` delivers. Never copy a framework file by hand. Speak the person's language, in plain words: never paste raw tool output.

## 1. Check the target

From the person's project:

```bash
python3 -I "${CLAUDE_PLUGIN_ROOT}/.claude-plugin/skills/install/check.py"
```

- **Exit 1:** write nothing. Explain each `stop:` line and what the person can do. For `older-plugin`: `claude plugin marketplace update myrmion-ai-factory`, `claude plugin update myrmion@myrmion-ai-factory`, then restart Claude Code.
- **Exit 2, or any other exit:** write nothing. Say the check could not judge, and why.
- **Exit 0:** go on with the `target:` it printed. Tell the person that folder, the version installed and the version to install.

## 2. Ask before replacing anything of theirs

- **`own:` lines:** files of the person's that the sync would replace. List every one, say that the ones marked `(git cannot restore it)` would be lost for good, and wait for their word. Without it, stop.
- **`unproven:` lines:** committed files that nothing proves the framework wrote, as in a new clone. Most are its own files from an earlier version; one may be the person's. Say how many there are and in which folders, offer the full list, say that git can restore them, and wait for their word. Without it, stop.
- **`own-spec:` line:** the project already has folders in `docs/spec`, where the framework keeps its specifications. Say so, and wait for their word. With it, add `--greenfield` to both commands below. Never add that flag for any other reason.

## 3. Show, then deliver

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/factory-sync.sh" "<target>" --dry-run
```

Say how many files would be added (`+`) and updated (`~`). A non-zero exit: stop and explain why. Otherwise:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/factory-sync.sh" "<target>" --force
```

Report the final counts, every warning (`!`), and by name every file it says to delete by hand: the next run no longer names them. A non-zero exit or an error count: the install is incomplete. Say so and why, never as a success.

## 4. Say what comes next

- **`next: init`:** restart Claude Code in the project so its commands load, then type `/setup --init`.
- **`next: upgrade`:** review and commit the change, then type `/setup --upgrade`.

Do not run either, and do not commit.
