#!/usr/bin/env bash
# ============================================================================
# scripts/test-materialization-surface.sh — T3 delivery-surface test (EVOL-040)
# ============================================================================
# SETUP --generate is LLM-driven and cannot run in CI. This test statically
# verifies the DELIVERY SURFACE instead: everything a materialised project's
# artifacts reference must be deliverable by SETUP's auto-scan or by
# factory-sync — the north-star check ("SETUP instantiation perfect, reliable,
# secure"). Validates the AGNOSTIC surface only — placeholders must have
# resolution rules; resolved values are never asserted.
#
# Assertions:
#   1. Workflow→script closure: every scripts/* a template workflow invokes
#      has a source under .context/templates/setup/scripts/ (CVP CRITICAL-10
#      class: fresh SETUP materialises CI that invokes undelivered scripts).
#   2. Template CLAUDE.md ref resolution via the delivery map: rules/config/
#      scripts refs → template sources exist; skills/instructions refs → meta
#      tree exists (factory-sync channel).
#   3. Placeholder resolvability: every {{TOKEN}} in template config JSONs and in
#      the stack_configured files of a subproduct has a resolution rule in
#      Factory-setup-materialization.instructions.md.
#   4. Hooks invariant, template side: every hook wired in the template
#      settings.json exists under the template hooks dir.
#   5. Delivery-field closure: every manifest scripts entry with delivery
#      setup|both resolves to an existing template source (the factory-sync
#      query and the SETUP auto-scan both depend on it).
#   6. Subproduct closure (EVOL-052): disk ↔ manifest both ways with target ==
#      key; content_type is universal or stack_configured, nothing else; universal
#      files carry no {{TOKEN}} (they must land byte-identical),
#      stack_configured ones carry at least one; every subproduct file a
#      template workflow invokes exists; the materialization instruction owns
#      the step and its written-instructions invariant.
#
# Exit codes: 0 = ok, 1 = at least one assertion failed.
# ============================================================================

set -uo pipefail

if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -d "$CLAUDE_PROJECT_DIR" ]; then
  cd "$CLAUDE_PROJECT_DIR"
elif REPO_TOPLEVEL=$(git rev-parse --show-toplevel 2>/dev/null); then
  cd "$REPO_TOPLEVEL"
fi

TPL_ROOT=".context/templates/setup"
MATERIALIZATION=".claude/instructions/Factory-setup-materialization.instructions.md"
MANIFEST=".context/templates/setup/governance_versions.json"

failures=0
ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$1" >&2; failures=$((failures + 1)); }

echo "T3 — materialization surface"
echo ""

echo "1. workflow→script closure"
MISSING=$(python3 - <<'PY'
import glob, os, re
missing = set()
for wf in glob.glob('.context/templates/setup/workflows/*'):
    txt = open(wf, errors='replace').read()
    for ref in re.findall(r'scripts/[A-Za-z0-9_./-]+\.(?:sh|py)', txt):
        name = ref[len('scripts/'):]
        if not os.path.exists(f'.context/templates/setup/scripts/{name}'):
            missing.add(f'{ref} (invoked by {os.path.basename(wf)})')
for m in sorted(missing):
    print(m)
PY
) || MISSING="probe failed — python error above must be fixed, not ignored (a broken probe is not a pass)"
if [ -z "$MISSING" ]; then
  ok "every workflow-invoked script has a template source"
else
  while IFS= read -r m; do [ -n "$m" ] && bad "workflow-invoked script without template source: $m"; done <<< "$MISSING"
fi
echo ""

