#!/usr/bin/env python3
"""The target check of /myrmion:install (EVOL-150) — read-only: it decides, the skill speaks, factory-sync.sh delivers.

Usage: python3 -I check.py [DIR]   (default: the current directory; the target is its git root)
Prints one `key: value` line per fact; `stop:` names each reason not to go on, `own:` each file of the person's the sync would
replace: a delivered path that exists, differs from what would land, and that no earlier delivery wrote, with
`(git cannot restore it)` when its bytes are not committed. In an installed project without a current delivered record (a
clone, or one that pulled a teammate's update) nothing says who wrote a tracked file the sync would replace: `unproven:` names each one.
Exit codes: 0 go on (ask first when an `own:`, `unproven:` or `own-spec:` line is there) · 1 stop · 2 the check could not judge.
"""
from __future__ import annotations   # an older Python must reach the fault exit, not die while loading

import json
import os
import re
import subprocess
import sys
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[3]          # the plugin: a copy of the framework repository
SELF = Path(__file__).resolve().relative_to(ROOT)   # what only the framework repository holds: no project receives it
PROJECT = "docs/project_log/governance_versions.json"   # the project's own manifest: git carries it to every clone


def git(where: Path, *args: str) -> str:
    r = subprocess.run(["git", "-C", str(where), *args], capture_output=True, text=True, env={**os.environ, "LC_ALL": "C"})
    if r.returncode != 0:
        raise RuntimeError(f"git {args[0]} failed: {r.stderr.strip()}")
    return r.stdout


def read(p: Path) -> dict | None:
    return json.loads(p.read_text(encoding="utf-8")) if p.is_file() else None


def main() -> int:
    sys.path.insert(0, str(ROOT / "scripts"))
    from gates import branch, manifest

    try:
        target = Path(git(Path(sys.argv[1] if len(sys.argv) > 1 else "."), "rev-parse", "--show-toplevel").rstrip("\n"))
    except RuntimeError as e:
        if "not a git repository (or any" not in str(e):
            raise
        print("stop: no-git — the folder is not inside a git repository")
        return 1
    ours, stops = read(ROOT / manifest.DELIVERED), []
    print(f"target: {target}\nplugin-version: {ours['framework_version']}")
    if (target / SELF).is_file():
        print("stop: framework-repository — this is the framework itself, not a project")
        return 1

    record, project = read(target / manifest.DELIVERED), read(target / PROJECT)
    found = [m["framework_version"] for m in (record, project) if m is not None]
    setup = target / "docs/setup.md"
    # the first line that declares it, read as text: the shipped setup.md is full YAML and PyYAML may be missing here
    flag = re.search(r"^materialization_complete:[ \t]*(\w+)", setup.read_text(encoding="utf-8", errors="replace"), re.M) if setup.is_file() else None
    complete = flag is not None and flag[1].lower() == "true"
    installed = max(found, key=manifest._semver) if found else None
    print(f"installed-version: {installed or ('unknown' if complete else 'none')}")
    print(f"next: {'upgrade' if complete else 'init'}")
    if installed or complete:
        if installed and manifest._semver(installed) > manifest._semver(ours["framework_version"]):
            stops.append("older-plugin — the project has a newer framework than this plugin; update the plugin first")
        if git(target, "status", "--porcelain", "--untracked-files=normal").strip():
            stops.append("uncommitted — commit or stash the changes first, so the update is one reviewable change")
        if not git(target, "branch", "--show-current").strip():
            stops.append("detached-head — no branch is checked out; move to a working branch")
        else:
            info = branch.branch_class(target)
            if info["protected"]:
                stops.append(f"protected-branch — `{info['branch']}` takes no direct change; move to a working branch")
            elif info["class"] == "unknown":
                stops.append(f"unknown-branch — `{info['branch']}` is no working branch the framework knows; move to one such as `chore/framework-update`")
    spec = target / "docs/spec"
    if not setup.is_file():
        if project is not None:
            stops.append("setup-lost — the project was set up and docs/setup.md is missing; bring it back from git first")
        elif spec.is_dir() and any(d.is_dir() for d in spec.iterdir()):
            print("own-spec: docs/spec")            # factory-sync refuses it without --greenfield

    before, tracked = set(), set()
    if record is not None:
        before = set(manifest.delivered(record))
        if not any("sha256" in e for sec in manifest.SECTIONS for _, e in manifest._entries(record, sec)):
            # a record before EVOL-136 marks no delivery on what it did deliver
            before |= {manifest.core_file(k, e) for k, e in manifest._entries(record, "framework_core")}
    if (installed or complete) and (record is None or record["framework_version"] != installed):
        tracked = set(git(target, "ls-files", "-z").split("\0"))
    for landed, r in sorted(manifest.delivered(ours).items()):
        dst = target / landed
        if landed not in before and dst.is_file() and dst.read_bytes() != (ROOT / r["source"]).read_bytes():
            if landed in tracked:
                print(f"unproven: {landed}")     # committed: `uncommitted` stops above when git lacks its bytes
                continue
            lost = git(target, "status", "--porcelain", "--ignored", "--untracked-files=all", "--", landed).strip()
            print(f"own: {landed}{' (git cannot restore it)' if lost else ''}")
    for s in stops:
        print(f"stop: {s}")
    return 1 if stops else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:  # any fault is said and never read as "go on"
        print(f"fault: {type(e).__name__}: {e}")
        sys.exit(2)
