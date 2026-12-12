#!/usr/bin/env python3
r"""Fleet Markdown table-shape census (READ-ONLY), 2026-11-12.

Promoted out of `.staging/` for the reason this repository already records as F-15
(`docs/servers/pve-prod-hv01.md` "The proofs were not in the repository", and
`docs/audit/dirty-tree-classification.md` decision 4): `.gitignore:96` ignores `.staging/`, so an
instrument cited by a change record resolves to nothing on a fresh checkout, and a landing commit
made with `git add -A` cannot capture it. This path is not gitignored. It still needs `git add` by
the landing commit, because commit authority was never granted for this pass.

WHAT IT MEASURES. For every tracked Markdown file, find each pipe table, read the cell count of its
HEADER row, and compare each following row's cell count. Cell count uses the GFM rule that `\|` is
data and an unescaped `|` is a delimiter.

CONSEQUENCE, taken from the specification rather than from a renderer on this workstation (GFM spec
section 4.10, Example 204), because the first revision of this script said "renders as a phantom
column", and that is wrong in the direction of understatement:

  * MORE cells than the header  -> DEFECT. The excess cells are IGNORED, so the final written cell
    (in this fleet almost always the Evidence/Ticket citation) is displayed NOWHERE, and every cell
    after the stray pipe is read one column to the left by any table parser.
  * FEWER cells than the header -> LEGAL. GFM inserts empty cells. Reported separately; not a
    defect, and counting them as defects was the predicate error corrected on 2026-11-12.

BOTH HALVES WERE CONFIRMED AGAINST AN IMPLEMENTATION, not only the spec (measured 2026-11-12 by
`markdown_it` 3.0.0, `MarkdownIt("commonmark").enable("table")`, the one GFM-table renderer
installed here): a 3-column header with a 4-cell row emits exactly **3** `<td>` and the text after
the stray pipe is discarded, a 2-cell row under a 3-column header emits **3** `<td>` with the last
one empty, and `` `pvesm status \| grep pbs01` `` renders as one `<code>` element with the
backslash consumed. python-markdown (3.10.2 in the repo venv, 3.10.3 in the user-site install
`python3` resolves to — identical output on both) agrees on nothing but the cell count: it honours
the code span, so it renders the *author's* intent and is not a GFM witness.

WHAT IT DOES NOT DO (measured magnitude, 2026-11-12, so the limits are sized rather than asserted):
  * It is NOT fence-aware. Of 4 210 pipe rows in the corpus exactly **1** sits inside a ``` fence
    (`docs/compliance/evidence/incident-20260925-prox01-root-password-exposure.md:81`, a template
    row inside a fenced `markdown` block) and **0** header+separator tables start inside a fence, so
    today the denominator contains no example code. A runbook that later pastes an EXAMPLE table in
    a fence would be measured as if it were rendered prose.
  * It DOES enter tables whose header cells are all empty (`| | |` + `|---|---|`): 4 tracked files
    carry that form at line 3 and 18 data rows are graded against a nameless header. The header's
    cell COUNT is still a real invariant, but a column-count change in the first data row would be
    read as a defect of that row rather than as a header change. Pinned by a fixture in `FIXTURES`.

WHY THE PREDICATE IS `>` AND NOT `!=` HERE: this census scans documents that declare no schema to
it, so a short row may be legitimate authoring. `scripts/maintenance/check-changelog-table.py`
deliberately uses `!=` for CHANGELOG.md alone, because that ledger DECLARES five columns and a short
row there is a missing mandatory field. The two predicates differ on purpose; do not harmonise them.

This script is not wired into CI on purpose: a fleet-wide gate would fail on rows written by other
threads that this session cannot adjudicate, and any such gate needs its own debt baseline (§0.3).

Usage:
    python3 scripts/audit/doc-table-census-20261112.py                  # census over tracked .md
    python3 scripts/audit/doc-table-census-20261112.py FILE [FILE ...]  # same scan of given bytes
    python3 scripts/audit/doc-table-census-20261112.py --base e68d22a   # same scan of a REVISION's bytes
    python3 scripts/audit/doc-table-census-20261112.py --self-test      # can this thing fail?

WHY `--base` EXISTS. Every denominator in the 2026-11-12 change records is a PAIR: the revision the
work started from, and the worktree. Getting the first half meant materialising HEAD's blobs into a
scratch directory by hand, and that ad-hoc step produced four defects in one afternoon: a mirror
file named wrong (the census then correctly refused the run with rc=2 and a `| head` hid the
refusal), a mirror written through text mode (universal-newline translation is not the base bytes),
a scratch directory under `.staging/` that a concurrent session was deleting files from mid-pass,
and an empty corpus produced by `git ls-tree <rev> -- '*.md'`. The last one is subtler than it
looks: `git ls-tree` resolves its operands as literal paths/prefixes inside the tree and does NOT
honour wildcards, so the pathspec form returns ZERO files (measured 2026-11-12 at e68d22a: 566
entries, 131 of them `*.md`, 0 matched by `-- '*.md'`; adding the `--` separator changed nothing).
A base denominator measured that way is a zero over no corpus at all. The rc=2 refusal is what
caught all four; that guard is why this instrument has one.
`--base` extracts to a session-scoped temporary directory OUTSIDE the repository, keys each mirror
file back to its repo-relative path so the report is readable, and removes the directory on exit, so
no state survives the run and nothing needs citing.
"""
import os
import re
import subprocess
import sys
import tempfile

