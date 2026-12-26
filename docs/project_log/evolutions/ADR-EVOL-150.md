---
id: ADR-EVOL-150
title: "Installer plugin — the framework reaches a project from Claude Code through the one sync"
date: 2026-12-24
status: accepted
---

# ADR-EVOL-150: Installer plugin

## Context

This ADR plans issue #284 (epic #112). It was checked on `origin/main` at framework 10.18.2 (bbe7f69).

To install the framework, a person clones this repository and runs `scripts/factory-sync.sh` against the project. ADR-EVOL-086 compared ways to *package* the framework and kept copy + sync. It never weighed a plugin that only *installs* it.

Evidence, from a scratch copy of 10.18.2 with an isolated Claude configuration (Claude Code 2.1.292):

- A plugin at the repository root with one `install` skill validates and installs. The harness lists 1 skill, 0 agents and 0 hooks: the framework's own components live under `.claude/`, which a plugin does not load.
- The harness caches the whole repository (13 MB). `factory-sync.sh`, run from that cache, delivered 450 files to an empty project, exit 0.
- `${CLAUDE_PLUGIN_ROOT}` is substituted in a skill's body and is absent from the Bash tool's environment ([plugins-reference](https://code.claude.com/docs/en/plugins-reference)).

## Decision

RDR-1, 2026-12-24.

| # | Option | For | Against |
|---|---|---|---|
| **1** | **Installer plugin: one command runs `factory-sync.sh`** | reuses the one sync ([LAW-03]); keeps ADR-EVOL-086; gates, git hooks and CI unchanged | still a copy per project; an update is a command someone runs; one new command |
| 2 | The whole framework in a marketplace plugin | commands, agents and hooks update with the plugin | everything renamed under a prefix; one install per person; absent in cloud sessions; a second channel for the gates |
| 3 | The whole framework as a plugin vendored in each project | no install per person; CI sees it | same rename; still a copy; skipped silently under managed plugin-only policies |
| 4 | Status quo | no work | clone and script by hand |

Owner's choice, verbatim: «el plugin instalador». Scope, verbatim: «solo incluye Myrmion AI Factory, no la parte de e2its-delivery».

**The choice, confirmed on corrected facts.** The first RDR said one install per project was enough. That was false: the `.gitignore` a project receives (`setup/gitignore.hbs`) keeps 272 of the 450 delivered files out of git, plus the root `CLAUDE.md` and `.claude/settings.json`. Every clone needs its own sync, with the plugin or with the script. The RDR was posed again the same day:

| # | Option | For | Against |
|---|---|---|---|
| 1 | Installer plugin only | what a project receives does not change | one install per clone; no commands in cloud sessions |
| **2** | **Installer plugin, and those rules leave the project's `.gitignore`** | one install per project; clones and cloud sessions get the whole framework from git | the framework is visible in the project's repository; larger update pull requests; installed projects migrate |
| 3 | The whole framework in the plugin | commands, agents and hooks update with it | everything renamed under a prefix; one install per person; a second channel for the gates |
| 4 | Status quo | no work | clone and script, per person |

Owner's words, verbatim: «otra opcion es sacar lo que necesites de .context de gitignore»; then «2». This ADR delivers the plugin. The `.gitignore` and its migration are issue #285 (EVOL-153).

**Why a new command** (Generation Standards §4): a project without the framework has no framework command to run, so no existing one can install it. The problem is real (clone and script by hand), and the benefit is stated above.

## Consequences

- `.claude-plugin/` holds the catalog (`myrmion-ai-factory`), the manifest of its only plugin (`myrmion`) and the `install` skill. Only the person can invoke the skill.
- **No `version` in the plugin manifest.** The harness then uses the commit SHA, so an update always arrives. A pinned version that someone forgets to bump stops updates silently, and would need its own parity gate. The sync prints the framework version.
- The skill adds no delivery logic. A read-only check (`check.py`, beside it) decides, and `factory-sync.sh` delivers after a dry run.
  - It refuses outside a git repository, in the framework repository itself, and, in an installed project, on a protected branch, on a branch outside the grammar or a detached HEAD, over uncommitted changes, when `docs/setup.md` was lost, or when the project's framework is newer than the plugin.
  - A file of the person's own at a delivered path, one no earlier delivery wrote, is replaced only on their word: on a first install and on an update alike. The check marks the ones git cannot restore.
  - "Installed" is read from the delivered record or from the project's own manifest (`docs/project_log/governance_versions.json`), whichever names the higher version. Only the second reaches a clone.
  - In an installed project without a current record, nothing says who wrote a tracked file. The check names each one the sync would replace on its own line (`unproven:`), and the skill asks once for all of them. No file is replaced without the person's word.
  - A project with its own folders in `docs/spec` is asked before the sync's `--greenfield` is used.
- `.claude-plugin/**` is governed, on the runtime surface, and never documentation.
- What lands in a project does not change. No SETUP question, no migration. The plugin files never ship to a project.
- `scripts/test-materialization-surface.sh` holds it: the catalog lists only `myrmion`, the plugin exposes no framework component, a sync from a copy without `.git` lands the same bytes as the sync from the repository, and every refusal and question of the check holds on its own fixture.

## Honest limits

- The copy in each project, and the size of an update's pull request, are unchanged. ADR-EVOL-086's revisit trigger is now a report from a project that ran the comparison of #186: this repository cannot produce that figure.
- Until EVOL-153, each clone of a project needs its own install, and the install does not write the root `CLAUDE.md` or `.claude/settings.json`.
- The plugin follows the default branch: a person who updates gets the latest merge, not a tagged release they chose.
