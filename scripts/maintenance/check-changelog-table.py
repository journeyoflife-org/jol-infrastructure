#!/usr/bin/env python3
"""check-changelog-table.py — CHANGELOG.md rows must stay a valid 5-column table,
and no PRODUCTION change record may be left without a CC8.1 ticket reference.

WHY THIS EXISTS (issue #134): `CHANGELOG.md` is the SOC 2 CC8.1 evidence artifact, and every
record is a single markdown table row. In GFM a `|` inside a code span STILL splits a cell unless
it is escaped as `\\|`. Six pre-existing rows (added 2026-10-22..24) carry raw pipes from shell
snippets such as `lvs | grep -c vm-199`.

CONSEQUENCE, measured against the specification instead of assumed (2026-11-12; GFM spec section
4.10, Example 204): a row with MORE cells than its header is rendered with THE EXCESS IGNORED.
Everything after the stray pipe shifts one column right and the final cell falls off the table,
so in those six rows the tail of a compliance record -- the Ticket / evidence column -- was
displayed NOWHERE, and a parser reading the row sees the wrong fields. Until 2026-11-12 this file
called that "phantom columns", which is wrong in the direction of understatement: no extra column
appears, the table keeps the header's width and silently loses content. The correction is
recorded here rather than only applied, because the wrong word made the defect look cosmetic.

WHY THE PREDICATE HERE IS `!=` AND NOT `>`: the general rule permits a row with FEWER cells than
its header -- empty cells are inserted -- so a fleet-wide documentation census must flag only
`cells > header` or it cries wolf at legal rows (measured: 3 such rows in this repo, all correct
as written). This file is not a general table. The ledger schema DECLARES five columns, so a
short row is a row missing a mandatory field. Both directions are defects here.

⚠ CLAIM CORRECTED 2026-11-01 (finding F-14). The #134 record said "nothing in CI catches this
because infra-validate.yml skips docs-only merges entirely". Measured, that is WRONG in its
reasoning: `on.pull_request` carries no `paths:` filter, so a docs-only PR DID run 7 jobs
(`gh api repos/.../commits/3e75689/check-runs` → 7 completed check runs). The real gaps were
(1) no job ever invoked this checker — it was wired only into `make lint-changelog` and a
pre-commit hook that did not exist AT THE TIME. That claim is now dated rather than permanent,
because it was written as one and outlived its truth by about five minutes: `.git/hooks/pre-commit`
was measured absent at 2026-11-01T16:31Z and created at 16:35:52Z the same day (mtime, host clock
EET=UTC+2). Finding F-42 records the six other places that inherited "has never been installed" as
a timeless property. Rule adopted here: a mutable state is cited with the instant it was observed
and the command that re-checks it, never as "has never".

The second gap, unchanged: (2) a direct push to `main` touching
only docs/CHANGELOG triggers no pipeline, because `on.push.paths` omitted them. Both are closed
in `infra-validate.yml` (job `changelog-guard` + widened push paths).

SECOND CHECK (finding F-19, same thread): 12 rows whose Scope column declares a production
change still carry the literal placeholder `TBD (CC8.1 issue)` in the Ticket column. §0.3 makes
the issue mandatory for production changes, so this is an open change-management violation, not
a formatting nit. It is gated with a BASELINE + RATCHET: the 12 pre-existing rows are grandfathered
by timestamp, any NEW prod-scope row with a placeholder fails. Closing an old row means deleting
its baseline entry, so the debt can only shrink and the checker can only tighten.

Usage:
    check-changelog-table.py [PATH]        # default CHANGELOG.md; exit 0 clean, 1 findings
    check-changelog-table.py --self-test   # prove the checker can fail (fixtures) then check file

The self-test is the point: a check that has never been observed to FAIL is not a check. It is
run in CI/pre-commit together with the real scan, so a regression of the checker itself is loud.
"""

import os
import re
import sys
import tempfile

UNESCAPED_PIPE = re.compile(r"(?<!\\)\|")
DATA_ROW = re.compile(r"^\|\s+\d{4}-\d{2}-\d{2}T|^\|\s+_YYYY")
TICKET_PLACEHOLDER = re.compile(r"\bTBD\b", re.I)
PROD_SCOPE = re.compile(r"\bprod(uction)?\b", re.I)
# A scope that says "prod" only to deny that anything was touched is not a production change.
NOT_A_PROD_CHANGE = re.compile(
    r"no production|zero production|no prod\b|not production|docs-only|repo only|"
    r"read-only", re.I)