echo "2. template framework.md (the root CLAUDE.md imports it) ref resolution (delivery map)"
MISSING=$(python3 - <<'PY'
import json, os, re
txt = open('.context/templates/setup/claude/framework.md', errors='replace').read()
manifest = json.load(open('.context/templates/setup/governance_versions.json'))
# runtime-synthesised artefacts + the manifest itself are exempt from the
# template-source requirement (loop invariants — computed once)
runtime = {k.split('/')[-1] for k in manifest.get('runtime_artefacts', {}) if not k.startswith('_')}
project_local = {'governance_versions.json'}
missing = set()
# rules / config refs → template sources (SETUP channel)
for ref in set(re.findall(r'\.claude/rules/[A-Za-z0-9_.-]+\.md', txt)):
    name = ref.split('/')[-1]
    if not os.path.exists(f'.context/templates/setup/rules/{name}'):
        missing.add(f'{ref} -> no template under rules/')
for ref in set(re.findall(r'config/[A-Za-z0-9_-]+\.json', txt)):
    name = ref.split('/')[-1]
    if name in runtime or name in project_local:
        continue
    candidates = [f'.context/templates/setup/config/{name}', f'.context/templates/setup/rules/{name}']
    if not any(os.path.exists(c) for c in candidates):
        missing.add(f'{ref} -> no template under config/ or rules/')
# skills / instructions → meta tree (factory-sync channel)
for ref in set(re.findall(r'\.claude/skills/[a-z-]+/SKILL\.md', txt)):
    if not os.path.exists(ref):
        missing.add(f'{ref} -> no meta skill (sync channel)')
for ref in set(re.findall(r'\.claude/instructions/[A-Za-z0-9-]+\.instructions\.md', txt)):
    if not os.path.exists(ref):
        missing.add(f'{ref} -> no meta instruction (sync channel)')
for m in sorted(missing):
    print(m)
PY
) || MISSING="probe failed — python error above must be fixed, not ignored (a broken probe is not a pass)"
if [ -z "$MISSING" ]; then
  ok "every template-CLAUDE.md governance ref resolves through its delivery channel"
else
  while IFS= read -r m; do [ -n "$m" ] && bad "unresolvable ref: $m"; done <<< "$MISSING"
fi
echo ""

echo "3. placeholder resolvability"
# EVOL-102 ph.2: every {{TOKEN}} of every template with a target (config/*.json and the stack_configured subproduct files
# included) has exactly one source in the discovery registry — gate.py discovery V10, the one check.
DISC=$(python3 scripts/gate.py discovery 2>&1); DISC_RC=$?
MISSING=$(printf '%s\n' "$DISC" | grep '^  ❌ V10 ' || true)
[ "$DISC_RC" -ge 2 ] && MISSING="probe failed — gate.py discovery faulted: $(printf '%s' "$DISC" | tail -1)"
if [ -z "$MISSING" ]; then
  ok "every {{TOKEN}} in a template with a target has one source in the discovery registry (V10)"
else
  while IFS= read -r m; do [ -n "$m" ] && bad "placeholder without one source: ${m#  ❌ }"; done <<< "$MISSING"
fi
echo ""

echo "4. hooks invariant (template side)"
MISSING=$(python3 - <<'PY'
import json, os, re
try:
    s = open('.context/templates/setup/claude/settings.json').read()
except FileNotFoundError:
    print('template settings.json missing'); raise SystemExit
for hook in set(re.findall(r'\.claude/hooks/([A-Za-z0-9_-]+\.sh)', s)):
    if not os.path.exists(f'.context/templates/setup/claude/hooks/{hook}'):
        print(f'.claude/hooks/{hook} wired in template settings.json but no template hook file')
PY
) || MISSING="probe failed — python error above must be fixed, not ignored (a broken probe is not a pass)"
if [ -z "$MISSING" ]; then
  ok "every hook wired in template settings.json ships as a template hook"
else
  while IFS= read -r m; do [ -n "$m" ] && bad "$m"; done <<< "$MISSING"
fi
echo ""

echo "5. delivery-field closure"
MISSING=$(python3 - <<'PY'
import json, os
m = json.load(open('.context/templates/setup/governance_versions.json'))
for k, v in m.get('templates', {}).items():
    if k.startswith('_') or not isinstance(v, dict):
        continue
    if k.startswith('scripts/') and v.get('delivery') in ('setup', 'both'):
        if not os.path.exists(f'.context/templates/setup/{k}'):
            print(f'templates::{k} (delivery={v["delivery"]}) -> template source missing')
# framework_core sync|both scripts must resolve template-or-meta (the
# factory-sync query ships them; a dangling entry ships nothing silently)
for k, v in m.get('framework_core', {}).items():
    if k.startswith('_') or not isinstance(v, dict):
        continue
    if k.startswith('scripts/') and v.get('delivery') in ('sync', 'both'):
        if not (os.path.exists(f'.context/templates/setup/{k}') or os.path.exists(k)):
            print(f'framework_core::{k} (delivery={v["delivery"]}) -> no template or meta source')
PY
) || MISSING="probe failed — python error above must be fixed, not ignored (a broken probe is not a pass)"
if [ -z "$MISSING" ]; then
  ok "every delivery setup|both scripts entry resolves to a template source"
