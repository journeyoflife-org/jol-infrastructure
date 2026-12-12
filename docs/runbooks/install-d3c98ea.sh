#!/usr/bin/env bash
# =============================================================================
# install-d3c98ea.sh — Rev 8.  Reviewed tools commit d021ec1 (base d3c98ea), branch fix/disk-identity-d3c98ea.
#
# Rev 8 (2026-11-07): release pin moved from d3c98ea to d021ec1 because d3c98ea's
# physical_disk_of could not resolve a disk on this host (it handed lsblk a bare name,
# which exits 32; and for a dm-crypt holder it returned the mapper itself, so the
# off-disk gate PASSED on a string that is not a disk). New manifest and a NEW stage
# directory, so the previously staged set cannot be mistaken for this revision's.
#
# Same revision, lint cleanup forced by the repo's own pre-commit shellcheck hook (it
# does lint docs/*.sh): three chained die calls were unreachable after the first, two
# `A && B || C` forms are not if-then-else, and two locals in capture_parity were never
# read. Behaviour-preserving; the digests and every check above are unchanged.
#
# Rev 7 (2026-11-07, measured on a real root run at 19:08:16Z): capture_parity() parsed
# manifest.txt row-agnostically, so the capture tool's own metadata TRAILER
# (capture-completed=, host=, bin_dir=, installer=) was counted as four extra rows.
# `checked` reached 10 and every capture the tool writes — all four on this host, from
# 13:59Z onward — failed "six-name capture must yield six rows", aborting check 4 before
# the gate. Rev 6's refusal of unknown row kinds is kept: only the four known trailer
# keys are skipped, and only when the row has no kind field at all.
#
# Rev 5 failed on a real run and lied about it. Three defects, all confirmed:
#
#  1. rc PROPAGATION. `if ! sudo bash "$PART1"; then rc=$?` reads `$?` AFTER the `!`
#     negation, which is always 0. Measured: "inner rc seen after ! = 0". Your run died
#     in check 2 and printed "STOPPED … rc=0" and then exited 0 — a wrapper that reports
#     success on failure is worse than no wrapper. Both branches now capture rc directly.
#
#  2. GIT AS ROOT ON AN OWNER-FOREIGN CHECKOUT. Root refused the jol-owned delivery repo
#     (safe.directory protection) and my check reported "commit not in repository" —
#     conflating REPOSITORY ACCESS FAILURE with ABSENCE OF A COMMIT. Those are different
#     findings with different fixes, and the first one must never be read as the second.
#     Repository inspection and blob export now run AS THE CHECKOUT OWNER via sudo -u, so
#     no ownership exception is needed and root's GLOBAL git config is not modified.
#
#  3. THE INSTALLER'S OWN GUARD IS INERT IN A STAGED LAYOUT. install-workstation-scripts.sh
#     resolves its repo root with `git rev-parse --show-toplevel`; in /usr/local/src/… that
#     is empty, so HEADHASH is empty, dirty_verdict returns NOT_IN_GIT, and the case body is
#     a single NOTE: "parity will be checked against the worktree only" — then it proceeds.
#     The tool's own comment warns that "a guard that reports 'cannot check' for every file
#     is indistinguishable from a guard that passes". So staging buys TOCTOU safety and pays
#     away the dirty-source check. Rev 6 pays it back: it asserts staged bytes == pinned blob
#     identities BEFORE the installer runs, and compares installed files against those
#     verified root-owned copies at the end.
#
# Also fixed: `git status --porcelain` returning empty stdout on FAILURE used to read as a
# clean worktree. Exit status is now checked before stdout is interpreted.
# =============================================================================
set -uo pipefail