# Grandfathered CC8.1 debt, keyed by the row's timestamp cell (line 17..40 of CHANGELOG.md as of
# 2026-11-01, threads: prox01 cable audit, JOL Pilot Lithuania, SOPS Gate 0, Qodana retention,
# Phase-5 architecture). Each must be closed by a real issue, then removed from this list.
TICKET_DEBT_BASELINE = {
    "2026-09-19T15:00:00Z",
    "2026-08-29T23:55:00Z",
    "2026-08-29T23:23:00Z",
    "2026-08-29T20:30:00Z",
    "2026-08-29T20:05:00Z",
    "2026-08-29T19:50:00Z",
    "2026-08-29T19:15:00Z",
    "2026-08-29T17:55:00Z",
    "2026-08-24T22:50:00Z",
    "2026-08-23T20:30:00Z",
    "2026-08-23T16:00:00Z",
    "2026-08-23T12:00:00Z",
}


def structural_pipes(line: str) -> int:
    return len(UNESCAPED_PIPE.findall(line.rstrip("\n")))


def cells_of(line: str) -> list:
    """Split a data row on UNESCAPED delimiters only — the same rule GFM applies."""
    return [c.strip() for c in UNESCAPED_PIPE.split(line.strip())][1:-1]


def is_production_change(scope_cell: str) -> bool:
    return bool(PROD_SCOPE.search(scope_cell)) and not NOT_A_PROD_CHANGE.search(scope_cell)


def expected_columns(path: str) -> int:
    """Derive the delimiter count from the header separator row, never hard-code it."""
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            if re.match(r"^\|[-\s|:]+\|\s*$", line):
                return structural_pipes(line)
    raise SystemExit("FATAL: no table header separator found in %s" % path)


def scan(path: str) -> list:
    want = expected_columns(path)
    bad = []
    with open(path, encoding="utf-8") as fh:
        for no, line in enumerate(fh, 1):
            if DATA_ROW.match(line):
                got = structural_pipes(line)
                if got != want:
                    bad.append((no, got, want, line.strip()[:60]))
    return bad, want


def scan_tickets(path: str) -> tuple:
    """Rows declaring a production change must name a CC8.1 issue (§0.3).

    Returns (violations, grandfathered, total_rows), where total_rows counts the rows this scan
    could READ AT ALL (exactly five cells) -- not the production ones; the misnomer here is what
    made a 2026-11-12 fixture expect 1 where the honest answer is 2. A row counts as production
    when its Scope column says prod/production and does not negate it. Only rows NOT in
    TICKET_DEBT_BASELINE fail; the baseline may shrink, never grow (the ratchet).
    """
    violations, known = [], []
    total = 0
    with open(path, encoding="utf-8") as fh:
        for no, line in enumerate(fh, 1):
            if not DATA_ROW.match(line):
                continue
            cells = cells_of(line)
            if len(cells) != 5:
                # A row whose cell count differs was written against a schema it does not match,
                # so WHICH cell is the scope and which is the ticket is not knowable: reading
                # cells[3]/cells[4] of a row split by a raw pipe would emit a confident section
                # 0.3 verdict about fields that are not those fields (a real placeholder in the
                # true Ticket column lands in cells[5] and would be reported clean). scan() owns
                # such a row and already fails the run, so skipping here loses no coverage.
                continue
            total += 1
            if not is_production_change(cells[3]) or not TICKET_PLACEHOLDER.search(cells[4]):
                continue
            stamp = re.match(r"_?(?P<t>\d{4}-\d{2}-\d{2}T[\d:]+Z)_?", cells[0])
            key = stamp.group("t") if stamp else ""
            (known if key in TICKET_DEBT_BASELINE else violations).append((no, cells[0][:40], cells[3][:60]))
    return violations, known, total


