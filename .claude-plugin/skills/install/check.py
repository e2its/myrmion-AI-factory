#!/usr/bin/env python3
"""The target check of /myrmion:install (EVOL-150) — read-only: it decides, the skill speaks, factory-sync.sh delivers.

Usage: python3 -I check.py [DIR]   (default: the current directory; the target is its git root)
Prints one `key: value` line per fact; `stop:` names each reason not to go on, `own:` each file of the person's the sync would
replace — a delivered path that exists, differs from what would land, and that no earlier delivery wrote.
Exit codes: 0 go on (ask first when an `own:` or `own-spec:` line is there) · 1 stop · 2 the check could not judge.
"""
import json
import subprocess
import sys
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[3]          # the plugin: a copy of the framework repository
sys.path.insert(0, str(ROOT / "scripts"))
from gates import branch, manifest  # noqa: E402

SELF = Path(__file__).resolve().relative_to(ROOT)   # what only the framework repository holds: no project receives it


def git(where: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(["git", "-C", str(where), *args], capture_output=True, text=True)


def read(p: Path) -> dict:
    return json.loads(p.read_text(encoding="utf-8"))


def main() -> int:
    top = git(Path(sys.argv[1] if len(sys.argv) > 1 else "."), "rev-parse", "--show-toplevel")
    if top.returncode != 0:
        print("stop: no-git — the folder is not inside a git repository")
        return 1
    target, stops = Path(top.stdout.strip()), []
    ours = read(ROOT / manifest.DELIVERED)
    print(f"target: {target}\nplugin-version: {ours['framework_version']}")
    if (target / SELF).is_file():
        print("stop: framework-repository — this is the framework itself, not a project")
        return 1

    theirs = read(target / manifest.DELIVERED) if (target / manifest.DELIVERED).is_file() else None
    print(f"installed-version: {theirs['framework_version'] if theirs else 'none'}")
    print(f"next: {'upgrade' if (target / 'docs/setup.md').is_file() else 'init'}")
    if theirs:
        if manifest._semver(theirs["framework_version"]) > manifest._semver(ours["framework_version"]):
            stops.append("older-plugin — the project has a newer framework than this plugin; update the plugin first")
        status = git(target, "status", "--porcelain")
        if status.returncode != 0:
            raise RuntimeError(f"git status failed: {status.stderr.strip()}")
        if status.stdout.strip():
            stops.append("uncommitted — commit or stash the changes first, so the update is one reviewable change")
        info = branch.branch_class(target)
        if info["protected"]:
            stops.append(f"protected-branch — `{info['branch']}` takes no direct change; move to a working branch")
    else:
        spec = target / "docs/spec"
        if not (target / "docs/setup.md").is_file() and spec.is_dir() and any(d.is_dir() for d in spec.iterdir()):
            print("own-spec: docs/spec")            # factory-sync refuses it without --greenfield

    before = set(manifest.delivered(theirs)) if theirs else set()
    for landed, r in sorted(manifest.delivered(ours).items()):
        dst = target / landed
        if landed not in before and dst.is_file() and dst.read_bytes() != (ROOT / r["source"]).read_bytes():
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