REPO = "/opt/jol/repos/jol-infrastructure"

ROW = re.compile(r"^\s*\|.*\|\s*$")


def cells(line: str) -> int:
    r"""Cell count using the GFM rule: \| is data, | is a delimiter."""
    masked = line.replace("\\|", "\x00")
    return masked.count("|") - 1


def code_span_with_pipe(line: str) -> str:
    """Return the first `...` span containing an unescaped pipe, else ''."""
    for span in re.findall(r"`[^`]*`", line):
        if "|" in span.replace("\\|", ""):
            return span[:120]
    return ""


def is_sep(line: str) -> bool:
    return (bool(ROW.match(line))
            and set(line.replace("|", "").replace(" ", "")) <= {"-", ":"}
            and "-" in line)


def scan(lines, name=""):
    """Compare every table row with its own header.

    Returns (rows_compared, defects, short_rows) where defects/short_rows are lists of
    (line_number, cell_count, header_count, file, code_span_cause, fragment).
    """
    defects, shorts = [], []
    rows_compared = 0
    i = 0
    while i < len(lines):
        # a header row is a row immediately followed by a separator row
        if ROW.match(lines[i]) and not is_sep(lines[i]) and i + 1 < len(lines) and is_sep(lines[i + 1]):
            want = cells(lines[i])
            j = i + 2
            while j < len(lines) and ROW.match(lines[j]) and not is_sep(lines[j]):
                got = cells(lines[j])
                rows_compared += 1
                if got != want:
                    record = (j + 1, got, want, name, code_span_with_pipe(lines[j]), lines[j][:70])
                    (defects if got > want else shorts).append(record)
                j += 1
            i = j
            continue
        i += 1
    return rows_compared, defects, shorts


FIXTURES = [
    # (document, label, expected defect line numbers, expected legal-short line numbers)
    ("| h | i | j |\n|---|---|---|\n| a | `lvs | grep x` | c |\n",
     "raw pipe in a code span: 4 cells vs header 3", [3], []),
    ("| h | i | j |\n|---|---|---|\n| a | `lvs \\| grep x` | c |\n",
     "escaped pipe is data: exactly 3 cells, clean", [], []),
    ("| h | i | j |\n|---|---|---|\n| a | b |\n",
     "short row is LEGAL (GFM pads it), not a defect", [], [3]),
    ("| h | i | j |\n|---|---|---|\n| a | b | c |\n| d | e | f |\n",
     "well-formed table measures zero of both kinds", [], []),
    ("| h | i | j |\n|---|---|---|\n| `|| true` | b | c |\n",
     "two consecutive raw pipes: 5 cells vs header 3", [3], []),
    ("| h | i | j |\n|---|---|---|\n| `\\|\\| true` | b | c |\n",
     "two consecutive escapes: exactly 3 cells", [], []),
    # the empty-header class 4 fleet files actually use (see "WHAT IT DOES NOT DO"): a nameless
    # header still declares a column count, so the clean row must pass and the overflow must fail.
    ("| | |\n|---|---|\n| a | b |\n| c | `lvs | grep x` |\n",
     "empty header: pads the 2-cell row, flags the 3-cell row", [4], []),
]


