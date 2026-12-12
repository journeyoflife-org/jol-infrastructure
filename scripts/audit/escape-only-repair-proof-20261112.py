#!/usr/bin/env python3
r"""Escape-only repair proof, anchor-pairwise, pinned to a base commit (2026-11-12).

Promoted out of `.staging/` for the F-15 reason recorded in `docs/servers/pve-prod-hv01.md` and
`docs/audit/dirty-tree-classification.md` decision 4: `.gitignore:96` hides `.staging/`, so an
instrument that a change record cites is unresolvable on a fresh checkout and uncapturable by
`git add -A`. This path is not gitignored; it still needs `git add` by the landing commit, because
commit authority was never granted for this pass.

WHAT IT PROVES. Every Markdown table-row repair made in that pass was supposed to add NOTHING but a
backslash in front of an existing pipe — no text changed, no claim softened. Proving that is not the
same as asserting it, so this script compares, character by character, the row in the BASE COMMIT
with the row in the working tree.

WHY ANCHOR-PAIRWISE AND NOT WHOLE-FILE LINE-BY-LINE: two of the files that pass touched are dirty
from a CONCURRENT session, so base and worktree line numbers do not correspond. Zipping equal-length
line lists would compare unrelated rows and report the difference as a violation. Anchoring on a
substring present in both versions pairs the right lines even when the surrounding file moved.

WHY NOT `old == new.replace('\\|', '|')`: that normalisation also strips escapes that were ALREADY
present in the base, so it can report a difference for an edit that added nothing but backslashes.
The real case is the hv01 runbook's 2026-10-31 22:55Z row, whose base text already contained `\|`
inside prose. This was the claimed proof method in that runbook until 2026-11-12, when it was
withdrawn as invalid.

WHY TWO POINTERS AND NOT difflib OPCODES (measured 2026-11-12): the first version classified each
opcode and accepted only `insert` of pure backslashes. It FAILED a correct edit — escaping
`|| { log ABORT; exit 1; }` to `\|\| { ...` makes difflib emit a `replace` opcode (base `old[214:215]`
= '|' vs new[214:217] = '\\|\\') because it will not align two adjacent identical characters through
an insertion. Opcode tags cannot express "escape-only" for consecutive pipes. The consumer below can:
it consumes every character of `old` by strict equality (so nothing may be deleted, appended, or
mutated) and permits a character of `new` to be skipped ONLY when it is a backslash sitting
immediately before the pipe `old` is pointing at. Its 10 controls are the answer to the fact that
its first version falsely failed a correct repair: a comparator with no negative controls cannot
distinguish "everything is fine" from "I always say yes".

BASE PIN. The verdicts are about a specific pair of bytes, so the base is pinned to the commit the
pass was run against (`e68d22a`), not to a moving `HEAD`: once this work lands, `HEAD` would contain
the repaired rows and every case would report zero insertions, which is a vacuous green. Override
with `JOL_PROOF_BASE=<ref>` to re-certify against a different base.

Usage:
    python3 scripts/audit/escape-only-repair-proof-20261112.py
    JOL_PROOF_BASE=main python3 scripts/audit/escape-only-repair-proof-20261112.py
"""
import os
import subprocess
import sys

BASE = os.environ.get("JOL_PROOF_BASE", "e68d22a")

# (path, anchor substring identifying the row, expected verdict)
CASES = [
    ("docs/compliance/ai-services-audit-20260901.md", "**RESOLVED 2026-09-01**", "escape-only"),
    ("docs/compliance/evidence/change-record-pr-freeze-remediation-20260914.md",
     "grep patch-2", "escape-only"),
    ("docs/compliance/evidence/change-record-pr-freeze-remediation-20260914.md",
     'select(.user.login=="dependabot[bot]")', "escape-only"),
    ("docs/security/remediation-review-20260814.md", "log ABORT", "escape-only"),
    ("docs/security/remediation-review-20260814.md", "masks find errors", "escape-only"),
    ("docs/superpowers/specs/2026-09-12-org-dotgithub-design.md",
     "Public-exposure leak scan", "escape-only"),
    ("docs/runbooks/hv01-storage-backup-reconfiguration.md", "pipefail`-tainted", "escape-only"),
    ("docs/runbooks/hv01-storage-backup-reconfiguration.md", "accidental 6th column", "escape-only"),
    ("docs/runbooks/workstation-storage-990pro-home-migration.md", "nvme0n1p7", "escape-only"),
    # the two genuine base-era defects on the pbs01 host page
    ("docs/servers/pbs01.md", "2026-10-22 (grants)", "escape-only"),
    ("docs/servers/pbs01.md", "2026-10-22 (onboarding landed)", "escape-only"),
    # the "third instance" claimed during that session: it is NOT in the base commit, so it was
    # introduced and repaired inside one session and never published. See evidence section 26.
    ("docs/servers/pbs01.md", "Failure detected", "absent-in-head"),
]