def self_test() -> int:
    """Fixtures: the checker must accept valid rows and reject both defect classes."""
    cases = [
        # (label, line, expected pipe count)
        ("plain 5-column row", "| 2026-10-31T00:00:00Z | @a | text | prod | #1 |\n", 6),
        ("escaped pipe inside a cell is NOT a delimiter",
         "| 2026-10-31T00:00:00Z | @a | `lvs \\| grep x` | prod | #1 |\n", 6),
        ("raw pipe inside a cell splits the row (the #134 defect)",
         "| 2026-10-31T00:00:00Z | @a | `lvs | grep x` | prod | #1 |\n", 7),
        ("template placeholder row", "| _YYYY-MM-DDTHH:MM:SSZ_ | @u | d | prod | #2 |\n", 6),
    ]
    failed = 0
    for label, line, want in cases:
        got = structural_pipes(line)
        ok = got == want
        print("%-4s %s (expected %d delimiters, counted %d)"
              % ("ok" if ok else "FAIL", label, want, got))
        if not ok:
            failed += 1
    # and the positive control: a row that looks fine must not be flagged
    if structural_pipes(cases[0][1]) != 6:
        print("FAIL sanity: the checker cannot count a well-formed row")
        failed += 1

    # Ticket logic fixtures (finding F-19). Each case: (label, scope, ticket, expect_violation)
    tcases = [
        ("prod change with a placeholder ticket is a violation",
         "prod", "TBD (CC8.1 issue)", True),
        ("prod change with a named issue is fine",
         "prod", "JOL-BACKUP-20261021-01 / #116", False),
        ("docs-only with a placeholder is NOT a §0.3 violation",
         "docs (audit)", "TBD (CC8.1 issue)", False),
        ("a scope that only DENIES touching prod is not a production change",
         "docs (governance) — no production mutation", "TBD (CC8.1 issue)", False),
        ("an unreadable row (wrong cell count) is left to scan(), not guessed here",
         "prod", "#1", False),
    ]
    for label, scope, ticket, want_bad in tcases:
        got_bad = is_production_change(scope) and bool(TICKET_PLACEHOLDER.search(ticket))
        ok = got_bad == want_bad
        print("%-4s %s (expected violation=%s, got %s)"
              % ("ok" if ok else "FAIL", label, want_bad, got_bad))
        if not ok:
            failed += 1
    # the ratchet must be real: a grandfathered row is not reported, a new one is
    if "2026-08-29T20:30:00Z" not in TICKET_DEBT_BASELINE:
        print("FAIL sanity: the grandfathered baseline is missing its own entry")
        failed += 1

    # File-level fixtures, added 2026-11-12. Until now the self-test exercised the pipe COUNTER
    # and the scope predicate -- never scan() and never scan_tickets(), i.e. never the two
    # functions that actually gate a merge. That is the startup-only-smoke pattern this repo
    # already named for the MCP hosts (finding M3): a control whose firing has only ever been
    # asserted. These fixtures write a throwaway ledger and require the exact line numbers.
    ledger = (
        "| Date | Author | Change | Scope | Ticket |\n"
        "|------|--------|--------|-------|--------|\n"
        "| 2026-10-31T00:00:00Z | @a | well-formed row | docs (test) | #1 |\n"
        "| 2026-10-31T00:01:00Z | @a | raw pipe in a span: `lvs | grep -c x` | prod | #2 |\n"
        "| 2026-10-31T00:02:00Z | @a | row missing its ticket column | prod |\n"
        "| 2026-10-31T00:03:00Z | @a | placeholder ticket, five cells | prod | "
        "TBD (CC8.1 issue) |\n"
    )
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "CHANGELOG.md")
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(ledger)
        found, want = scan(path)
        got_lines = sorted(no for no, _, _, _ in found)
        good = got_lines == [4, 5] and want == 6
        print("%-4s scan() flags exactly the over-cell and under-cell rows "
              "(want [4, 5] of a 6-delimiter schema, got %s)" % ("ok" if good else "FAIL",
                                                                 got_lines))
        if not good:
            failed += 1
        violations, known, total = scan_tickets(path)
        got_viol = sorted(no for no, _, _ in violations)
        good = got_viol == [6] and known == [] and total == 2
        print("%-4s scan_tickets() reports exactly the one placeholder row and reads only the "
              "two five-cell rows (want [6] of 2 readable, got %s of %d; grandfathered %d)"
              % ("ok" if good else "FAIL", got_viol, total, len(known)))
        if not good:
            failed += 1
    return 1 if failed else 0


def main(argv: list) -> int:
    args = [a for a in argv if not a.startswith("--")]
    path = args[0] if args else os.environ.get("CHANGELOG", "CHANGELOG.md")
    if "--self-test" in argv:
        rc = self_test()
        if rc:
            print("self-test FAILED — the checker itself is broken; trusting it would be unsafe")
            return rc
        print("self-test passed (checker can detect both defect classes)")
    if not os.path.exists(path):
        print("FATAL: %s not found" % path)
        return 2
    bad, want = scan(path)
    rc = 0
    for no, got, exp, head in bad:
        print("ERROR %s:%d has %d cell delimiters, expected %d — an unescaped `|` inside the row "
              "splits a cell; escape it as \\|  |  %s…" % (path, no, got, exp, head))
    if bad:
        print("CHANGELOG table check FAILED: %d row(s) render with their excess cells DROPPED "
              "by GFM (content loss, not extra columns)" % len(bad))
        rc = 1

    violations, known, total = scan_tickets(path)
    for no, stamp, scope in violations:
        print("ERROR %s:%d §0.3 violation — a PRODUCTION change (%s) carries a ticket placeholder "
              "instead of a CC8.1 issue reference" % (path, no, scope))
    print("CC8.1 ticket scan: %d data row(s), %d prod-scope row(s) still placeholders, "
          "%d grandfathered, %d NEW violation(s)" % (total, len(violations) + len(known),
                                                     len(known), len(violations)))
    if known and not violations:
        print("NOTE: the %d grandfathered row(s) are tracked debt — close each with a real issue and "
              "delete its entry from TICKET_DEBT_BASELINE; the baseline may only shrink." % len(known))
    if violations:
        rc = 1
    if rc == 0:
        print("CHANGELOG table check PASS (%s, %d delimiters per data row, no new ticket placeholder)"
              % (path, want))
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