def self_test() -> int:
    """The census must be able to fail. Each fixture states which class it belongs to."""
    failed = 0
    for doc, label, want_bad, want_under in FIXTURES:
        rows, defects, shorts = scan(doc.splitlines(), "FIXTURE")
        got_bad = [d[0] for d in defects]
        got_under = [s[0] for s in shorts]
        ok = got_bad == want_bad and got_under == want_under and rows >= 1
        if not ok:
            failed += 1
        print("%-4s fixture %-52s defects=%-6s want=%-6s short=%-6s want=%-6s rows=%d"
              % ("ok" if ok else "FAIL", label[:52], got_bad, want_bad, got_under, want_under, rows))
    # an operand that is empty must not be able to produce a green verdict
    rows, defects, shorts = scan([])
    if rows or defects or shorts:
        print(f"FAIL empty-input guard: scan([]) returned rows={rows} defects={defects}")
        failed += 1
    else:
        print("ok   empty-input guard: scan([]) -> 0 rows / 0 defects (a zero defect count over a "
              "zero-row corpus is refused by main() as well)")
    # corpus plumbing: `--base` must enumerate, not silently measure nothing (root cause is in the
    # module docstring and in base_listing())
    head = subprocess.run(["git", "-C", REPO, "rev-parse", "HEAD"],
                          capture_output=True, text=True, check=True).stdout.strip()
    md, total = base_listing(head)
    if not md:
        print(f"FAIL corpus plumbing: base_listing(HEAD) found 0 *.md of {total} tracked entries")
        failed += 1
    else:
        print(f"ok   corpus plumbing: base_listing(HEAD) -> {len(md)} *.md of {total} tracked "
              "entries (a zero here makes every defect count meaningless)")
    wildcard = subprocess.run(["git", "-C", REPO, "ls-tree", "-r", "--name-only", head, "--", "*.md"],
                              capture_output=True, text=True, check=True).stdout.splitlines()
    if wildcard:
        print(f"FAIL corpus plumbing: `git ls-tree ... -- '*.md'` returned {len(wildcard)} entries, "
              "so git now honours wildcards here and base_listing()'s Python-side filter note is "
              "stale -- re-read it before trusting either branch")
        failed += 1
    else:
        print("ok   corpus plumbing: `git ls-tree -r --name-only HEAD -- '*.md'` -> 0 entries, "
              "confirming ls-tree does not honour wildcards (ls-files does); this is why the base "
              "corpus is filtered in Python")
    return 1 if failed else 0


def base_listing(rev):
    """Return (repo-relative *.md paths tracked at REV, total tracked entry count).

    The filter is applied in Python because `git ls-tree` resolves operands as literal paths or
    prefixes and does NOT honour wildcards: `ls-tree -r --name-only <rev> -- '*.md'` returns zero
    entries (measured 2026-11-12 at e68d22a: 566 entries, 131 `*.md`, 0 from the pathspec), which
    would hand main() an empty corpus and a zero that looks like a clean bill of health. `--self-test`
    pins both halves of that behaviour so a git change cannot rot this note silently.
    """
    entries = subprocess.run(["git", "-C", REPO, "ls-tree", "-r", "--name-only", rev],
                             capture_output=True, text=True, check=True).stdout.splitlines()
    return [p for p in entries if p.endswith(".md")], len(entries)


def base_corpus(rev):
    """Materialise every tracked *.md blob at REV into a temp dir OUTSIDE the repo.

    Yields (mirror_path, repo_relative_name). Bytes are written straight from `git show` with no
    text decoding, because universal-newline translation would silently rewrite the corpus measured.
    The corpus itself comes from base_listing(): `git ls-tree` does not honour wildcard pathspecs,
    while `git ls-files` in the worktree branch does — the asymmetry is deliberate, not an oversight.
    """
    listing, total = base_listing(rev)
    print(f"  ls-tree gave {total} tracked entries at {rev[:12]}, {len(listing)} of them *.md")
    tmp = tempfile.mkdtemp(prefix=f"jol-doc-census-{rev}-")
    try:
        for rel in listing:
            blob = subprocess.run(["git", "-C", REPO, "show", f"{rev}:{rel}"],
                                  capture_output=True, check=True).stdout
            flat = rel.replace("/", "__")
            with open(os.path.join(tmp, flat), "wb") as fh:
                fh.write(blob)
            yield os.path.join(tmp, flat), rel
    finally:
        for f in os.listdir(tmp):
            os.remove(os.path.join(tmp, f))
        os.rmdir(tmp)