else
  while IFS= read -r m; do [ -n "$m" ] && bad "$m"; done <<< "$MISSING"
fi
echo ""

echo "6. subproduct closure"
MISSING=$(python3 - <<'PY'
import glob, json, os, re
root = '.context/templates/setup/'
m = json.load(open(root + 'governance_versions.json'))
entries = {k: v for k, v in m.get('templates', {}).items() if isinstance(v, dict) and k.startswith('subproducts/')}
on_disk = {os.path.relpath(p, root) for p in glob.glob(root + 'subproducts/**/*', recursive=True)
           if os.path.isfile(p) and '__pycache__' not in p}
for k in sorted(on_disk - set(entries)):
    print(f'{k}: on disk, no manifest entry — SETUP --upgrade would never deliver it')
for k in sorted(set(entries) - on_disk):
    print(f'{k}: manifest entry, no file on disk')
token = re.compile(r'\{\{[A-Z0-9_]+\}\}')
for k, v in sorted(entries.items()):
    if v.get('target') != k:
        print(f'{k}: target must equal the key (got {v.get("target")})')
    if k not in on_disk:
        continue
    has = bool(token.search(open(root + k, errors='replace').read()))
    if v.get('content_type') == 'universal' and has:
        print(f'{k}: universal file carries a placeholder — it would not land byte-identical')
    if v.get('content_type') == 'stack_configured' and not has:
        print(f'{k}: stack_configured but carries no placeholder')
    if v.get('content_type') not in ('universal', 'stack_configured'):
        print(f'{k}: content_type {v.get("content_type")!r} — a subproduct file is universal or stack_configured; '
              'anything else escapes both the byte-identity and the placeholder-rule checks')
for wf in glob.glob(root + 'workflows/*'):
    for ref in set(re.findall(r'(subproducts/[A-Za-z0-9_./-]+\.(?:py|sh))', open(wf, errors='replace').read())):
        if not os.path.exists(root + ref):
            print(f'{os.path.basename(wf)} invokes {ref}, which has no template source')
rules = open('.claude/instructions/Factory-setup-materialization.instructions.md', errors='replace').read()
if entries:
    for needle in ('Subproducts Materialization', 'subproducts/po-package/RUNBOOK.md', 'next steps'):
        if needle not in rules:
            print(f'materialization instruction no longer states «{needle}»')
PY
) || MISSING="probe failed — python error above must be fixed, not ignored (a broken probe is not a pass)"
if [ -z "$MISSING" ]; then
  ok "subproduct tree, manifest, placeholders, workflow refs and the materialization step are closed"
else
  while IFS= read -r m; do [ -n "$m" ] && bad "$m"; done <<< "$MISSING"
fi
echo ""

echo "7. RDR vocabulary (EVOL-069): auto mode never answers a decision"
for f in CLAUDE.md "$TPL_ROOT/claude/framework.md"; do
  if grep -qF "Auto mode runs execution; a decision is still posed as RDR" "$f"; then
    ok "$f states that auto mode runs execution and a decision is still an RDR"
  else
    bad "$f: RDR Universal lacks the auto-mode sentence (EVOL-069)"
  fi
done
echo ""

echo "8. sync delivers what the manifest declares (EVOL-136)"
# a delivered tree named in sync's code is a second list beside the manifest; --preserve-local survives only as its refusal
TREES=$(grep -v '^[[:space:]]*#' scripts/factory-sync.sh | grep -nE '\.claude/(commands|instructions|skills|hooks|agents)' || true)
PRESERVE=$(grep -v '^[[:space:]]*#' scripts/factory-sync.sh | grep -n 'preserve-local' | grep -v 'is retired' || true)
if [ -z "$TREES" ] && [ -z "$PRESERVE" ] && grep -q 'manifest\.delivered\|delivered(' scripts/factory-sync.sh; then
  ok "factory-sync.sh reads the delivered set from manifest.delivered(), names no tree and only refuses --preserve-local"