def lines_with(text, needle):
    return [ln for ln in text.splitlines() if needle in ln]


def insert_only_backslashes(old, new):
    """True iff `new` is `old` with only '\' inserted immediately before a '|'"""
    i = j = inserted = 0
    while i < len(old) and j < len(new):
        if new[j] == old[i]:
            i += 1
            j += 1
        elif new[j] == "\\" and old[i] == "|":
            j += 1                      # the next `new` char must be the pipe `old` points at
            inserted += 1
        else:
            return False, (f"mutation at old[{i}]={old[i]!r} vs new[{j}]={new[j]!r} "
                           f"(only '\\|' escapes may be added)")
    if i != len(old):
        return False, f"{len(old) - i} character(s) of the base are missing from the worktree line"
    if j != len(new):
        return False, f"trailing content not derived from the base: {new[j:]!r}"
    if len(new) - len(old) != inserted:
        return False, f"length delta {len(new) - len(old)} != {inserted} escape backslash(es)"
    return True, f"{inserted} escape backslash(es) inserted"


def proof_self_test() -> int:
    """Positive/negative controls: the instrument must ACCEPT escapes and REJECT everything else.

    Without these, an rc=0 could equally mean "the comparator always says yes" -- the class of
    defect this thread has now caught four times (an equality verdict over operands that were
    never proven to be the right pair). Each fixture is the pair a repair would produce.
    """
    fixtures = [
        # (old, new, expected escape-only?, label)
        ("| a | `lvs | grep x` |", "| a | `lvs \\| grep x` |", True, "single raw pipe escaped"),
        ("| a | `|| true` |", "| a | `\\|\\| true` |", True, "CONSECUTIVE pipes (difflib said replace)"),
        ("| a | p |", "| a | p |", True, "identical line (zero insertions)"),
        ("| a | `x | y` |", "| a | `x | yz` |", False, "content ADDED inside a cell"),
        ("| a | `x | y` |", "| a | `x  y` |", False, "pipe DELETED (content loss)"),
        ("| a | `p` | q |", "| a | `p` |", False, "trailing cell removed"),
        ("| a | `x` |", "| a | \\X |", False, "backslash inserted before a NON-pipe"),
        ("| a | `p q` |", "| a | `p  q` |", False, "space substituted for a character"),
        ("| created | 2026-09-01 |", "| Created | 2026-09-01 |", False, "case of a word changed"),
    ]
    failed = 0
    for old, new, want, label in fixtures:
        got, why = insert_only_backslashes(old, new)
        ok = got == want
        if not ok:
            failed += 1
        print("%-4s control %-46s want escape-only=%-5s got=%-5s %s"
              % ("ok" if ok else "FAIL", label, want, got, "" if ok else "<- " + why))
    # and the arithmetic must be real: the delta it reports equals backslashes actually added
    got, why = insert_only_backslashes("| a | `x | y` |", "| a | `x \\| y` |")
    if not got or "1 escape" not in why:
        print(f"FAIL control counter: expected '1 escape backslash(es) inserted', got {why!r}")
        failed += 1
    else:
        print(f"ok   control counter                                      {why}")
    return 1 if failed else 0


def main() -> int:
    rc = proof_self_test()
    if rc:
        print("SELF-TEST FAILED - the comparator itself is untrustworthy; its verdicts below are void")
        return rc

    for path, needle, verdict in CASES:
        base = subprocess.run(["git", "show", f"{BASE}:{path}"], capture_output=True,
                              text=True)
        if base.returncode != 0:
            print(f"FAIL {path}: base {BASE} unreadable -- is the pin still valid?")
            return 1
        work = open(path, encoding="utf-8").read()
        hl, wl = lines_with(base.stdout, needle), lines_with(work, needle)
        label = f"{path.split('/')[-1]} [{needle[:28]}]"

        if verdict == "absent-in-head":
            if hl:
                print(f"FAIL {label}: expected 0 base matches, got {len(hl)}")
                rc = 1
            else:
                print(f"OK   {label}: absent in base {BASE}, {len(wl)} match(es) in worktree "
                      f"-> row was written and repaired inside one session (never published)")
            continue

        if len(hl) != len(wl) or not hl:
            print(f"FAIL {label}: base has {len(hl)} match(es), worktree {len(wl)} -- cannot pair")
            rc = 1
            continue
        for a, b in zip(hl, wl):
            ok, why = insert_only_backslashes(a, b)
            if ok:
                print(f"OK   {label}: escape-only ({why})")
            else:
                print(f"FAIL {label}: {why}")
                rc = 1

    print(f"PROOF PASS - every row repair this pass is insert-only-backslash against base {BASE}"
          if rc == 0 else "PROOF FAIL")
    return rc


if __name__ == "__main__":
    sys.exit(main())