def main(argv) -> int:
    if "--self-test" in argv:
        return self_test()

    if "--base" in argv:
        rev = argv[argv.index("--base") + 1]
        sha = subprocess.run(["git", "-C", REPO, "rev-parse", rev],
                             capture_output=True, text=True)
        if sha.returncode != 0:
            print(f"BASE UNRESOLVABLE: `git rev-parse {rev}` failed, so nothing below is a "
                  f"measurement of any revision.")
            return 2
        print(f"corpus: tracked *.md at {rev} = {sha.stdout.strip()[:12]} (bytes read via "
              f"`git show`, no newline translation, temp dir outside the repo)")
        t_rows = t_bad = t_under = t_span = scanned = 0
        reports = []
        unders = []
        for path, rel in base_corpus(sha.stdout.strip()):
            try:
                with open(path, encoding="utf-8", errors="replace") as fh:
                    lines = fh.read().splitlines()
            except OSError:
                continue
            scanned += 1
            rows, defects, shorts = scan(lines, rel)
            t_rows += rows
            t_bad += len(defects)
            t_under += len(shorts)
            t_span += sum(1 for d in defects if d[4])
            for no, got, want, who, cause, frag in defects:
                reports.append(f"{who}:{no} cells={got} header={want} "
                               f"{'cause=code-span-pipe: ' + cause if cause else 'cause=other'}")
                reports.append(f"      {frag}")
            if shorts:
                unders.append(f"{rel}: table near line {shorts[0][0] - 2} legal-padded={len(shorts)} "
                              f"lines={[s[0] for s in shorts]}")
        print(f"files scanned (must be non-zero): {scanned}")
        print(f"table rows compared against their own header: {t_rows}")
        print(f"DEFECT rows (more cells than header -> GFM ignores the excess): {t_bad}")
        print(f"  of those, caused by a raw pipe inside a code span: {t_span}")
        print(f"legal rows with fewer cells than header (GFM pads them): {t_under}")
        print()
        print("\n".join(reports) if reports else "no defect rows found")
        if unders:
            print("\n------ legal short rows (informational, NOT defects) ------")
            print("\n".join(unders))
        if scanned == 0 or t_rows == 0:
            print("\nCENSUS INCONCLUSIVE: nothing was scanned, so the zero above measures no corpus.")
            return 2
        return 0

    named = [a for a in argv if not a.startswith("-")]
    if named:
        files = named
    else:
        files = subprocess.run(["git", "-C", REPO, "ls-files", "*.md"],
                               capture_output=True, text=True, check=True).stdout.splitlines()

    t_rows = t_bad = t_under = t_span = scanned = 0
    reports, unders = [], []
    for rel in files:
        path = rel if rel.startswith("/") else f"{REPO}/{rel}"
        try:
            with open(path, encoding="utf-8", errors="replace") as fh:
                lines = fh.read().splitlines()
        except OSError:
            continue
        scanned += 1
        rows, defects, shorts = scan(lines, rel)
        t_rows += rows
        t_bad += len(defects)
        t_under += len(shorts)
        t_span += sum(1 for d in defects if d[4])
        for no, got, want, who, cause, frag in defects:
            reports.append(f"{who}:{no} cells={got} header={want} "
                           f"{'cause=code-span-pipe: ' + cause if cause else 'cause=other'}")
            reports.append(f"      {frag}")
        if shorts:
            unders.append(f"{rel}: table near line {shorts[0][0] - 2} legal-padded={len(shorts)} "
                          f"lines={[s[0] for s in shorts]}")

    print(f"files scanned (must be non-zero): {scanned}")
    print(f"table rows compared against their own header: {t_rows}")
    print(f"DEFECT rows (more cells than header -> GFM ignores the excess): {t_bad}")
    print(f"  of those, caused by a raw pipe inside a code span: {t_span}")
    print(f"legal rows with fewer cells than header (GFM pads them): {t_under}")
    print()
    print("\n".join(reports) if reports else "no defect rows found")
    if unders:
        print("\n------ legal short rows (informational, NOT defects) ------")
        print("\n".join(unders))
    if scanned == 0 or t_rows == 0:
        print("\nCENSUS INCONCLUSIVE: nothing was scanned, so the zero above measures no corpus.")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