else
  bad "factory-sync.sh keeps its own delivery list or accepts --preserve-local: ${TREES}${PRESERVE}"
fi
echo ""

echo "9. installer plugin (EVOL-150): one plugin, one skill, the one sync"
PLUGIN=$(python3 -I - <<'PY'
import json, re
from pathlib import Path
out = []
try:
    cat = json.loads(Path(".claude-plugin/marketplace.json").read_text(encoding="utf-8"))
    man = json.loads(Path(".claude-plugin/plugin.json").read_text(encoding="utf-8"))
    listed = [(p.get("name"), p.get("source")) for p in cat["plugins"]]
    if listed != [("myrmion", "./")]:
        out.append(f"the catalog must list only the plugin myrmion at the repository root — found {listed}")
    if man.get("name") != "myrmion":
        out.append("plugin.json: the name is not myrmion — the catalog entry and the command prefix would differ")
    if "version" in man or any("version" in p for p in cat["plugins"]):
        out.append("a pinned plugin version — the commit identifies it; a pin nobody bumps stops updates silently")
    entry = sorted({k for p in cat["plugins"] for k in p} - {"name", "source", "description", "version"})
    if entry:
        out.append(f"the catalog entry declares {entry} — an entry can carry components too")
    extra = sorted(set(man) - {"name", "description", "author", "homepage", "repository", "license", "keywords", "skills"})
    if extra:
        out.append(f"plugin.json declares {extra} — the plugin installs the framework, it never carries its components")
    root = Path(str(man.get("skills")))
    found = sorted(p.relative_to(root).as_posix() for p in root.rglob("SKILL.md")) if man.get("skills") else []
    if found != ["install/SKILL.md"]:
        out.append(f"plugin.json skills must hold only install/SKILL.md — found {found}")
    elif not re.search(r"^disable-model-invocation: true$", (root / "install/SKILL.md").read_text(encoding="utf-8").split("---")[1], re.M):
        out.append("the install skill can be invoked by the model — only the person installs")
except (OSError, ValueError, KeyError, TypeError, AttributeError) as e:
    out.append(f"the plugin manifests cannot be read: {type(e).__name__}: {e}")
# directories the harness loads from a plugin root by default: one of these would ship framework components through the plugin
out += [f"{d} at the repository root — a plugin loads it by default" for d in ("commands", "agents", "hooks", "skills", "output-styles", "bin", ".mcp.json", ".lsp.json") if Path(d).exists()]
print("\n".join(out))
PY
) || PLUGIN="the plugin check could not run (python3)"
if [ -z "$PLUGIN" ]; then
  ok "the catalog lists only myrmion, unpinned, with the install skill and no framework component"
else
  while IFS= read -r m; do bad "$m"; done <<< "$PLUGIN"
fi
# what the plugin cache holds is the tree without .git: the sync from it lands the same bytes as from the repository
W=$(mktemp -d)
mkdir -p "$W/cache" "$W/from-repo" "$W/from-plugin"
if git ls-files -coz --exclude-standard | tar -c --null -T - | tar -x -C "$W/cache" \
   && bash scripts/factory-sync.sh "$W/from-repo" --force >"$W/log" 2>&1 \
   && (cd "$W/from-plugin" && bash "$W/cache/scripts/factory-sync.sh" "$W/from-plugin" --force) >"$W/log" 2>&1 \
   && [ -f "$W/from-plugin/.claude/commands/setup.md" ] \
   && [ ! -e "$W/from-plugin/.claude-plugin" ] \
   && diff -r "$W/from-repo" "$W/from-plugin" >"$W/log" 2>&1; then
  ok "a sync from a plugin copy lands the same files as from the repository, and never the plugin itself"
else
  bad "the sync from a plugin copy fails or differs: $(tail -5 "$W/log" 2>/dev/null)"
fi

