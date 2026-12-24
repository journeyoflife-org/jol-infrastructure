#!/usr/bin/env bash
# Codified administration of the `protect-main` ruleset on
# journeyoflife-org/jol-infrastructure.
#
# WHY A SCRIPT AND NOT A CONSOLE CLICK. The ruleset is not managed by Terraform anywhere in the
# org (verified by code search for github_repository_ruleset / github_branch_protection_v3_rule:
# no matches). It was created imperatively, so the only durable record of its intended shape is
# this file. Editing it in the web UI leaves the estate with no diff, no review and no rollback.
#
# DRY RUN BY DEFAULT. APPLY=1 is required to write, exactly as in the repo's other gated
# maintenance scripts, so an accidental invocation cannot change an org setting.
#
# Ref: changes/CHG-org-protect-main-drop-codeql.md, ADR-012 (PR !314), issue #200.
#
# Measured API behaviour (2026-12-12 ruleset, tested 2026-12-24):
#   * updates require PUT; PATCH on the ruleset path returns 404 Not Found, not 405,
#     so an unsupported verb looks identical to a missing ruleset.
#   * the write body must be the COMPLETE object; omitting rules deletes all protection.
#   * removing the CodeQL entry did NOT clear mergeable_state=blocked; the record in
#     changes/ documents the falsified hypothesis and the rollback.
set -uo pipefail

REPO="${REPO:-journeyoflife-org/jol-infrastructure}"
RULESET_NAME="${RULESET_NAME:-protect-main}"
APPLY="${APPLY:-0}"
ROLLBACK_FILE="${ROLLBACK_FILE:-}"
# Space-separated RULE TYPES to delete outright (e.g. "code_scanning code_quality").
# Empty means the default forward action: strip only the CodeQL entry from code_scanning.
# The distinction matters experimentally: removing one tool from a rule does not test whether
# the RULE blocks, which is exactly the mistake made on 2026-12-24 and recorded in
# changes/CHG-org-protect-main-drop-codeql.md section 9.
DROP_RULES="${DROP_RULES:-}"
# Space-separated pull_request PARAMETERS to switch off, leaving the rule itself in place so the
# "require a pull request before merging" requirement survives. Deleting the whole pull_request rule
# would additionally permit direct pushes to main, which is a far larger change than the one being
# tested and is deliberately not offered here.
PR_FLAGS_OFF="${PR_FLAGS_OFF:-}"

gh api user --jq .login >/dev/null 2>&1 || { echo "ABORT: gh not authenticated" >&2; exit 2; }

# --- resolve the ruleset id by NAME, never by a hardcoded number -------------
# An id baked into a script is stale the moment anyone recreates the ruleset,
# and a PATCH against the wrong id silently edits a different repository.
RS_ID="$(gh api "repos/$REPO/rulesets" --jq ".[] | select(.name==\"$RULESET_NAME\") | .id" 2>/dev/null | head -1)"
if [[ -z "$RS_ID" ]]; then
    printf 'ABORT: no ruleset named %s in %s\n' "$RULESET_NAME" "$REPO" >&2
    exit 2
fi
echo "ruleset: $RULESET_NAME id=$RS_ID repo=$REPO"

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
gh api "repos/$REPO/rulesets/$RS_ID" > "$TMP/current.json" || { echo "ABORT: cannot read ruleset" >&2; exit 2; }
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
# The snapshot must OUTLIVE $TMP, which the EXIT trap deletes. Printing "keep this snapshot for
# rollback" for a path that no longer exists minutes later is worse than having no artefact at all
# (measured 2026-12-24: both rollback and apply printed paths under /tmp/tmp.* that the trap removed).
SNAP_DIR="${SNAP_DIR:-$HOME/.local/share/jol-ruleset-snapshots}"
mkdir -p "$SNAP_DIR" || { echo "ABORT: cannot create $SNAP_DIR" >&2; exit 2; }
SNAP="$SNAP_DIR/protect-main-$STAMP.json"
cp "$TMP/current.json" "$SNAP"
chmod 600 "$SNAP"
echo "snapshot saved (persistent, mode 600): $SNAP"

if [[ -n "$ROLLBACK_FILE" ]]; then
    [[ -r "$ROLLBACK_FILE" ]] || { echo "ABORT: rollback file unreadable" >&2; exit 2; }
    SRC="$ROLLBACK_FILE"
    MODE="ROLLBACK (restore supplied snapshot verbatim)"
else
    SRC="$TMP/current.json"
    if [[ -n "${PR_FLAGS_OFF// /}" ]]; then
        MODE="FORWARD (switch off pull_request flags: ${PR_FLAGS_OFF})"
    elif [[ -n "${DROP_RULES// /}" ]]; then
        MODE="FORWARD (drop whole rules: ${DROP_RULES})"
    else
        MODE="FORWARD (drop CodeQL entry from code_scanning)"
    fi
fi

# --- build the desired body ---------------------------------------------------
# PUT/PATCH on a ruleset requires the WHOLE object: a partial body 422s, and
# omitting `rules` would delete every rule. So we read, mutate minimally, and
# write back only the fields the write endpoint accepts.
if ! python3 - "$SRC" "$TMP/body.json" "$MODE" "$DROP_RULES" "$PR_FLAGS_OFF" <<'PY'
import json, sys, pathlib
src, dst, mode = sys.argv[1], sys.argv[2], sys.argv[3]
drop = set((sys.argv[4] if len(sys.argv) > 4 else "").split())
flags_off = set((sys.argv[5] if len(sys.argv) > 5 else "").split())
d = json.loads(pathlib.Path(src).read_text())