C=d021ec140dc1074a1724c5b3cc0bf62dff954534
D=${DELIVERY_DIR:-/opt/jol/repos/jol-infrastructure/.staging/wt-diskid}
M=${MANIFEST_PATH:-/opt/jol/delivery/MANIFEST-d021ec1.sha256}
S=${STAGE_DIR:-/usr/local/src/jol-home-diskid-d021ec1}
BIN=${BIN_DIR:-/usr/local/bin}
CAPROOT=${CAPTURE_ROOT:-/var/backups/jol-workstation}
REHEARSE=${REHEARSAL:-0}          # 1 = no sudo, temp targets; NEVER for a real install
if [ "${REHEARSAL:-0}" = 1 ]; then OWNARG=(); OWNARGF=(); else OWNARG=(-o root -g root); OWNARGF=(-o root -g root); fi
PATHS=(
  scripts/maintenance/install-workstation-scripts.sh
  scripts/maintenance/capture-installed-workstation-scripts.sh
  scripts/maintenance/fix-jol-backup-mount.sh
  scripts/maintenance/backup-workstation-home.sh
  scripts/maintenance/provision-jolhome-disk.sh
  scripts/maintenance/migrate-home-to-jolhome.sh
  scripts/maintenance/record-jolhome-custody.sh
  scripts/maintenance/benchmark-jolhome-writes.sh
)
PAIRS=(
  "fix-jol-backup-mount.sh|jol-fix-backup-mount.sh"
  "backup-workstation-home.sh|jol-backup-home.sh"
  "provision-jolhome-disk.sh|jol-provision-home-disk.sh"
  "migrate-home-to-jolhome.sh|jol-migrate-home.sh"
  "record-jolhome-custody.sh|jol-record-custody.sh"
  "benchmark-jolhome-writes.sh|jol-write-bench.sh"
)
CAPTOOL_REL=scripts/maintenance/capture-installed-workstation-scripts.sh
INSTOOL_REL=scripts/maintenance/install-workstation-scripts.sh
WORK=$(mktemp -d); chmod 700 "$WORK"
say()  { printf '[%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
die()  { printf 'ABORT: %s\n' "$*" >&2; exit 1; }
as_root() { if [ "$REHEARSE" = 1 ]; then "$@"; else sudo "$@"; fi; }
# git, run as whoever owns the checkout. Root's global config is never touched.
owner() { stat -c '%U' "$1"; }
GIT_OWNER=""
gito() { # <repo> <args...> — repository inspection/export as the checkout owner
  local repo=$1; shift
  if [ "$REHEARSE" = 1 ] || [ "$(id -un)" = "$GIT_OWNER" ]; then
    git -C "$repo" "$@"
  else
    as_root -u "$GIT_OWNER" git -C "$repo" "$@"
  fi
}

run_logged() { local label=$1 out=$2; shift 2
  say "--- $label"
  "$@" > "$out" 2>&1
  local rc=$?
  cat "$out"
  say "[$label] exit=$rc"
  return "$rc"
}

# --------------------------------------------------------------------------
# CHECK 1 — repository ACCESS, before anything asks whether a commit exists.
# --------------------------------------------------------------------------
say "check 1: repository access as the checkout owner"
GIT_OWNER=$(owner "$D/.git") || die "cannot stat the checkout owner at $D/.git"
say "  checkout owner: $GIT_OWNER (this shell: $(id -un))"
gito "$D" rev-parse --git-dir > "$WORK/access" 2>&1
arc=$?
if [ "$arc" -ne 0 ]; then
  printf '  %s\n' "$(cat "$WORK/access")"
  # ONE die, not three: die() exits, so every statement after the first in this block was
  # dead code and the operator read only the first line of a three-line reason.
  die "REPOSITORY ACCESS FAILURE (rc=$arc) — not a missing commit. git will not operate on a
  checkout owned by '$GIT_OWNER' from this context. Do NOT add a global safe.directory
  exception; the fix applied here is to run git as the owner (sudo -u $GIT_OWNER)."
fi
say "  access OK: git will operate on this checkout"

# now the commit itself, as a SEPARATE question with a separate message
gito "$D" rev-parse --verify -q "$C^{commit}" > "$WORK/commit" 2>&1
crc=$?
if [ "$crc" -ne 0 ]; then
  printf '  %s\n' "$(cat "$WORK/commit")"
  die "COMMIT $C IS NOT PRESENT in this checkout (rc=$crc). Access is fine; the revision is not.
  Do not proceed and do not substitute another revision."
fi
say "  commit $C present"

# status: only interpret stdout when the command SUCCEEDED
gito "$D" status --porcelain > "$WORK/status" 2>&1
src=$?
if [ "$src" -ne 0 ]; then
  printf '  %s\n' "$(cat "$WORK/status")"
  die "git status FAILED (rc=$src). Empty stdout from a failed command is NOT a clean worktree."
fi
[ "$src" -eq 0 ] || die "git status rc=$src"
if [ -s "$WORK/status" ]; then
  printf '  %s\n' "$(head -3 "$WORK/status")"
  die "delivery worktree is dirty ($(wc -l < "$WORK/status") paths); refusing to stage"
fi
say "  worktree clean (status rc=0 and stdout empty — both verified)"

# --------------------------------------------------------------------------
# CHECK 2 — full manifest against the FULL delivery tree (19 lines / 18 files)
# --------------------------------------------------------------------------
run_logged "check 2 manifest-vs-full-delivery-tree" "$WORK/c2" \
  bash -c "cd '$D' && sha256sum -c '$M'" || die "check 2 failed"
say "  OK lines: $(grep -c ': OK$' "$WORK/c2") of $(grep -cE '^[0-9a-f]{64}  ' "$M")"

# --------------------------------------------------------------------------
# CHECK 3 — root stages eight into a PRIVATE ROOT-OWNED dir, verified against
#           the pinned BLOB IDENTITIES (sha1 of the commit's object) first.
# --------------------------------------------------------------------------
as_root install -d "${OWNARG[@]}" -m 700 "$S" || die "cannot create $S"
say "check 3: staging eight approved scripts into $S (700 root:root)"
nblob=0
for p in "${PATHS[@]}"; do
  [ -f "$D/$p" ] || die "source file missing: $p"
  as_root install -D "${OWNARGF[@]}" -m 755 "$D/$p" "$S/$p" || die "staging failed: $p"
  gito "$D" cat-file blob "$C:$p" > "$WORK/b" || die "blob export failed for $p"
  [ -s "$WORK/b" ] || die "blob EMPTY for $p — hashing it would certify the empty string"
  blob_id=$(gito "$D" rev-parse -q --verify "$C:$p") || die "no blob id for $p at $C"
  [ ${#blob_id} -eq 40 ] || die "malformed blob id for $p: $blob_id"
  stage_id=$(git hash-object "$S/$p")
  want=$(sha256sum "$WORK/b" | cut -d' ' -f1); got=$(sha256sum "$S/$p" | cut -d' ' -f1)
  { [ ${#want} -eq 64 ] && [ ${#got} -eq 64 ] && [ "$want" = "$got" ] && [ "$blob_id" = "$stage_id" ]; } \
    || die "STAGED COPY ≠ PINNED BLOB for $p (blob=$blob_id staged=$stage_id sha ${want:0:12}/${got:0:12})"
  nblob=$((nblob+1))
  printf '   BLOB-OK %-56s blob=%s sha=%s\n' "$p" "${blob_id:0:12}" "${got:0:12}"
done
[ "$nblob" -eq 8 ] || die "verified $nblob of 8 staged scripts against pinned blobs"

# Prove the installer's own guard is inert here, and say so rather than assume it.
say "  installer-guard status in the staged layout (measured, not assumed):"
( cd "$S" && git rev-parse --show-toplevel 2>&1 | head -1 ) | sed 's/^/     /' \
  | sed 's/fatal: not a git repository.*/NOT a git checkout -> dirty_verdict=NOT_IN_GIT -> installer prints a NOTE and PROCEEDS/'
say "   => the reviewed dirty-source check CANNOT see this layout. What replaces it is the"
say "      8/8 blob identity check above; final parity compares against $S, not $D."

# --------------------------------------------------------------------------
# CHECK 4 — capture + 6/6 parity (kind, digest, mode, owner) against live BIN
# --------------------------------------------------------------------------
capture_parity() {
  local dir=$1 n kind h mode owner rest checked=0 problems=0 f d o
  [ -r "$dir/manifest.txt" ] || { say "   PARITY: no manifest.txt"; return 2; }
  while read -r n kind h mode owner rest; do
    [ -n "$n" ] || continue
    # Skip the capture tool's metadata trailer, and ONLY those four keys. A line with a
    # kind field is a destination row; a key=value line with no kind field is capture
    # bookkeeping. Anything else still falls through to the refusal below, because a
    # row shape we do not recognise is exactly what parity must not wave through.
    if [ -z "$kind" ]; then
      case "$n" in
        capture-completed=*|host=*|bin_dir=*|installer=*) continue ;;
      esac
    fi
    checked=$((checked+1))
    if [ "$kind" = "PRESENT" ]; then
      [ -r "$dir/$n" ] || { say "   PARITY-FAIL $n recorded PRESENT, unreadable in capture"; problems=$((problems+1)); continue; }
      [ "sha256=$(sha256sum "$dir/$n" | cut -d' ' -f1)" = "$h" ] \
        || { say "   PARITY-FAIL $n capture copy ≠ its recorded digest"; problems=$((problems+1)); }
      if [ -r "$BIN/$n" ]; then
        f=$(sha256sum "$BIN/$n" | cut -d' ' -f1)
        [ "sha256=$f" = "$h" ] || { say "   PARITY-FAIL $n LIVE DRIFT vs capture"; problems=$((problems+1)); }
        d=$(stat -c '%a' "$BIN/$n"); [ "$d" = "${mode#mode=}" ] \
          || { say "   PARITY-FAIL $n live mode $d != recorded ${mode#mode=}"; problems=$((problems+1)); }
        o=$(stat -c '%U:%G' "$BIN/$n"); [ "$o" = "${owner#owner=}" ] \
          || { say "   PARITY-FAIL $n live owner $o != recorded ${owner#owner=}"; problems=$((problems+1)); }
      else say "   PARITY-FAIL $n recorded PRESENT, absent from $BIN"; problems=$((problems+1)); fi
    elif [ "$kind" = "ABSENT-PRE-INSTALL" ]; then
      if [ -e "$BIN/$n" ]; then say "   PARITY-FAIL $n recorded absent pre-install, now present"; problems=$((problems+1)); fi
    else say "   PARITY-FAIL $n unrecognised row kind [$kind] — refusing to assume it is fine"; problems=$((problems+1)); fi
  done < "$dir/manifest.txt"
  say "   parity rows examined: $checked"
  [ "$checked" -eq 6 ] || { say "   PARITY-FAIL six-name capture must yield six rows"; return 1; }
  [ "$problems" -eq 0 ] || { say "   PARITY: $problems problem(s)"; return 1; }
  say "   PARITY OK 6/6 (kind, digest, mode, owner) vs live $BIN"; return 0
}

CAP=""
for d in $(as_root ls -1d "$CAPROOT"/pre-install-* 2>/dev/null | sort -r); do
  [ -d "$d" ] || continue
  say "capture candidate: $d"
  run_logged "--verify" "$WORK/v" bash "$S/$CAPTOOL_REL" --verify "$d"
  vrc=$?
  grep -c '^DRIFT' "$WORK/v" | { read -r dr; [ "$dr" -eq 0 ] || say "   $dr live drift row(s): NOT reusable"; }
  if [ "$vrc" -eq 0 ] && ! grep -q '^DRIFT' "$WORK/v" && capture_parity "$d"; then
    CAP=$d; say "   REUSING $d"; break
  fi
done
if [ -z "$CAP" ]; then
  CAP="$CAPROOT/pre-install-$(date -u +%Y%m%dT%H%M%SZ)"
  say "creating fresh capture $CAP"
  run_logged "capture" "$WORK/cap" env DRY_RUN=0 CAPTURE_DIR="$CAP" BIN_DIR="$BIN" bash "$S/$CAPTOOL_REL" \
    || die "capture reported failure"
  [ -d "$CAP" ] || die "capture tool did not create $CAP"
  [ -e "$CAP/_CAPTURE_COMPLETE" ] || die "$CAP has no _CAPTURE_COMPLETE marker; an interrupted capture is not a rollback point"
  run_logged "verify fresh capture" "$WORK/v2" bash "$S/$CAPTOOL_REL" --verify "$CAP" || die "fresh capture failed --verify"
  grep -q '^DRIFT' "$WORK/v2" && die "fresh capture shows live DRIFT; refusing to trust it"
  capture_parity "$CAP" || die "fresh capture failed 6/6 parity"
fi
printf '%s\n' "$CAP" > "$WORK/cpath"
as_root install -m 600 "${OWNARG[@]}" "$WORK/cpath" /root/jol-capture-path || die "cannot record /root/jol-capture-path"
say "CAPTURE=$CAP"
say "ROLLBACK (verified, DRY_RUN=0 explicit):"
say "  sudo env DRY_RUN=0 bash -c 'c=\$(cat /root/jol-capture-path); $S/$CAPTOOL_REL --rollback \"\$c\"'"

# --------------------------------------------------------------------------
# CHECK 5 — dry survey must cover all six destinations
# --------------------------------------------------------------------------
run_logged "dry survey" "$WORK/survey" env DRY_RUN=1 BIN_DIR="$BIN" bash "$S/$INSTOOL_REL" \
  || die "dry survey exited non-zero"
miss=0
for pair in "${PAIRS[@]}"; do
  grep -q "${pair##*|}" "$WORK/survey" || { say "   SURVEY-GAP: ${pair##*|} not covered"; miss=$((miss+1)); }
done
[ "$miss" -eq 0 ] || die "survey covered $((6-miss)) of 6 destinations"
say "SURVEY COVERS 6/6 DESTINATIONS under $BIN"
grep -E 'target :|destination survey' "$WORK/survey" | sed 's/^/   /'

# --------------------------------------------------------------------------
# APPROVAL — reached only if every check above returned zero
# --------------------------------------------------------------------------
echo
say "All checks passed. Nothing has been installed."
[ "$REHEARSE" = 1 ] && say "(REHEARSAL=$REHEARSE — proceeding without the interactive gate)"
if [ "$REHEARSE" != 1 ]; then
  printf 'Type exactly YES to install the six scripts: '
  if ! read -r ANSWER < /dev/tty; then die "end of input at the approval gate — NOT installing"; fi
  [ "${ANSWER:-}" = "YES" ] || { printf 'echoing [%s] — expected literal YES. NOT installing.\n' "${ANSWER:-<empty>}"; exit 1; }
fi

run_logged "install" "$WORK/inst" env DRY_RUN=0 BIN_DIR="$BIN" bash "$S/$INSTOOL_REL"
irc=$?
if [ "$irc" -ne 0 ]; then
  say "installer exited $irc — partial state. Affected destinations are those without a digest-OK line above."
  say "Verified rollback point: $CAP"
  say "  sudo env DRY_RUN=0 bash -c 'c=\$(cat /root/jol-capture-path); $S/$CAPTOOL_REL --rollback \"\$c\"'"
  die "installation did not complete (rc=$irc)"
fi

# final parity: installed vs the VERIFIED ROOT-OWNED STAGED COPIES
ok=0; bad=""
for pair in "${PAIRS[@]}"; do
  src=${pair%%|*}; dst=${pair##*|}
  [ -s "$S/scripts/maintenance/$src" ] || die "staged reference vanished for $src"
  want=$(sha256sum "$S/scripts/maintenance/$src" | cut -d' ' -f1)
  got=$(sha256sum "$BIN/$dst" 2>/dev/null | cut -d' ' -f1)
  meta=$(stat -c '%a %U:%G' "$BIN/$dst" 2>/dev/null)
  if [ ${#want} -ne 64 ] || [ ${#got} -ne 64 ]; then bad="$bad EMPTY-DIGEST:$dst"; continue; fi
  [ "$want" = "$got" ] || { bad="$bad DIGEST-MISMATCH:$dst ${want:0:12}/${got:0:12}"; continue; }
  if [ "$REHEARSE" = 1 ]; then
    : # a rehearsal runs as uid 1000, so root:root cannot be asserted here
  else
    [ "$meta" = "755 root:root" ] || { bad="$bad META:$dst=$meta"; continue; }
  fi
  ok=$((ok+1)); printf '   INSTALLED-PARITY %-28s %s %s\n' "$dst" "${got:0:16}" "${meta:-n/a}"
done
if [ -n "$bad" ] || [ "$ok" -ne 6 ]; then say "FAILED PARITY:$bad (matched $ok of 6)"; die "final parity failed"; fi
say "SIX INSTALLED AND VERIFIED: 6/6 digests match the verified root-owned staged copies, mode 755 root:root"
rm -rf "$WORK"