# the target check, run from the plugin copy: every refusal and every question ADR-EVOL-150 promises, each on its own fixture
CHECK="$W/cache/.claude-plugin/skills/install/check.py"
want() {   # want <label> <dir> <exit> [<line prefix that must be there> | !<prefix that must not>]...
  local label="$1" dir="$2" code="$3" out rc p why=""; shift 3
  out=$(python3 -I "$CHECK" "$dir" 2>&1); rc=$?
  [ "$rc" -eq "$code" ] || why="exit $rc, expected $code"
  for p in "$@"; do
    case "$p" in
      !*) grep -q "^${p#!}" <<< "$out" && why="$why; unexpected \`${p#!}\`" ;;
      *)  grep -q "^$p" <<< "$out" || why="$why; no \`$p\`" ;;
    esac
  done
  if [ -z "$why" ]; then ok "check: $label"; else bad "check: $label — $why: $(head -5 <<< "$out")"; fi
}
(   # a plain statement: bash ignores `set -e` in a subshell an `if` tests
  set -e
  . scripts/git-test-env.sh
  commit() { git -C "$1" add -A && git -C "$1" commit -qm x; }
  mkdir -p "$W/new/.claude/commands" "$W/spec/docs/spec/mine" "$W/plain"
  git init -q -b main "$W/new"; echo mine > "$W/new/.claude/commands/setup.md"
  git init -q -b main "$W/spec"
  P="$W/from-plugin"; git init -q -b main "$P"; mkdir -p "$P/.claude-plugin"; echo '{}' > "$P/.claude-plugin/marketplace.json"; commit "$P"
  cp -r "$P" "$W/work"; git -C "$W/work" switch -qc feature/X-1-update
  cp -r "$W/work" "$W/dirty"; echo x > "$W/dirty/x"
  cp -r "$W/work" "$W/newer"; sed -i 's/"framework_version": "[^"]*"/"framework_version": "999.0.0"/' "$W/newer/$MANIFEST"; commit "$W/newer"
  # an update that brings a path the project already uses: the delivered manifest never named it
  cp -r "$W/work" "$W/clash"; python3 -I - "$W/clash/$MANIFEST" <<'PY'
import json, sys
m = json.load(open(sys.argv[1])); del m["framework_core"]["commands/qa.md"]; json.dump(m, open(sys.argv[1], "w"))
PY
  echo mine > "$W/clash/.claude/commands/qa.md"; echo x >> "$W/clash/.claude/commands/audit.md"; commit "$W/clash"
  cp -r "$W/work" "$W/broken"; echo '{' > "$W/broken/$MANIFEST"
  cp -r "$W/work" "$W/ready"; mkdir -p "$W/ready/docs"; printf -- '---\nmaterialization_complete: true\n---\n' > "$W/ready/docs/setup.md"; commit "$W/ready"
  # 9.100.0 sorts above 10.x as text: only a comparison of numbers reads it as older
  cp -r "$W/work" "$W/older"; sed -i 's/"framework_version": "[^"]*"/"framework_version": "9.100.0"/' "$W/older/$MANIFEST"; commit "$W/older"
  # the delivered record of a framework before EVOL-136: no sha256, no delivery on the .claude/ entries
  cp -r "$W/work" "$W/legacy"; python3 -I - "$W/legacy/$MANIFEST" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
for sec in ("framework_core", "templates", "agent_templates"):
    for k, e in m[sec].items():
        if isinstance(e, dict):
            e.pop("sha256", None)
            if sec == "framework_core" and k.startswith(("commands/", "skills/")):
                e.pop("delivery", None)
json.dump(m, open(sys.argv[1], "w"))
PY
  echo x >> "$W/legacy/.claude/commands/audit.md"; commit "$W/legacy"
  # a clone of a set-up project: git carries the project's own manifest, never the delivered record (the shipped .gitignore)
  cp -r "$W/ready" "$W/origin"; mkdir -p "$W/origin/docs/project_log"; echo '{"framework_version": "9.0.0"}' > "$W/origin/docs/project_log/governance_versions.json"
  printf '.context/\n.claude/commands/\n' > "$W/origin/.gitignore"; echo x >> "$W/origin/scripts/gate.py"
  git -C "$W/origin" rm -rq --cached .context .claude/commands; commit "$W/origin"
  git clone -q "$W/origin" "$W/clone"
  cp -r "$W/clone" "$W/clone-main"; git -C "$W/clone-main" switch -qc main
  cp -r "$W/clone" "$W/clone-newer"; echo '{"framework_version": "999.0.0"}' > "$W/clone-newer/docs/project_log/governance_versions.json"; commit "$W/clone-newer"
  cp -r "$W/clone" "$W/clone-own"; mkdir -p "$W/clone-own/.claude/commands"; echo mine > "$W/clone-own/.claude/commands/qa.md"
  # a record left behind by a teammate's update: the project's own manifest is the newer proof
  cp -r "$W/ready" "$W/stale"; mkdir -p "$W/stale/docs/project_log"; echo '{"framework_version": "999.0.0"}' > "$W/stale/docs/project_log/governance_versions.json"; commit "$W/stale"
  cp -r "$W/work" "$W/greenfield"; mkdir -p "$W/greenfield/docs/spec/mine"; echo x > "$W/greenfield/docs/spec/mine/a"; commit "$W/greenfield"
  cp -r "$W/work" "$W/trunk"; git -C "$W/trunk" switch -qc trunk
  cp -r "$W/work" "$W/detached"; git -C "$W/detached" switch -q --detach
  cp -r "$W/work" "$W/hidden"; git -C "$W/hidden" config status.showUntrackedFiles no; echo x > "$W/hidden/x"
  mkdir -p "$W/same/.claude/commands"; git init -q -b main "$W/same"; cp .claude/commands/qa.md "$W/same/.claude/commands/qa.md"
  mkdir -p "$W/gitbroken"; echo 'gitdir: /nonexistent' > "$W/gitbroken/.git"
  # an old record and the project's newer manifest: a teammate's update was pulled. The record still proves what it delivered
  cp -r "$W/clone" "$W/pulled"; mkdir -p "$W/pulled/.context/templates/setup" "$W/pulled/.claude/commands"
  sed 's/"framework_version": "[^"]*"/"framework_version": "9.100.0"/' "$W/clash/$MANIFEST" > "$W/pulled/$MANIFEST"
  # scripts/gate.py is committed, differs, and this record does not name it: nothing proves who wrote it
  python3 -I - "$W/pulled/$MANIFEST" <<'PY'
import json, sys
sys.dont_write_bytecode = True
sys.path.insert(0, "scripts")
from gates import manifest
m = json.load(open(sys.argv[1]))
for sec in manifest.SECTIONS:
    for k, e in list(manifest._entries(m, sec)):
        if "scripts/gate.py" in manifest.delivered({**{s: {} for s in manifest.SECTIONS}, sec: {k: e}}):
            del m[sec][k]
assert "scripts/gate.py" not in manifest.delivered(m)
json.dump(m, open(sys.argv[1], "w"))
PY
  echo '{"framework_version": "10.0.0"}' > "$W/pulled/docs/project_log/governance_versions.json"; commit "$W/pulled"
  echo old > "$W/pulled/.claude/commands/audit.md"; echo mine > "$W/pulled/.claude/commands/qa.md"
  # the reverse: a record newer than the plugin beside an older project manifest
  cp -r "$W/newer" "$W/ahead"; mkdir -p "$W/ahead/docs/project_log"; echo '{"framework_version": "9.0.0"}' > "$W/ahead/docs/project_log/governance_versions.json"; commit "$W/ahead"
  # a current record that names a file and does not say it delivered it
  cp -r "$W/work" "$W/undelivered"; python3 -I - "$W/undelivered/$MANIFEST" <<'PY'
import json, sys
m = json.load(open(sys.argv[1])); del m["framework_core"]["commands/qa.md"]["delivery"]; json.dump(m, open(sys.argv[1], "w"))
PY
  echo mine > "$W/undelivered/.claude/commands/qa.md"; commit "$W/undelivered"
  # a first install over files git holds: one committed, one with an edit git does not have
  mkdir -p "$W/held/.claude/commands"; git init -q -b main "$W/held"; echo mine > "$W/held/.claude/commands/qa.md"; echo mine > "$W/held/.claude/commands/audit.md"
  commit "$W/held"; echo edit >> "$W/held/.claude/commands/audit.md"
  cp -r "$W/work" "$W/half"; mkdir -p "$W/half/docs/spec/mine"; printf -- '---\nmaterialization_complete: false\n---\nmaterialization_complete: true\n' > "$W/half/docs/setup.md"; echo x > "$W/half/docs/spec/mine/a"; commit "$W/half"
  # a set-up project from before the project's own manifest: docs/setup.md alone says it is installed
  git init -q -b main "$W/unversioned"; mkdir -p "$W/unversioned/docs"; cp "$W/ready/docs/setup.md" "$W/unversioned/docs/"; commit "$W/unversioned"
  # the shipped setup.md with its nested, commented frontmatter, where only the flag is added
  cp -r "$W/work" "$W/shipped"; mkdir -p "$W/shipped/docs"; sed '1a materialization_complete: true' .context/templates/setup/setup/setup_master_template.md > "$W/shipped/docs/setup.md"; commit "$W/shipped"
  cp -r "$W/work" "$W/bodyflag"; mkdir -p "$W/bodyflag/docs"; { cat .context/templates/setup/setup/setup_master_template.md; printf '\nmaterialization_complete: true\n'; } > "$W/bodyflag/docs/setup.md"; commit "$W/bodyflag"
  cp -r "$W/clone" "$W/lost-nospec"; rm "$W/lost-nospec/docs/setup.md"; commit "$W/lost-nospec"
  cp -r "$W/clone" "$W/lost"; rm "$W/lost/docs/setup.md"; mkdir -p "$W/lost/docs/spec/F-1"; echo x > "$W/lost/docs/spec/F-1/a"; commit "$W/lost"
) >"$W/log" 2>&1
[ $? -eq 0 ] || bad "check: the fixtures could not be built: $(tail -3 "$W/log")"
want "no git repository stops"                                    "$W/plain"  1 "stop: no-git"
want "the framework repository stops"                             .           1 "stop: framework-repository"
want "a new project goes on and names the person's own file"      "$W/new"    0 "installed-version: none" "own: .claude/commands/setup.md (git cannot restore it)$" "next: init" "!stop:" "!own-spec:"
want "a new project with its own docs/spec is asked about it"     "$W/spec"   0 "own-spec: docs/spec" "!stop:" "!own:"
want "an installed project on main stops, with its own catalog"   "$W/from-plugin" 1 "stop: protected-branch" "!stop: framework-repository"
want "an installed project on a working branch goes on"           "$W/work"   0 "installed-version: [0-9]" "next: init" "!stop:" "!own"
want "uncommitted changes stop"                                   "$W/dirty"  1 "stop: uncommitted" "!stop: protected-branch"
want "a project newer than the plugin stops"                      "$W/newer"  1 "stop: older-plugin"
want "an update names the person's file at a new delivered path"  "$W/clash"  0 "own: .claude/commands/qa.md" "!own: .claude/commands/audit.md"
want "an unreadable delivered manifest is a fault, never a go"    "$W/broken" 2 "fault:"
want "a set-up project is sent to the upgrade"                    "$W/ready"  0 "next: upgrade"
want "a project older than the plugin is updated"                 "$W/older"  0 "installed-version: 9.100.0" "!stop:" "!own"
want "a record before EVOL-136 names no framework file as theirs" "$W/legacy" 0 "installed-version: [0-9]" "!stop:" "!own:"
want "a clone is an installed project and goes on"                "$W/clone"  0 "installed-version: 9.0.0" "next: upgrade" "unproven: scripts/gate.py$" "!stop:" "!own"
want "a clone on main stops"                                      "$W/clone-main" 1 "stop: protected-branch"
want "a clone newer than the plugin stops"                        "$W/clone-newer" 1 "stop: older-plugin"
want "a clone asks about the tracked file apart from the unheld"  "$W/clone-own" 0 "own: .claude/commands/qa.md (git cannot restore it)$" "unproven: scripts/gate.py$" "!own: scripts/gate.py"
want "a record older than the project's manifest never decides"   "$W/stale"  1 "installed-version: 999.0.0" "stop: older-plugin"
want "an installed project with its own docs/spec is asked"       "$W/greenfield" 0 "own-spec: docs/spec" "!stop:"
want "a branch outside the grammar stops"                         "$W/trunk"  1 "stop: unknown-branch"
want "a detached HEAD stops"                                      "$W/detached" 1 "stop: detached-head"
want "untracked files stop whatever the git configuration"        "$W/hidden" 1 "stop: uncommitted"
want "an identical file is nobody's loss"                         "$W/same"   0 "installed-version: none" "!own:"
want "a repository git cannot read is a fault, not a missing one" "$W/gitbroken" 2 "fault:" "!stop: no-git"
want "an old record still proves what it delivered, and no more"   "$W/pulled" 0 "installed-version: 10.0.0" "own: .claude/commands/qa.md" "!own: .claude/commands/audit.md" "unproven: scripts/gate.py$" "!own: scripts/gate.py" "!stop:"
want "a record newer than the project's manifest decides"         "$W/ahead"  1 "installed-version: 999.0.0" "stop: older-plugin"
want "a current record proves only what it says it delivered"     "$W/undelivered" 0 "own: .claude/commands/qa.md"
want "a first install names tracked files, and what git lacks"    "$W/held"   0 "own: .claude/commands/qa.md$" "own: .claude/commands/audit.md (git cannot restore it)$"
want "an unfinished set-up is not an upgrade, nor asked for specs" "$W/half"  0 "next: init" "!own-spec:" "!stop:"
want "a set-up project with no version still refuses main"        "$W/unversioned" 1 "installed-version: unknown" "next: upgrade" "stop: protected-branch"
want "a set-up project that lost docs/setup.md stops"             "$W/lost"   1 "stop: setup-lost" "!own-spec:"
want "a set-up project that lost docs/setup.md stops, specs or not" "$W/lost-nospec" 1 "stop: setup-lost"
want "the shipped docs/setup.md is read"                          "$W/shipped" 0 "next: upgrade" "!fault:"
# -S hides site-packages, so PyYAML is missing as on a machine that never installed it
if grep -q '^next: upgrade' <<< "$(python3 -I -S "$CHECK" "$W/shipped" 2>&1)"; then ok "check: the shipped docs/setup.md is read without PyYAML"; else bad "check: without PyYAML the shipped docs/setup.md is not read"; fi
want "the flag is read where SETUP wrote it, frontmatter or body" "$W/bodyflag" 0 "next: upgrade" "!stop:"
OUT=$(cd "$W/work/scripts" && python3 -I "$CHECK" 2>&1)
if grep -qx "target: $(cd "$W/work" && pwd -P)" <<< "$OUT"; then ok "check: from a subfolder, with no argument, the target is the project root"; else bad "check: the target is not the project root: $(head -3 <<< "$OUT")"; fi
# the skill runs the check first and shows the dry run before it delivers
ORDER=$(grep -oE 'check\.py"$|--dry-run$|--force$' .claude-plugin/skills/install/SKILL.md | tr '\n' ' ')
if [ "$ORDER" = 'check.py" --dry-run --force ' ]; then ok "the skill checks, shows the dry run, then delivers"; else bad "the skill's commands are not check, dry run, deliver: $ORDER"; fi
if python3 -I - <<'PY'
import json, sys
q = json.load(open("config/quality.json")); g = ".claude-plugin/**"
sys.exit(not all(g in l for l in (q["surface"]["runtime_surface"], q["planning"]["governed_paths"], q["planning"]["gate_inputs"], q["documentation"]["exclusions"])))
PY
then ok ".claude-plugin/** is governed, on the runtime surface, never documentation"; else bad ".claude-plugin/** is missing from one of the four lists of config/quality.json"; fi
rm -rf "$W"
echo ""

if [ "$failures" -eq 0 ]; then
  echo "T3: ok — materialization surface closed (9 assertion groups)."
  exit 0
else
  echo "T3: FAIL — $failures assertion(s) failed." >&2
  exit 1
fi