body = {
    "name": d["name"],
    "target": d["target"],
    "enforcement": d["enforcement"],
    "conditions": d.get("conditions"),
    "bypass_actors": d.get("bypass_actors") or [],
    "rules": [],
}
if body["conditions"] is None:
    body.pop("conditions")

removed = 0
for r in d.get("rules") or []:
    if mode.startswith("ROLLBACK"):
        body["rules"].append(r)
        continue
    if r.get("type") == "pull_request" and flags_off:
        p = r.get("parameters") or {}
        unknown = flags_off - set(p)
        if unknown:
            # Writing a flag name that does not exist would silently no-op and the experiment
            # would read as a negative result while having changed nothing.
            print("ABORT: unknown pull_request parameter(s):", sorted(unknown))
            print("        available:", sorted(p))
            sys.exit(5)
        r = dict(r)
        r["parameters"] = dict(p, **{k: False for k in flags_off})
        print("  pull_request flags forced off:", sorted(flags_off))
        body["rules"].append(r)
        continue
    if r.get("type") in drop:
        print("  DROP whole rule:", r.get("type"))
        continue
    if r.get("type") == "code_scanning" and not flags_off and not drop:
        # Guarded so modes stay exclusive. Without this, a PR_FLAGS_OFF run also stripped the
        # CodeQL entry (measured in the 2026-12-25 dry run), which would have changed two things
        # at once and made any result unattributable.
        tools = (r.get("parameters") or {}).get("code_scanning_tools") or []
        keep = [t for t in tools if t.get("tool") != "CodeQL"]
        removed = len(tools) - len(keep)
        if not keep:
            # Dropping the last tool would leave an empty rule that GitHub either
            # rejects or treats as "require nothing"; the honest output is to remove
            # the rule entirely and SAY SO rather than emit a vacuous requirement.
            print("  NOTE: code_scanning held only CodeQL; removing the whole rule")
            continue
        r = dict(r)
        r["parameters"] = dict(r["parameters"], code_scanning_tools=keep)
        body["rules"].append(r)
    else:
        body["rules"].append(r)

if not body["rules"]:
    print("ABORT: computed an empty ruleset - refusing to strip all protection")
    sys.exit(3)

pathlib.Path(dst).write_text(json.dumps(body))
print("mode          :", mode)
print("rules written :", [x.get("type") for x in body["rules"]])
print("CodeQL entries removed:", removed)
print("whole rules dropped  :", sorted(drop) or "none")
print("pr flags forced off  :", sorted(flags_off) or "none")
for x in body["rules"]:
    if x.get("type") == "code_scanning":
        for t in x["parameters"]["code_scanning_tools"]:
            print("   remaining tool:", t.get("tool"))
PY
then
    echo "ABORT: body construction refused" >&2
    exit 1
fi

# --- guard: never ship a ruleset that lost protection by accident -------------
if ! python3 - "$TMP/current.json" "$TMP/body.json" <<'PY'
import json, pathlib, sys
a = json.loads(pathlib.Path(sys.argv[1]).read_text())
b = json.loads(pathlib.Path(sys.argv[2]).read_text())
ta = {r.get("type") for r in a.get("rules") or []}
tb = {r.get("type") for r in b.get("rules") or []}
lost = ta - tb
ok = {"deletion", "non_fast_forward", "required_linear_history", "required_signatures",
      "pull_request", "required_status_checks", "code_scanning", "code_quality", "update"}
print("rule types before:", sorted(ta))
print("rule types after :", sorted(tb))
print("dropped rule types:", sorted(lost) or "none")
must = {"deletion", "non_fast_forward", "required_signatures", "pull_request",
        "required_status_checks"}
missing = must - tb
if missing:
    print("REFUSING: protection lost:", sorted(missing))
    sys.exit(4)
print("core protection intact:", sorted(must & tb))
PY
then
    echo "ABORT: protection-loss guard tripped - refusing to write a weaker ruleset" >&2
    exit 1
fi

if [[ "$APPLY" != "1" ]]; then
    echo "DRY RUN: no write performed. Set APPLY=1 to submit."
    exit 0
fi

echo "applying..."
# PUT, not PATCH: the ruleset update endpoint accepts PUT only, and GitHub answers an
# unsupported method on a valid path with 404 (measured 2026-12-24), which reads like a
# missing ruleset rather than a wrong verb. PUT also requires the COMPLETE object - a
# partial body 422s, and omitting `rules` would delete every rule.
if ! gh api -X PUT "repos/$REPO/rulesets/$RS_ID" --input "$TMP/body.json" \
        > "$TMP/resp.json" 2>"$TMP/err.txt"; then
    echo "ABORT: PUT failed:"; cat "$TMP/err.txt"
    exit 1
fi
echo "  written; reading back"
gh api "repos/$REPO/rulesets/$RS_ID" --jq '[.rules[] | select(.type=="code_scanning") | .parameters.code_scanning_tools[].tool] | "  tools now: \(.)"'
gh api "repos/$REPO/rulesets/$RS_ID" --jq '"  rule types now: \([.rules[].type])"'
gh api "repos/$REPO/rulesets/$RS_ID" --jq '"  enforcement=\(.enforcement) rules=\([.rules[].type]|length)"'
gh api "repos/$REPO/rulesets/$RS_ID" --jq '"  pull_request now: \([.rules[] | select(.type=="pull_request") | {approvals: .parameters.required_approving_review_count, threads: .parameters.required_review_thread_resolution, extra_unattributed: .parameters.require_extra_approval_for_unattributed_changes, last_push: .parameters.require_last_push_approval}])"'
printf 'keep this snapshot for rollback: %s\n' "$SNAP"
