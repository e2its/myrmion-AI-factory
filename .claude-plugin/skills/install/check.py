#!/usr/bin/env python3
"""The target check of /myrmion:install (EVOL-150) — read-only: it decides, the skill speaks, factory-sync.sh delivers.

Usage: python3 -I check.py [DIR]   (default: the current directory; the target is its git root)
Prints one `key: value` line per fact; `stop:` names each reason not to go on, `own:` each file of the person's the sync would
replace: a delivered path that exists, differs from what would land, and that no earlier delivery wrote. In a clone without the
delivered record nothing says who wrote a file, so `own:` names the differing files git does not hold; git keeps the others.
Exit codes: 0 go on (ask first when an `own:` or `own-spec:` line is there) · 1 stop · 2 the check could not judge.
"""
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
    installed = max(found, key=manifest._semver) if found else None
    print(f"installed-version: {installed or 'none'}")
    setup = target / "docs/setup.md"
    complete = setup.is_file() and re.search(r"(?m)^materialization_complete:\s*true\b", setup.read_text(encoding="utf-8"))
    print(f"next: {'upgrade' if project is not None or complete else 'init'}")
    if installed:
        if manifest._semver(installed) > manifest._semver(ours["framework_version"]):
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
    if not setup.is_file() and spec.is_dir() and any(d.is_dir() for d in spec.iterdir()):
        print("own-spec: docs/spec")                # factory-sync refuses it without --greenfield

    before, held = set(), set()
    if record is not None and record["framework_version"] == installed:
        before = set(manifest.delivered(record))
        if not any("sha256" in e for sec in manifest.SECTIONS for _, e in manifest._entries(record, sec)):
            # a record before EVOL-136 marks no delivery on what it did deliver
            before |= {manifest.core_file(k, e) for k, e in manifest._entries(record, "framework_core")}
    elif installed:
        held = set(git(target, "ls-files", "-z").split("\0"))
    for landed, r in sorted(manifest.delivered(ours).items()):
        dst = target / landed
        if landed not in before | held and dst.is_file() and dst.read_bytes() != (ROOT / r["source"]).read_bytes():
            print(f"own: {landed}")
    for s in stops:
        print(f"stop: {s}")
    return 1 if stops else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:  # any fault is said and never read as "go on"
        print(f"fault: {type(e).__name__}: {e}")
        sys.exit(2)
