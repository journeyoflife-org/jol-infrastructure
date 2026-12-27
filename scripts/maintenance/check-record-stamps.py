#!/usr/bin/env python3
"""check-record-stamps.py — every timestamp a compliance record labels `Z` must be a real UTC
instant that had already happened when the record was written.

WHY THIS EXISTS (found while verifying issue #137 on 2026-11-01). `CHANGELOG.md` and the
host/runbook Change-History tables are the SOC 2 CC8.1 evidence artifact, so their stamps are
load-bearing: an auditor reconstructs the ORDER of production changes from them. Measured against
artifacts, several stamps in this repo are not real UTC instants. Two failure modes, one root
cause — a stamp was typed from the wall clock the author was looking at instead of one `date -u`
reading taken at the event:

  class A — local DATE + UTC CLOCK, off by one day. The vm/101 drill is recorded as
            `2026-11-01T22:41:37Z`, but the drill script's own mtime is `2026-10-31T22:42:27Z`,
            issue #135 was CLOSED at `2026-10-31T22:56:04Z`, and the PR carrying the record was
            committed `2026-10-31T22:55:37Z`. A record cannot postdate its own commit by 23 h.
            The run crossed local midnight (Europe/Vilnius = UTC+2 in November), so the date rolled
            forward while the clock value stayed right.  -> true instant 2026-10-31T22:41:37Z.

  class B — local CLOCK relabelled `Z`, off by two hours. The F-2 row is stamped
            `2026-10-31T23:05:00Z` while its own prechange directory is
            `/root/prechange-20261031-230501` with mtime `2026-10-31T21:05:01Z`: the name was built
            with `$(date +%H%M%S)` (local) and the record then called that value UTC.
            -> true instant 2026-10-31T21:05:00Z.

Neither class is visible to `make lint-changelog` (it counts table columns, not clock values), and
CI never ran a stamp check at all — which is how both reached `main`.

RULES
  rule 1  no `...Z` stamp may be later than NOW                        (write-time guard)
  rule 2  no `...Z` stamp may be later than the commit that introduced its line (retro audit;
          this is the only rule that catches class B, which is in the past but ahead of itself)

  F-49 (2026-12-27): rule 2 was silently SKIPPED in every linked git worktree. Its enable test was
  `os.path.isdir(".git")`, and there `.git` is a FILE holding a `gitdir:` pointer, so `times` came
  back empty, no line ever received a commit time, and the run still printed
  `STAMP CHECK PASS (… + commit-bound)` — a green that executed one of the two rules. Measured at
  bf98c3c on one identical tree (CHANGELOG.md blob d3db593a9a3a): plain clone rc=1 naming the real
  violation, linked worktree rc=0. The tell is the exemption census, because `grandfathered=2` can
  only be produced inside the rule-2 branch and was absent from the worktree answer. `git_dir()` now
  asks git itself (`rev-parse --absolute-git-dir`), which answers for a primary checkout, a linked
  worktree and a submodule alike, and `--git` where no repository resolves exits 2 instead of
  quietly downgrading to rule 1. `self_test()` holds a case that builds a real clone plus a real
  linked worktree and requires the two verdicts to agree.

  F-55…F-57 (2026-12-27, self-review of #352): three more reports of more than was verified, in the
  same file. A target that exists but cannot be read as text raised straight out of main() — measured
  at 34f95a4, `--git changes` printed an IsADirectoryError traceback with rc=1 and a git object printed
  UnicodeDecodeError, which a hook cannot tell from a real finding. A target that does NOT exist was
  printed as SKIP yet still counted in the PASS line's file total, so `--git does-not-exist.md` ended
  with `STAMP CHECK PASS (1 file(s) …)` having read nothing. And a path outside the repository was
  labelled "not in any commit yet" while git had answered "outside repository".

  F-61 (2026-12-27, found by running the portability claim written into the matching change record): a
  SHALLOW clone made rule 2 report a clean, fully-bound verdict computed from truncated history. At one
  identical commit a full clone and a linked worktree both printed rc=1 naming 8 violations,
  byte-identically, while a `--depth 5` clone of the same object printed rc=0 `STAMP CHECK PASS (8
  file(s) ... + commit-bound for 533 of 533 stamped line(s))`. Nothing raised and nothing was skipped:
  `git blame` SUCCEEDED, because a graft boundary looks like an ordinary commit whose committer-time is
  the fetch instant. Measured on the row that should have been caught: CHANGELOG.md:146 blames to
  0ae2b323 committer-time 1795436804 in the full clone and to ed50d43a committer-time 1798383598 in the
  shallow one — 45 days newer, `parents=` empty, and NO boundary caret, which is also why a caret cannot
  be the shallow test. `--git` now asks git (`rev-parse --is-shallow-repository`) and refuses rule 2 for
  every file of a shallow repository while still running rule 1, so the answer is INCOMPLETE with rc=2,
  never a PASS. This matters today: 19 of the 20 `actions/checkout` steps across the five workflow files
  do not override `fetch-depth`, so the default depth of 1 applies to every one of them except
  `.github/workflows/infra-validate.yml:80`. Wiring `--git` into CI without `fetch-depth: 0` would buy a
  green computed from a grafted history. (The count in this comment used to read "five of the six", a
  number no measurement produced; corrected in #353 the same way section 10 of the #352 record was.)

  F-63 (2026-12-27, found AFTER #352 had merged, by naming a corpus file from memory instead of
  measuring it): rule 1 answered a target it could not read with SKIP and rc=0, so
  `check-record-stamps.py does/not/exist.md` printed `STAMP CHECK PASS (0 file(s) ...)`. F-56 had
  fixed the SUMMARY (it counted arguments spoken, not files read) while KEEPING that zero-file PASS,
  and two self-test cases pinned the behaviour as the expected outcome. The justification in the code
  was "the hook path, where every default exists" — a claim about the caller's arguments, not about
  this program. Any caller can name a path, so renaming one evidence file turned the gate green by
  shrinking rather than by verifying: the same class as F-44/F-56/F-62. Now an unreadable named target
  exits 2 in BOTH modes, and a run that read no file can never print PASS.

EXEMPTIONS — deliberately not findings
  * a stamp on a line that also carries a forward-looking marker (NEXT_RUN/`scheduled`/`owed`/
    `window`/`until`/`first run`/`verify`/`before`/`fires`/`due`/`plan`): those are real future
    instants, e.g. the PBS GC `next-run: 1794018600` = `2026-11-07T02:30Z`.
  * a stamp the record is QUOTING rather than asserting. Two kinds exist in this ledger and neither
    is a claim about when something happened: a withdrawn value shown being corrected (the F-12 row
    has to print the broken stamp or the correction is unauditable), and a red-test fixture value
    (the `2027-01-01T00:00:00Z` written into /tmp/badstamp.md to prove the checker can fail).
    Marked explicitly, with the token `stamp-quoted` within CONTEXT chars of the stamp — because the
    alternative (matching prose words like "recorded as") is exactly the weak exemption the narrow
    FORWARD_MARKER list was written to refuse, and a token is greppable: `grep -c stamp-quoted`.
    Cost, stated: a record can exempt a bad stamp by adding the token. That is why the count is
    printed on every run, and why a ledger row's LEADING cell ignores all exemptions.
  * a time WITHOUT a trailing `Z` is not scanned at all. The fleet writes node-local clock
    references (the `02:00` nightly, the `04:00` monthly verify) and those are legitimately ahead.

RATCHET — pre-existing debt is listed in STAMP_DEBT_BASELINE and reported as grandfathered, never
as a new violation. The list may only shrink. Closing a row means deleting its entry.

Usage:
    check-record-stamps.py [--git] FILE [FILE ...]   # default ledger files
    check-record-stamps.py --self-test               # prove the checker can FAIL first
    check-record-stamps.py --git CHANGELOG.md        # add rule 2 (blame each line to its commit)

Exit: 0 clean, 1 new findings, 2 usage/IO error OR `--git` with no readable repository OR an
      unreadable/absent `--git` target OR a shallow repository whose blame cannot be trusted — the
      fail-closed limbs of F-49, F-55/F-56 and F-61: being unable to run a check honestly is never
      reported as a PASS. The rule-1 path (what `--self-test` leaves running) keeps
      fail-closed limbs of F-49, F-55/F-56, F-61 and F-63: being unable to run a check is never
      reported as a PASS. F-63 removed the last lenient limb — rule 1 used to answer an absent or
      unreadable target with SKIP + rc=0 and printed PASS even when it had read nothing at all.
"""

import collections
import contextlib
import io
import os
import re
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timedelta, timezone

STAMP = re.compile(r"(?P<dt>\d{4}-\d{2}-\d{2})[T ](?P<tm>\d{2}:\d{2}(?::\d{2})?)Z")
# A stamp that sits in a scheduler sentence is a real FUTURE instant (a read-back `next-run`, a
# cron entry), not a claim about when something happened. Matched on an 80-char window around the
# stamp, never the whole row — these rows are megametres long and would otherwise exempt anything
# (the #135 row legitimately mentions an owed November proof in passing).
# ⚠ FIXED 2026-11-01 (finding F-27): this comment was TRUE OF THE INTENT AND FALSE OF THE CODE —
# CONTEXT was defined here and read nowhere, while is_exempt() scanned the whole physical line (plus
# its neighbours) for a marker. Two-sided failure, both measured: (1) in a ledger row, one legitimate
# `keep-daily=7` mention exempted EVERY later Z-stamp in that same row, so a broken stamp could hide
# behind it — the exact defect class this checker hunts; (2) in the wrapped-prose evidence .txt, a
# marker that ended up on the PREVIOUS line lost its exemption for a real schedule. window_for() now
# implements the documented window and lets it cross one physical line break, which is what wrapped
# prose needs and nothing more.
CONTEXT = 80
# Deliberately NARROW: only scheduler fields count as a genuine future instant. A prose word like
# "scheduled"/"owed" must not exempt a bad stamp — an earlier draft matched "schedule" and thereby
# hid the F-3 row's `2026-11-01T00:03:15Z`, which is exactly the defect being hunted.
FORWARD_MARKER = re.compile(
    r"next-run|next run|gc-schedule|schedule (?:sat|sun|mon|tue|wed|thu|fri)|\*-\*-|"
    r"keep-daily|keep-weekly|keep-monthly|prune-backups", re.I)
SLACK = timedelta(minutes=5)          # seconds old is fine; hours ahead is not
# F-58: the all-zero SHA is detected digit-wise in commit_times() (a boundary commit can show 39 zeros
# behind a caret), which made this constant dead — one occurrence, its own definition.
# See the EXEMPTIONS section: a quoted-not-asserted stamp must say so with this token, in the same
# CONTEXT window as the stamp. Deliberately not a prose pattern.
QUOTED_TOKEN = "stamp-quoted"

DEFAULT_FILES = [
    "CHANGELOG.md",
    "AGENTS.md",
    "docs/runbooks/hv01-storage-backup-reconfiguration.md",
    "docs/servers/pve-prod-hv01.md",
    "docs/servers/mcp-prod-lt01.md",
    "docs/servers/rag-prod-lt01.md",
    "docs/servers/her-prod-lt01.md",
    "docs/compliance/evidence/hv01-backup-baseline-20261031.txt",
]

# F-44 follow-up (2026-12-27): the eight names above are the hot ledger files, and they were the whole
# corpus — so the change records and evidence trees that DOCUMENT a change were never read by rule 2,
# which is the only rule that can see a local clock wearing a `Z`. These trees are now scanned too.
# Discovered rather than listed: a list of 237 paths rots silently the first time a record is renamed,
# and an absent named path is an error (F-63), so a hand-maintained list would turn its own drift into a
# red CI job with no actionable cause.
CORPUS_TREES = ("changes", "docs")
CORPUS_SUFFIXES = (".md", ".txt")


def discover_corpus(cwd="."):
    """Tracked record files under CORPUS_TREES, repo-relative and sorted. [] means nothing was found.

    `git ls-files` (not os.walk) so that a scratch or generated file sitting in the worktree cannot join
    the corpus, and because the answer must mean the same thing in a clone, a linked worktree and a
    shallow checkout (F-49's lesson: ask git, never infer from the filesystem layout). Falls back to
    os.walk only where git cannot answer, so a non-repo invocation still scans something rather than
    silently scanning nothing.
    """
    proc = _git(["ls-files", "-z", "--"] + list(CORPUS_TREES), cwd=cwd)
    if proc is not None and proc.returncode == 0 and proc.stdout:
        names = [n for n in proc.stdout.split("\0") if n]
        return sorted(n for n in names if n.endswith(CORPUS_SUFFIXES))
    found = []
    for root_dir in CORPUS_TREES:
        base = os.path.join(cwd, root_dir) if cwd != "." else root_dir
        for dirpath, _dirs, fnames in os.walk(base):
            for fn in fnames:
                if fn.endswith(CORPUS_SUFFIXES):
                    rel = os.path.relpath(os.path.join(dirpath, fn), cwd)
                    found.append(rel)
    return sorted(found)

# Grandfathered rule-2 debt: rows inherited from back-filled history whose stamp sits ahead of the
# commit that carries them. Not part of the two classes above and not re-derivable from an artifact
# here, so they are recorded rather than guessed. Key = "<path>:<stamp>".
#
# F-44 (2026-12-27): this list is the activation baseline for the CI step that now runs `--git`. The two
# September entries predate this change. The eight added here were LIVE findings on the commit that
# wired the gate in — measured, not transcribed, and each is a class-B shape (a local clock wearing a
# `Z`, e.g. 14:40Z against a 12:26Z commit, which is 02:40 Vilnius time). They are recorded rather than
# corrected because correcting them would require an artifact naming the true instant, and none exists
# in this repository: inventing one would be the same fabrication the gate exists to catch. So the debt
# is declared, the count is visible in every run's `grandfathered=N`, and each entry must be closed by
# deleting its key — never by adding a new one.
#
# THE RULE, restated for the reader who wants to add to this list: from the activation commit forward
# the set may only SHRINK, exactly like TICKET_DEBT_BASELINE in check-changelog-table.py. Growth is
# legitimate only when turning enforcement on for a corpus that was never enforced, and that act belongs
# in a change record the owner approves — not in the commit that tripped over a finding.
# One sentence per non-ok scan() status, so main() cannot re-derive a cause from a boolean (F-50's
# original sin) and cannot invent a git target (F-49's).
CAUSES = {"missing": "not found",
          "unreadable": "not a readable text file",
          "nogit": "no repository reachable for this path",
          "unbound": "not in any commit yet",
          "outside": "outside this repository, so blame cannot reach it",
          "shallow": "in a shallow clone, where blame sees a graft boundary instead of the commit "
                     "that carried the line"}


def _causes(pairs):
    """Name up to four unverified targets, then say how many more there were (F-49/F-63 wording)."""
    detail = ", ".join("%s: %s" % (p, CAUSES[st]) for p, st in pairs[:4])
    if len(pairs) > 4:
        detail += ", +%d more" % (len(pairs) - 4)
    return detail

STAMP_DEBT_BASELINE = {
    "CHANGELOG.md:2026-09-16T17:50:00Z",
    "CHANGELOG.md:2026-09-16T18:00:00Z",
    "CHANGELOG.md:2026-09-16T18:30:00Z",
    "CHANGELOG.md:2026-09-16T18:45:00Z",
    "CHANGELOG.md:2026-09-16T19:00:00Z",
    "CHANGELOG.md:2026-09-16T19:30:00Z",
    "CHANGELOG.md:2026-09-16T20:00:00Z",
    "CHANGELOG.md:2026-09-19T15:00:00Z",
    "CHANGELOG.md:2026-11-23T13:50:00Z",
    "CHANGELOG.md:2026-11-23T14:40:00Z",
}


def _try_decode(path):
    """None when `path` reads as UTF-8, else the UnicodeDecodeError it raises (fixture anti-vacuity)."""
    try:
        with open(path, encoding="utf-8") as fh:
            fh.read()
    except UnicodeDecodeError as exc:
        return exc
    return None


def parse(match):
    fmt = "%Y-%m-%d %H:%M:%S" if len(match.group("tm")) == 8 else "%Y-%m-%d %H:%M"
    return datetime.strptime(match.group("dt") + " " + match.group("tm"), fmt).replace(
        tzinfo=timezone.utc)


def window_for(line, start, end, lines=None, no=None):
    """The ±CONTEXT-char window around a stamp that F-27 says the exemption is judged on.

    Without `lines` the window is cut from the single line — which is what the ledger (one row per
    line) needs, and what the self-test fixtures assert. With `lines`/`no` the window may cross into
    the immediately adjacent physical line, because the evidence .txt wraps prose mid-sentence and a
    `next-run:` field legitimately ends up one line above the stamp it explains (class (2) of F-27).
    Crossing to the ADJACENT line is not the same as reading the whole row: the window is still
    bounded by CONTEXT on each side.

    Returns (window, index-of-the-stamp-inside-that-window).
    """
    if lines is None or no is None:
        base, off = line, 0
    else:
        prev = lines[no - 2] if no >= 2 else ""
        nxt = lines[no] if no < len(lines) else ""
        base, off = prev + lines[no - 1] + nxt, len(prev)
    i = off + start
    left = max(0, i - CONTEXT)
    return base[left:i + (end - start) + CONTEXT], i - left


class RuleTwoUnavailable(Exception):
    """`--git` was asked for and the commit history cannot be read. Never a silent PASS."""


# An inherited GIT_* pointer wins over `git -C` and would make the call answer about some OTHER
# repository. pre-commit exports GIT_DIR/GIT_INDEX_FILE into hook processes and this module runs both
# by hand and from hooks, so the environment is normalised rather than trusted.
GIT_ENV_KEYS = ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
                "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_COMMON_DIR", "GIT_PREFIX")


def git_env(extra=None):
    """Environment for a git call: ambient minus every GIT_* pointer listed, plus `extra`."""
    env = {k: v for k, v in os.environ.items() if k not in GIT_ENV_KEYS}
    if extra:
        env.update(extra)
    return env


def _git(argv, cwd=".", extra_env=None):
    """Run git against `cwd`, returning the CompletedProcess, or None if git cannot start."""
    try:
        return subprocess.run(["git", "-C", cwd] + list(argv), capture_output=True, text=True,
                              env=git_env(extra_env))
    except OSError:
        return None


def git_dir(cwd="."):
    """Absolute git dir governing `cwd`, or None when cwd is not inside a repository.

    Shape-independent on purpose (F-49): `os.path.isdir(".git")` is false in a linked worktree,
    where `.git` is a file, and in a submodule — so it answered "no repository" for the layouts
    this repo is routinely used in.
    """
    proc = _git(["rev-parse", "--absolute-git-dir"], cwd)
    if proc is None or proc.returncode != 0:
        return None
    return proc.stdout.strip() or None


def is_shallow(cwd="."):
    """True when the repository governing `cwd` has a grafted (shallow) history edge.

    F-61: a shallow fetch is not a short history, it is a FALSE one. `git blame` succeeds there and
    attributes every line the depth window cannot reach to the boundary commit, whose committer-time
    is the FETCH instant, so rule 2 vouches for a stamp using a commit 45 days newer than the one that
    carried it and still prints a full commit-bound ratio plus a PASS. The question is asked of the
    repository (`rev-parse --is-shallow-repository`), shape-independent like git_dir(), because the
    graft list lives in the common dir: a linked worktree of a shallow clone is shallow too.
    """
    proc = _git(["rev-parse", "--is-shallow-repository"], cwd)
    if proc is not None and proc.returncode == 0 and proc.stdout.strip() in ("true", "false"):
        return proc.stdout.strip() == "true"
    # Git older than 2.15 cannot answer the question; the physical graft list is the fact behind it.
    # If NEITHER question can be answered this returns False, which the change record states as a
    # residual rather than presenting as proof that the history is complete.
    common = _git(["rev-parse", "--git-common-dir"], cwd)
    if common is None or common.returncode != 0:
        return False
    d = common.stdout.strip()
    if not d:
        return False
    if not os.path.isabs(d):
        d = os.path.join(cwd, d)
    return os.path.exists(os.path.join(d, "shallow"))


def repo_rel(path, cwd="."):
    """`path` spelled the way STAMP_DEBT_BASELINE spells it, or None if it is not in the repository.

    F-51: the grandfathered key was built from the path as SPOKEN on the command line, so one file in
    one commit gave different exemption counts per invocation — measured at 24758a4, `--git
    CHANGELOG.md` from the root reported 1 finding with `grandfathered=2`, while `./CHANGELOG.md`,
    an absolute path or `../CHANGELOG.md` from a subdirectory each reported 3 findings with the
    tracked-debt rows unmatched. The key is a repository coordinate, so normalise it to one.
    """
    top = _git(["rev-parse", "--show-toplevel"], cwd)
    if top is None or top.returncode != 0:
        return None
    root = top.stdout.strip()
    if not root:
        return None
    full = path if os.path.isabs(path) else os.path.join(cwd, path)
    try:
        rel = os.path.relpath(os.path.realpath(full), os.path.realpath(root))
    except ValueError:
        return None
    if rel == os.pardir or rel.startswith(os.pardir + os.sep):
        return None
    return rel.replace(os.sep, "/")


# A `git blame --line-porcelain` header is "<sha> <orig> <final>", plus a FOURTH field giving the
# group size — and that fourth field is printed ONLY on the first line of a group. Requiring it (the
# old `^([0-9a-f]{40}) \d+ (\d+) ` with its trailing space) learned a commit time for one line per
# blame group and treated every continuation line as unblamed: measured on main's CHANGELOG.md,
# 135 matched out of 261 headers. F-52: a class-B stamp on a continuation line therefore passed rule 2
# with no comparison at all, while the run printed "+ commit-bound". A caret-prefixed SHA is a
# boundary commit (history edge) whose own time is real, so it is accepted. THAT CLAIM WAS FALSE
# ABOUT SHALLOW HISTORIES (F-61): the graft boundary in a shallow clone carried NO caret here, so a
# caret is not a shallow test — is_shallow() asks git the repository-level question instead.
BLAME_HEAD = re.compile(r"^(?:\^)?(?P<sha>[0-9a-f]{7,40}) (?P<orig>\d+) (?P<final>\d+)"
                       r"(?: (?P<count>\d+))?$")


def commit_times(path, cwd="."):
    """line number -> committer datetime of the commit that last touched that line.

    Raises RuleTwoUnavailable instead of returning an empty map: an empty map is indistinguishable
    from "no line is committed yet", and the caller would then print a PASS having checked nothing.
    """
    proc = _git(["blame", "--line-porcelain", "--", path], cwd)
    if proc is None:
        raise RuleTwoUnavailable("git could not be executed")
    if proc.returncode != 0:
        raise RuleTwoUnavailable("git blame rc=%d: %s"
                                 % (proc.returncode, proc.stderr.strip()[:200]))
    out = proc.stdout
    times, cur, committed = {}, None, False
    for line in out.splitlines():
        head = BLAME_HEAD.match(line)
        if head:
            cur = int(head.group("final"))
            # An uncommitted line carries the all-zero SHA (40 zeros, or 39 behind a boundary caret)
            # and its committer-time is 0, which would read as "every stamp postdates its commit".
            committed = any(c != "0" for c in head.group("sha"))
        elif line.startswith("committer-time ") and cur is not None and committed:
            times[cur] = datetime.fromtimestamp(int(line.split()[1]), timezone.utc)
    return times


def exemption(line, match, lines=None, no=None):
    """None when the `...Z` string is an ASSERTION; otherwise the reason it is not one.

    1. `quoted`   — the record names the token `stamp-quoted` beside the stamp (a withdrawn value
       shown being corrected, or a red-test fixture value). Without it a correction record fails its
       own gate: measured, §13 quotes the 37 broken stamps precisely so the fix is auditable, and the
       first draft flagged 10 of its own lines. Cost stated in the docstring: the token is an
       honour-system exemption, which is why every run prints the count and why no exemption at all
       applies inside a ledger row's leading cell.
    2. `scheduler` — a FORWARD_MARKER (see window_for) within CONTEXT chars: a genuinely future
       instant (`next-run`, `gc-schedule`, `keep-*`, `*-*-01`).
    3. `superseded` — `<old> -> <new>` where the new stamp is EARLIER. A bare arrow is not enough.

    The leading cell of a ledger row (`| <stamp> |`) is always judged on its own value: that cell is
    the instant the row asserts.
    """
    if line.startswith("| ") and match.start() < 40:
        return None
    window, rel = window_for(line, match.start(), match.end(), lines, no)
    if QUOTED_TOKEN in window:
        return "quoted"
    if FORWARD_MARKER.search(window):
        return "scheduler"
    after = window[rel + (match.end() - match.start()):]
    if "->" not in after and "→" not in after:
        return None
    arrow = max(after.find("->"), after.find("→"))
    old = parse(match)
    for other in STAMP.finditer(after):
        if other.start() > arrow and parse(other) < old:
            return "superseded"
    return None


def is_exempt(line, match, lines=None, no=None):
    return exemption(line, match, lines, no) is not None


def scan(path, now, use_git, cwd="."):
    """(findings, exemptions, status, (bound, stamped)).

    status is "ok", "missing", "unreadable" (F-55), "nogit" (F-49: rule 2 cannot read history),
    "outside" (F-57: blame refuses because the path is not in this repository), "shallow" (F-61: blame
    answers, but from a grafted history that cannot be trusted) or **"unbound"**.
    F-50: `stamped` counts non-exempt `...Z` stamps — each is an ASSERTION about an instant — and
    `bound` counts those whose line exists in the commit history. `git blame` reports an uncommitted
    line with the all-zero SHA, which commit_times() drops, so a file that is staged-but-uncommitted
    yields bound=0: rule 2 ran git successfully and judged NOTHING. That used to print
    `STAMP CHECK PASS (… + commit-bound)`. With bound=0 the status is "unbound", which main() reports
    as INCOMPLETE rather than as a pass; a partial ratio is reported as a ratio.
    """
    # F-54: `open()` resolves against the PROCESS cwd while blame resolves against `git -C cwd`, so a
    # relative `path` plus a different `cwd` read one file and blamed another (measured: the relative
    # spellings answered "missing" while the absolute one answered "ok"). One base from here on.
    if cwd != "." and not os.path.isabs(path):
        path = os.path.join(cwd, path)
    if not os.path.exists(path):
        return [], [], "missing", (0, 0)
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.readlines()
    except (OSError, UnicodeDecodeError) as exc:
        # F-55: this used to raise out of main() — a directory gave IsADirectoryError, a binary file
        # UnicodeDecodeError, both with rc=1 and a 686/700-byte traceback. A caller that only reads the
        # exit code cannot distinguish "the gate found a violation" from "the gate fell over".
        sys.stderr.write("ERROR: cannot read %s as text: %s\n" % (path, exc))
        return [], [], "unreadable", (0, 0)
    unavailability = None
    if not use_git:
        times = {}
    else:
        try:
            times = commit_times(path, cwd)
        except RuleTwoUnavailable as exc:
            # F-53: report the reason, then STILL run rule 1. Returning empty lists here used to drop
            # every future-of-now stamp in an untracked or unreadable file — the run printed INCOMPLETE
            # and the broken stamp went unmentioned. That is the same false-claim class as F-49/F-50.
            sys.stderr.write("ERROR: --git asked for rule 2 but it cannot run on %s: %s\n"
                             % (path, exc))
            times = {}
            # A repository that exists but has no commit for this path is "not committed yet" (the
            # common case: a brand-new record), which is a different sentence from "no repository".
            if "outside repository" in str(exc):
                # F-57: three distinct facts shared one label. This path is not "not committed yet" —
                # blame cannot reach it at all, and saying otherwise sends the operator to `git add`.
                unavailability = "outside"
            else:
                unavailability = "unbound" if git_dir(cwd) else "nogit"
        else:
            # F-61: blame SUCCEEDED, which is exactly why it has to be doubted here — in a shallow
            # repository it answers from a graft, so every time in `times` may be a fetch instant
            # rather than the instant the line arrived. Refused per FILE, not at main(): a
            # repository-wide early return would drop rule 1 as well, and that was the F-53 mistake.
            if is_shallow(cwd):
                times = {}
                unavailability = "shallow"
    findings, exempt = [], []
    stamped = bound = 0
    # F-51: the baseline key is a repository coordinate, not a shell argument.
    key_path = repo_rel(path, cwd) or path
    for no, text in enumerate(lines, 1):
        for match in STAMP.finditer(text):
            stamp = parse(match)
            why = exemption(text, match, lines, no)
            if why:
                exempt.append((no, match.group(0), why))
                continue
            stamped += 1
            if no in times:
                bound += 1
            if stamp > now + SLACK:
                findings.append((no, match.group(0),
                                 "future of now (%s)" % now.strftime("%Y-%m-%dT%H:%MZ")))
            elif no in times and stamp > times[no] + SLACK:
                key = "%s:%s" % (key_path, match.group(0))
                if key in STAMP_DEBT_BASELINE:
                    exempt.append((no, match.group(0), "grandfathered"))
                else:
                    findings.append((no, match.group(0),
                                     "future of its own commit (%s)"
                                     % times[no].strftime("%Y-%m-%dT%H:%MZ")))
    if unavailability and stamped:
        # A file with no non-exempt stamps needs no commit binding, so it is not "incomplete": refusing
        # that would make the checker red on every stamp-free new document.
        status = unavailability
    else:
        status = "unbound" if (use_git and stamped and not bound) else "ok"
    return findings, exempt, status, ((bound, stamped) if use_git else (0, 0))


def _fixture_git(argv, cwd=None, env=None):
    """git for self-test fixtures: explicit environment, never the caller's repository."""
    full = ["git"] + (["-C", cwd] if cwd else []) + list(argv)
    proc = subprocess.run(full, capture_output=True, text=True, env=env)
    if proc.returncode != 0:
        raise RuntimeError("%s rc=%d: %s" % (" ".join(argv), proc.returncode,
                                             proc.stderr.strip()[:200]))
    return proc.stdout


def self_test_checkout_shape():
    """F-49: one commit must give ONE verdict from a clone and from a linked worktree.

    This is the case whose absence was the defect. Rule 2 used to be enabled by
    `os.path.isdir(".git")`, which is false in a linked worktree, so there the checker ran rule 1
    only and printed PASS. The fixture carries a class-B stamp — 20 days ahead of the commit that
    introduces it, 10 days in the past — so rule 1 is blind to it by construction and only rule 2
    can fail it.
    """
    if shutil.which("git") is None:
        print("skip F-49: git is not on PATH here, so the checkout-shape case cannot run")
        return 0
    failed = 0
    tmp = tempfile.mkdtemp(prefix="stamp-shape-")
    try:
        now = datetime.now(timezone.utc)
        commit_at = now - timedelta(days=30)
        stamp = (commit_at + timedelta(days=20)).strftime("%Y-%m-%dT%H:%M:%SZ")
        iso = commit_at.strftime("%Y-%m-%dT%H:%M:%S+00:00")
        # Hermetic: strip every ambient GIT_* pointer, ignore system and global config (a
        # commit.gpgsign or user identity on the operator box must not decide the outcome), and pin
        # the commit instant so the fixture stays valid whenever it runs.
        env = git_env({"GIT_AUTHOR_DATE": iso, "GIT_COMMITTER_DATE": iso,
                       "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"})
        identity = ["-c", "user.name=self-test", "-c", "user.email=self-test@invalid",
                    "-c", "commit.gpgsign=false", "-c", "gc.auto=0"]
        row = "| %s | @self-test | class-B fixture row | repo | #0 |\n" % stamp
        repo = os.path.join(tmp, "repo")
        os.makedirs(repo)
        with open(os.path.join(repo, "LEDGER.md"), "w", encoding="utf-8") as fh:
            fh.write(row)
        _fixture_git(["init", "-q"], cwd=repo, env=env)
        _fixture_git(["add", "LEDGER.md"], cwd=repo, env=env)
        _fixture_git(identity + ["commit", "-q", "-m", "fixture"], cwd=repo, env=env)
        clone = os.path.join(tmp, "clone")
        _fixture_git(["clone", "-q", repo, clone], env=env)
        wtree = os.path.join(tmp, "clone-wt")
        _fixture_git(["worktree", "add", "--detach", "-q", wtree, "HEAD"], cwd=clone, env=env)
        bare = os.path.join(tmp, "bare")
        os.makedirs(bare)
        with open(os.path.join(bare, "LEDGER.md"), "w", encoding="utf-8") as fh:
            fh.write(row)

        c_find, c_exempt, c_status, c_bind = scan(os.path.join(clone, "LEDGER.md"), now, True, clone)
        w_find, w_exempt, w_status, w_bind = scan(os.path.join(wtree, "LEDGER.md"), now, True, wtree)
        # Deliberate negative case: scan() writes an ERROR line because rule 2 genuinely cannot
        # run there. Capturing it keeps a green hook output free of the word ERROR, and the
        # assertions below are what the case is worth. Nothing about production reporting changes.
        with contextlib.redirect_stderr(io.StringIO()) as captured:
            b_find, b_exempt, b_status, b_bind = scan(os.path.join(bare, "LEDGER.md"), now, True,
                                                      bare)
        b_error_kept = "cannot run" in captured.getvalue()

        cases = [
            ("F-49: fixture really holds both shapes (clone dir + worktree FILE), else vacuous",
             os.path.isdir(os.path.join(clone, ".git"))
             and os.path.isfile(os.path.join(wtree, ".git")), True),
            ("F-49: git_dir() resolves in BOTH shapes (the old isdir test answered None here)",
             bool(git_dir(clone)) and bool(git_dir(wtree)), True),
            ("F-49: blame times non-empty in BOTH shapes — rule 2 executed, not merely printed",
             len(commit_times(os.path.join(clone, "LEDGER.md"), clone)) > 0
             and len(commit_times(os.path.join(wtree, "LEDGER.md"), wtree)) > 0, True),
            ("F-49: clone catches the class-B stamp via rule 2, not rule 1",
             c_status == "ok" and len(c_find) == 1 and "own commit" in c_find[0][2], True),
            ("F-49: LINKED WORKTREE catches it too (before F-49 it caught nothing, silently)",
             w_status == "ok" and len(w_find) == 1 and "own commit" in w_find[0][2], True),
            ("F-49: the two shapes agree line-for-line, exemption-for-exemption",
             c_find == w_find and c_exempt == w_exempt and c_status == w_status, True),
            ("F-49: git_dir() is None outside a repository", git_dir(bare) is None, True),
            ("F-49: no repository -> status 'nogit', never a rule-1-only PASS",
             b_status == "nogit", True),
            ("F-49: that nogit path still writes a reason (capture hid text, it did not remove it)",
             b_error_kept, True),
        ]
        for label, got, want in cases:
            ok = want == got
            print("%-4s %s (got %s, want %s)" % ("ok" if ok else "FAIL", label, got, want))
            if not ok:
                failed += 1
    except (OSError, RuntimeError, subprocess.SubprocessError) as exc:
        # A fixture that cannot be built is a FAILURE, never a skip: skipping would restore exactly
        # the blind spot this case exists to close.
        print("FAIL F-49: the checkout-shape fixture could not be built (%s)" % exc)
        failed += 1
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return failed


def self_test_rule2_claims():
    """F-50/F-51/F-52: the commit-bound claim must be a measured ratio, and one file one key.

    Found while implementing F-50, and it is the serious one (F-52): `git blame --line-porcelain`
    prints a header for EVERY line but the group-size field only on a group's FIRST line, and the
    parser required that field (`"^[0-9a-f]{40} \\d+ (\\d+) "`). Only one line per blame group ever
    got a commit time — 135 of 261 on main's CHANGELOG.md — so a class-B stamp on a continuation line
    sailed through rule 2 while the run printed "+ commit-bound". F-50 is the sibling reporting bug: an
    uncommitted line is blamed to the all-zero SHA and dropped, so a staged-but-uncommitted file yielded
    zero times and still printed the same claim. F-51 keyed the grandfathered baseline on the path as
    SPOKEN, so `./CHANGELOG.md` and `CHANGELOG.md` were different files to the checker.

    Every case below is asserted against a real fixture repository built with one pinned commit date;
    the anti-vacuity case at the end proves the baseline keys really do not contain the raw spellings,
    so a green run here cannot come from the test data.
    """
    if shutil.which("git") is None:
        print("skip F-50/F-51/F-52: git is not on PATH here, so the fixture cannot be built")
        return 0
    global STAMP_DEBT_BASELINE, DEFAULT_FILES, CORPUS_TREES   # patched in fixtures, restored
    failed = 0
    tmp = tempfile.mkdtemp(prefix="stamp-claims-")
    try:
        now = datetime.now(timezone.utc)
        commit_at = now - timedelta(days=45)
        bad = (commit_at + timedelta(days=20)).strftime("%Y-%m-%dT%H:%M:%SZ")   # after commit, before now
        plain = "| no instant in this row | @self-test | filler | repo | #0 |\n"
        row = "| %s | @self-test | class-B row | repo | #0 |\n" % bad
        iso = commit_at.strftime("%Y-%m-%dT%H:%M:%S+00:00")
        env = git_env({"GIT_AUTHOR_DATE": iso, "GIT_COMMITTER_DATE": iso,
                       "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"})
        identity = ["-c", "user.name=self-test", "-c", "user.email=self-test@invalid",
                    "-c", "commit.gpgsign=false", "-c", "gc.auto=0"]

        def mkrepo(name, text):
            d = os.path.join(tmp, name)
            os.makedirs(d)
            with open(os.path.join(d, "LEDGER.md"), "w", encoding="utf-8") as fh:
                fh.write(text)
            _fixture_git(["init", "-q"], cwd=d, env=env)
            _fixture_git(["add", "LEDGER.md"], cwd=d, env=env)
            _fixture_git(identity + ["commit", "-q", "-m", name], cwd=d, env=env)
            return d

        def run_main(cwd, *argv):
            """main() against `cwd`, both streams captured: a green self-test must print no ERROR."""
            buf, err, prev = io.StringIO(), io.StringIO(), os.getcwd()
            try:
                os.chdir(cwd)
                with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(err):
                    rc = main(["--git"] + list(argv))
            finally:
                os.chdir(prev)
            return rc, buf.getvalue() + err.getvalue()

        # A: two lines in ONE commit, so the stamped line is a blame CONTINUATION line (F-52).
        a = mkrepo("bound", plain + row)
        a_path = os.path.join(a, "LEDGER.md")
        a_find, _a_ex, a_status, a_bind = scan(a_path, now, True, a)
        a_times = commit_times(a_path, a)
        rc_a, out_a = run_main(a, "LEDGER.md")

        # B: the only stamped line is never committed -> rule 2 runs git and judges NOTHING (F-50).
        b = mkrepo("uncommitted", plain)
        with open(os.path.join(b, "LEDGER.md"), "a", encoding="utf-8") as fh:
            fh.write(row)
        b_find, _b_ex, b_status, b_bind = scan(os.path.join(b, "LEDGER.md"), now, True, b)
        rc_b, out_b = run_main(b, "LEDGER.md")

        # C: one committed stamped line plus one uncommitted stamped line -> a real partial ratio.
        c = mkrepo("mixed", row)
        with open(os.path.join(c, "LEDGER.md"), "a", encoding="utf-8") as fh:
            fh.write(row.replace("class-B row", "class-B row, uncommitted"))
        c_find, _c_ex, c_status, c_bind = scan(os.path.join(c, "LEDGER.md"), now, True, c)
        rc_c, out_c = run_main(c, "LEDGER.md")

        # D: a committed class-B row AND a brand-new file with a future-of-now stamp. Rule 1 finds
        # the bad instant; rule 2 cannot bind the new file at all. Both must be REPORTED: the old code
        # returned INCOMPLETE and never printed the finding count.
        d2 = mkrepo("both", row)
        future = (now + timedelta(days=3)).strftime("%Y-%m-%dT%H:%M:%SZ")
        future = future[:19] + "Z"
        os.makedirs(os.path.join(d2, "sub"))
        with open(os.path.join(d2, "NEW.md"), "w", encoding="utf-8") as fh:
            fh.write("| %s | @self-test | brand new, uncommitted | repo | #0 |\n" % future)
        # A stamp-free brand-new file needs no commit binding, so it must not be called incomplete.
        with open(os.path.join(d2, "STAMPFREE.md"), "w", encoding="utf-8") as fh:
            fh.write("| a row with no instant in it |\n")
        # Captured like the F-49 bare-repo case: the refusal is real and must be produced, but a green
        # self-test run must not leak an ERROR string to the operator's terminal.
        with contextlib.redirect_stderr(io.StringIO()) as sf_err:
            sf_find, sf_ex, sf_status, sf_bind = scan(os.path.join(d2, "STAMPFREE.md"), now, True, d2)
        sf_refused = "no such path" in sf_err.getvalue()
        rc_d, out_d = run_main(d2, "LEDGER.md", "NEW.md")

        # F-51: four spellings of one file must give one census. The baseline is patched to hold the
        # fixture key so the END-TO-END path (findings vs grandfathered) is what is compared.
        os.makedirs(os.path.join(a, "sub"))
        spellings = [("LEDGER.md", a), ("./LEDGER.md", a), (a_path, a), ("../LEDGER.md",
                                                                     os.path.join(a, "sub"))]
        saved = STAMP_DEBT_BASELINE
        try:
            STAMP_DEBT_BASELINE = set(saved) | {"LEDGER.md:%s" % bad}
            cens = []
            for spell, where in spellings:
                f, e, st, bd = scan(spell, now, True, where)
                cens.append((tuple(sorted(w for _, _, w in e)), len(f), bd))
            # Captured INSIDE the patch: after the finally, the fixture key is gone again, so asserting
            # on it there would test nothing (that was my first draft of this case).
            raw_keys = {"./LEDGER.md:%s" % bad, "%s:%s" % (a_path, bad), "../LEDGER.md:%s" % bad}
            anti_vacuity = (not (raw_keys & STAMP_DEBT_BASELINE)
                            and "LEDGER.md:%s" % bad in STAMP_DEBT_BASELINE)
        finally:
            STAMP_DEBT_BASELINE = saved

        # F-55/F-56/F-57: targets that cannot be read, do not exist, or live outside the repository.
        def run_main1(cwd_, *argv):
            """main() WITHOUT --git: the path the pre-commit hook leaves running."""
            buf, err, prev = io.StringIO(), io.StringIO(), os.getcwd()
            try:
                os.chdir(cwd_)
                with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(err):
                    rc = main(list(argv))
            finally:
                os.chdir(prev)
            return rc, buf.getvalue() + err.getvalue()

        os.makedirs(os.path.join(a, "adir"))
        with open(os.path.join(a, "blob.bin"), "wb") as fh:
            fh.write(bytes([0xC3, 0x28, 0xA0, 0xA1, 0x0A]))     # not valid UTF-8, no escapes needed
        rc_dir, out_dir = run_main(a, "adir")
        rc_bin, out_bin = run_main(a, "blob.bin")
        rc_miss, out_miss = run_main(a, "no-such-file.md")
        rc_mixed, out_mixed = run_main(a, "LEDGER.md", "no-such-file.md")
        rc_r1dir, out_r1dir = run_main1(a, "adir")
        rc_r1miss, out_r1miss = run_main1(a, "no-such-file.md")
        rc_r1mix, out_r1mix = run_main1(a, "LEDGER.md", "no-such-file.md")
        rc_r1ok, out_r1ok = run_main1(a, "LEDGER.md")
        rc_r1none, out_r1none = run_main1(a)
        outdir = os.path.join(tmp, "outside-repo")
        os.makedirs(outdir)
        with open(os.path.join(outdir, "STRAY.md"), "w", encoding="utf-8") as fh:
            fh.write("| %s | @self-test | sits outside every repository | repo | #0 |\n" % future)
        rc_out, out_out = run_main(a, os.path.join(outdir, "STRAY.md"))
        # F-44 follow-up: the corpus is DISCOVERED, so a record nobody listed anywhere must still be read,
        # and a scratch file that was never committed must not be. The planted record is committed at the
        # fixture's pinned instant (45 days ago), so its stamp is past of now and future of its commit:
        # rule 1 cannot see it at all, which is the entire reason the corpus widening matters.
        os.makedirs(os.path.join(a, "changes"))
        with open(os.path.join(a, "changes", "CHG-planted.md"), "w", encoding="utf-8") as fh:
            fh.write("# planted record\n\n| %s | @self-test | class-B row in a record | repo | #0 |\n" % bad)
        os.makedirs(os.path.join(a, "docs"))
        with open(os.path.join(a, "docs", "untracked-scratch.md"), "w", encoding="utf-8") as fh:
            fh.write("| %s | written, never committed |\n" % bad)
        _fixture_git(["add", "changes/CHG-planted.md"], cwd=a, env=env)
        _fixture_git(identity + ["commit", "-q", "-m", "record"], cwd=a, env=env)
        disc = discover_corpus(a)
        rc_rec, out_rec = run_main(a, "changes/CHG-planted.md")
        rc_rec1, out_rec1 = run_main1(a, "changes/CHG-planted.md")
        outside = os.path.join(tmp, "plain-dir")
        os.makedirs(os.path.join(outside, "changes"))
        with open(os.path.join(outside, "changes", "x.md"), "w", encoding="utf-8") as fh:
            fh.write("no git here, only a filesystem\n")
        disc_fs = discover_corpus(outside)
        # The zero-corpus abort is otherwise unreachable (the named core is never empty), so it is reached
        # deliberately here rather than shipped as dead code that only LOOKS like coverage.
        saved_df, saved_trees = list(DEFAULT_FILES), CORPUS_TREES
        try:
            DEFAULT_FILES[:] = []
            CORPUS_TREES = ("no-such-tree",)
            rc_nopath, out_nopath = run_main1(a)
        finally:
            DEFAULT_FILES[:] = saved_df
            CORPUS_TREES = saved_trees

        cases = [
            ("F-52: the fixture really puts the stamp on a continuation line (else vacuous)",
             len([l for l in _fixture_git(["blame", "--line-porcelain", "--", "LEDGER.md"],
                                           cwd=a, env=env).splitlines()
                  if re.match(r"^[0-9a-f]{40} 2 2( |$)", l)]) == 1, True),
            ("F-52: blame covers EVERY committed line, not one per group (135/261 was the bug)",
             len(a_times) == 2, True),
            ("F-52: the continuation-line stamp is CAUGHT (both pre-fix builds printed PASS here)",
             len(a_find) == 1 and a_find[0][0] == 2 and "own commit" in a_find[0][2], True),
            ("F-50: a fully committed file reports its ratio honestly: bound 1 of 1 stamped",
             a_status == "ok" and a_bind == (1, 1), True),
            ("F-50: and the FAILED summary carries it, so a reviewer sees what rule 2 judged",
             rc_a == 1 and "commit-bound for 1 of 1" in out_a, True),
            ("F-50: nothing committed -> status 'unbound', never a claim of commit-bound",
             b_status == "unbound" and b_bind == (0, 1), True),
            ("F-50: main() fails closed on that file (rc=2, INCOMPLETE, no '+ commit-bound')",
             rc_b == 2 and "STAMP CHECK INCOMPLETE" in out_b and "commit-bound" not in out_b, True),
            ("F-50: a PARTIALLY committed file is still 'ok' — no over-refusal — and says 1 of 2",
             c_status == "ok" and c_bind == (1, 2) and "commit-bound for 1 of 2" in out_c, True),
            ("reporting: INCOMPLETE no longer swallows FAILED — both print, rc stays 2",
             "STAMP CHECK FAILED: 2 stamp(s)" in out_d and "STAMP CHECK INCOMPLETE" in out_d
             and rc_d == 2, True),
            ("F-53: an untracked file's rule-1 finding SURVIVES (used to vanish with the lists)",
             "NEW.md:1 stamp %s is future of now" % future in out_d, True),
            ("F-53: and it is labelled 'not in any commit yet', never 'no repository'",
             "NEW.md: not in any commit yet" in out_d and "no repository" not in out_d, True),
            ("F-53: a stamp-free new file is NOT incomplete — nothing needed binding",
             sf_status == "ok" and sf_bind == (0, 0) and not sf_find and sf_refused, True),
            ("F-53: the blame refusal reaches the operator too, not just the summary line",
             "cannot run on" in out_d and "no such path" in out_d, True),
            ("F-51: the four spellings give ONE census — 0 findings, grandfathered, bound 1 of 1",
             len(set(cens)) == 1 and cens[0] == (("grandfathered",), 0, (1, 1)), True),
            ("F-51 anti-vacuity: the raw spellings are NOT baseline keys — normalisation did the work",
             anti_vacuity, True),
            ("F-51 fail-safe: a path outside the repository normalises to None, never a crash",
             repo_rel(os.path.join(tmp, "elsewhere.md"), a) is None, True),
            # ---- F-55/F-56/F-57: unreadable, absent and foreign targets must not read as a verdict ----
            ("F-55: a directory target exits 2 with a sentence, not a traceback (was rc=1, 686 B)",
             rc_dir == 2 and "not a readable text file" in out_dir and "Traceback" not in out_dir, True),
            ("F-55: a binary target is the same fault, named (was UnicodeDecodeError out of main())",
             rc_bin == 2 and "Traceback" not in out_bin and "not a readable text file" in out_bin, True),
            ("F-55/F-63: rule 1 still survives a directory, but the run is REFUSED (was rc=0)",
             rc_r1dir == 2 and "Traceback" not in out_r1dir and "SKIP (not a readable text file)"
             in out_r1dir, True),
            ("F-56: --git on a name that does not exist is INCOMPLETE and never a PASS",
             rc_miss == 2 and "STAMP CHECK PASS" not in out_miss and "SKIP (not found)" in out_miss,
             True),
            ("F-56: a healthy target's findings still print beside the bad one (FAILED not swallowed)",
             rc_mixed == 2 and "STAMP CHECK FAILED: 1 stamp(s)" in out_mixed
             and "STAMP CHECK INCOMPLETE" in out_mixed, True),
            ("F-56/F-63: rule 1 counts files READ, and reading none is INCOMPLETE, never PASS",
             rc_r1miss == 2 and "STAMP CHECK PASS" not in out_r1miss, True),
            ("F-57: a path outside the repository says 'outside this repository', not 'uncommitted'",
             rc_out == 2 and "outside this repository" in out_out
             and "not in any commit yet" not in out_out, True),
            ("F-57 both ways: an untracked file IN the repo keeps 'not in any commit yet'",
             "not in any commit yet" in out_d and "outside this repository" not in out_d, True),
            ("F-55 anti-vacuity: the fixture really is a directory and the blob really is undecodable",
             os.path.isdir(os.path.join(a, "adir"))
             and isinstance(_try_decode(os.path.join(a, "blob.bin")), UnicodeDecodeError), True),
            # ---- F-63: a target that was never opened must never appear as a verdict ----
            ("F-63: rule 1 on an absent named target exits 2 and prints no PASS (was rc=0, PASS(0))",
             rc_r1miss == 2 and "read 0 of 1 target(s)" in out_r1miss, True),
            ("F-63: naming one bad path beside one good file still refuses the run and names it",
             rc_r1mix == 2 and "STAMP CHECK PASS" not in out_r1mix
             and "no-such-file.md: not found" in out_r1mix
             and "1 of 2 target(s) could not be read" in out_r1mix, True),
            ("F-63: the default corpus in a checkout that lacks it verifies nothing, not PASS(8)",
             rc_r1none == 2 and "STAMP CHECK PASS" not in out_r1none
             and "read 0 of 8 target(s)" in out_r1none, True),
            ("F-63 negative control: a readable named target still passes (not a blanket red)",
             rc_r1ok == 0 and "STAMP CHECK PASS (1 file(s)" in out_r1ok, True),
            ("F-63 anti-vacuity: that fixture really lacks every default AND holds a readable file",
             not any(os.path.exists(os.path.join(a, p)) for p in DEFAULT_FILES)
             and os.path.isfile(os.path.join(a, "LEDGER.md")), True),
            # ---- F-44 corpus extension: discovered, not decorated ----
            ("F-44: discovery reads the committed record and ignores the untracked scratch file",
             disc == ["changes/CHG-planted.md"], True),
            ("F-44: the discovered record is CAUGHT by rule 2, named with path, line and cause",
             rc_rec == 1 and "changes/CHG-planted.md:3 stamp %s is future of its own commit" % bad
             in out_rec, True),
            ("F-44: rule 1 alone PASSES the same record — so history, not the file list, is the control",
             rc_rec1 == 0 and "STAMP CHECK PASS" in out_rec1, True),
            ("F-44: outside a repository the filesystem fallback still walks the tree (never empty)",
             disc_fs == ["changes/x.md"], True),
            ("F-44 anti-vacuity: that scratch file really exists in the tree, so exclusion was a choice",
             os.path.isfile(os.path.join(a, "docs", "untracked-scratch.md"))
             and "docs/untracked-scratch.md" not in disc, True),
            ("F-44: with no named core and nothing discovered the run aborts, it cannot print PASS",
             rc_nopath == 2 and "no file at all" in out_nopath
             and "STAMP CHECK PASS" not in out_nopath, True),
            ("F-44 restoration: the mutation above really was temporary",
             DEFAULT_FILES == saved_df and CORPUS_TREES == saved_trees
             and len(saved_df) == 8 and bool(saved_df), True),
        ]
        for label, got, want in cases:
            ok = want == got
            print("%-4s %s (got %s, want %s)" % ("ok" if ok else "FAIL", label, got, want))
            if not ok:
                failed += 1
    except (OSError, RuntimeError, subprocess.SubprocessError) as exc:
        print("FAIL F-50/F-51/F-52: the claims fixture could not be built (%s)" % exc)
        failed += 1
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return failed


def self_test_shallow_clone():
    """F-61: a shallow clone may not answer "clean" for rule 2.

    The fixture reproduces the GEOMETRY of the incident, not the incident: an old commit holds a
    class-B stamp (past relative to now, so rule 1 is blind to it by construction) and a newer commit
    touches a DIFFERENT file, then `--depth 1` hides the old commit. Blame still succeeds and vouches
    for the stamp with the newer commit — no exception, no skip, no ratio anomaly, and a PASS.
    """
    if shutil.which("git") is None:
        print("skip F-61: git is not on PATH here, so the shallow fixture cannot be built")
        return 0
    failed = 0
    tmp = tempfile.mkdtemp(prefix="stamp-shallow-")
    try:
        now = datetime.now(timezone.utc)
        old = now - timedelta(days=45)
        recent = now - timedelta(days=1)
        stamp = (old + timedelta(days=20)).strftime("%Y-%m-%dT%H:%M:%SZ")

        def cenv(dt):
            iso = dt.strftime("%Y-%m-%dT%H:%M:%S+00:00")
            return git_env({"GIT_AUTHOR_DATE": iso, "GIT_COMMITTER_DATE": iso,
                            "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"})

        env = cenv(recent)
        identity = ["-c", "user.name=self-test", "-c", "user.email=self-test@invalid",
                    "-c", "commit.gpgsign=false", "-c", "gc.auto=0"]
        repo = os.path.join(tmp, "src")
        os.makedirs(repo)
        with open(os.path.join(repo, "LEDGER.md"), "w", encoding="utf-8") as fh:
            fh.write("| %s | @self-test | class-B row | repo | #0 |\n" % stamp)
        _fixture_git(["init", "-q"], cwd=repo, env=env)
        _fixture_git(["add", "LEDGER.md"], cwd=repo, env=env)
        _fixture_git(identity + ["commit", "-q", "-m", "ledger"], cwd=repo, env=cenv(old))
        with open(os.path.join(repo, "OTHER.md"), "w", encoding="utf-8") as fh:
            fh.write("touched by the newer commit only\n")
        _fixture_git(["add", "OTHER.md"], cwd=repo, env=env)
        _fixture_git(identity + ["commit", "-q", "-m", "newer"], cwd=repo, env=env)
        full = os.path.join(tmp, "full")
        shallow = os.path.join(tmp, "shallow")
        _fixture_git(["clone", "-q", repo, full], env=env)
        _fixture_git(["clone", "-q", "--depth", "1", "file://" + repo, shallow], env=env)

        def run_git_main(cwd_, *argv):
            """main() under --git with both streams captured, executed inside `cwd_`."""
            buf, err, prev = io.StringIO(), io.StringIO(), os.getcwd()
            try:
                os.chdir(cwd_)
                with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(err):
                    rc = main(["--git"] + list(argv))
            finally:
                os.chdir(prev)
            return rc, buf.getvalue() + err.getvalue()

        f_ledger = os.path.join(full, "LEDGER.md")
        f_find, _f_ex, f_status, f_bind = scan(f_ledger, now, True, full)
        rc_full, out_full = run_git_main(full, "LEDGER.md")
        s_ledger = os.path.join(shallow, "LEDGER.md")
        s_times = commit_times(s_ledger, shallow)
        s_find, _s_ex, s_status, s_bind = scan(s_ledger, now, True, shallow)
        rc_sh, out_sh = run_git_main(shallow, "LEDGER.md")
        # rule 1 must survive the refusal (the discipline F-53 established), so give the shallow tree a
        # stamp that is future of now and require it to be reported anyway.
        with open(s_ledger, "a", encoding="utf-8") as fh:
            fh.write("| %s | @self-test | ahead of now | repo | #0 |\n"
                     % (now + timedelta(days=3)).strftime("%Y-%m-%dT%H:%M:%SZ"))
        x_find, _x_ex, x_status, _x_bind = scan(s_ledger, now, True, shallow)
        rc_x, out_x = run_git_main(shallow, "LEDGER.md")
        grafted = s_times.get(1)

        cases = [
            ("F-61 anti-vacuity: the fixture clone IS shallow and the full clone is not",
             is_shallow(shallow) and not is_shallow(full), True),
            ("F-61 anti-vacuity: the history really is truncated (1 grafted commit vs 2)",
             _fixture_git(["rev-list", "--count", "HEAD"], cwd=shallow, env=env).strip() == "1"
             and _fixture_git(["rev-list", "--count", "HEAD"], cwd=full, env=env).strip() == "2", True),
            ("F-61: blame succeeds in the shallow clone and its answer is the WRONG commit",
             len(s_times) == 1 and grafted is not None and grafted > old + timedelta(days=40), True),
            ("F-61: the refusal discards that answer — bound 0 of 1, nothing claimed from a graft",
             s_status == "shallow" and len(s_find) == 0 and s_bind == (0, 1), True),
            ("F-61: the full clone of the same tree is red, and only rule 2 can see why",
             f_status == "ok" and f_bind == (1, 1) and len(f_find) == 1
             and "own commit" in f_find[0][2] and rc_full == 1, True),
            ("F-61: main() fails closed — INCOMPLETE names the graft, no PASS, rc=2",
             rc_sh == 2 and "STAMP CHECK INCOMPLETE" in out_sh and "STAMP CHECK PASS" not in out_sh
             and "shallow clone" in out_sh, True),
            ("F-61: a rule-1 finding still prints beside the refusal (FAILED not swallowed)",
             x_status == "shallow" and len(x_find) == 1 and "future of now" in x_find[0][2]
             and "STAMP CHECK FAILED: 1 stamp(s)" in out_x and rc_x == 2, True),
            ("F-61: is_shallow() answers False outside a repository instead of raising",
             is_shallow(tmp) is False, True),
        ]
        for label, got, want in cases:
            ok = want == got
            print("%-4s %s (got %s, want %s)" % ("ok" if ok else "FAIL", label, got, want))
            if not ok:
                failed += 1
    except (OSError, RuntimeError, subprocess.SubprocessError) as exc:
        print("FAIL F-61: the shallow fixture could not be built (%s)" % exc)
        failed += 1
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return failed


def self_test():
    """A check that has never been observed to fail is not a check."""
    now = datetime(2026, 10, 31, 23, 30, tzinfo=timezone.utc)
    commit = datetime(2026, 10, 31, 21, 0, tzinfo=timezone.utc)
    cases = [
        # (label, line text, expect_rule1_future_of_now, expect_rule2_future_of_commit)
        ("class A: local date + UTC clock (the #135 row)",
         "| 2026-11-01T22:41:37Z | @J | vm/101 drill PASSED | prod | #135 |", True, True),
        ("class B: local clock relabelled Z (the F-2 row) — only rule 2 can see it",
         "| 2026-10-31T23:05:00Z | @J | mirror repaired | prod | #124 |", False, True),
        ("a stamp that is past and inside its commit is fine",
         "| 2026-10-31T20:58:30Z | @J | drill | prod | #131 |", False, False),
        ("a real future schedule read-back is exempt (GC next-run)",
         "garbage-collection status -> next-run: 1794018600 (= 2026-11-07T02:30Z = 04:30 EET)",
         False, False),
        ("a Z-less LOCAL reference is not a UTC claim, so not scanned",
         "the 2026-11-01 02:00 nightly is the next scheduled proof", False, False),
        ("a backup group name (genuine UTC, past) is fine",
         "source pbs01:backup/vm/101/2026-10-31T00:00:10Z", False, False),
        ("seconds-old stamp is inside rule-1 slack (but still ahead of its old commit)",
         "| 2026-10-31T23:29:00Z | just ran |", False, True),
        ("a scheduler word later in the SAME row must not exempt its leading stamp",
         "| 2026-11-01T00:03:15Z | @J | archive sanitised; the job's next-run stays 2026-11-07 "
         "and keep-daily=7 | prod | #128 |", True, True),
        ("a bare scheduler value in prose is a real future instant, exempt",
         "read back: `next-run: 1794018600` (= 2026-11-07T02:30Z = 04:30 EET), upid null",
         False, False),
        ("a SUPERSEDED stamp shown as `old -> new` is quoted history, exempt",
         "| 2026-10-31T20:00:00Z | @J | record said `2026-11-01T22:41:37Z` -> true instant "
         "`2026-10-31T20:41:37Z` | repo | #137 |", False, False),
        ("the same bad stamp WITHOUT an arrow is still a finding",
         "| 2026-10-31T20:00:00Z | @J | drill at `2026-11-01T22:41:37Z` PASSED | repo | #137 |",
         True, True),
        ("an arrow alone is not enough — the stamp after it must be EARLIER, not later",
         "| 2026-10-31T20:00:00Z | @J | fixed 2026-10-31T20:00Z -> 2027-01-01T00:00:00Z next |",
         True, True),
    ]
    failed = 0
    for label, text, want_r1, want_r2 in cases:
        r1 = r2 = False
        for match in STAMP.finditer(text):
            if is_exempt(text, match):
                continue
            stamp = parse(match)
            r1 = r1 or stamp > now + SLACK
            r2 = r2 or stamp > commit + SLACK
        for rule, want, got in (("rule1", want_r1, r1), ("rule2", want_r2, r2)):
            ok = want == got
            print("%-4s %s [%s] (expected finding=%s, got %s)"
                  % ("ok" if ok else "FAIL", label, rule, want, got))
            if not ok:
                failed += 1
    if STAMP.search("2026-11-01 02:00 nightly"):
        print("FAIL sanity: the checker matched a Z-less local reference")
        failed += 1

    # ---- F-27 window fixtures (added 2026-11-01) ------------------------------------------------
    # The exemption is judged on ±CONTEXT chars around the stamp, never on the whole row. Without
    # these cases the checker can be green while being blind: one legitimate `keep-daily` mention in
    # a megametre ledger row used to exempt EVERY later Z-stamp in that same row.
    def exempt_for(lines, lineno, stamp_text):
        for match in STAMP.finditer(lines[lineno - 1]):
            if match.group(0) == stamp_text:
                return str(is_exempt(lines[lineno - 1], match, lines, lineno))
        return "NO-SUCH-STAMP"

    far = ("| 2026-10-31T20:00:00Z | @J | job keeps keep-daily=7, schedule sat 04:30 "
           + "x" * 120 + " and the run finished 2026-11-01T22:41:37Z | prod | #137 |")
    near = "read back `next-run: 1794018600` (= 2026-11-07T02:30Z = 04:30 EET), upid null"
    wrapped = ["read back `next-run: 1794018600` (= ", "2026-11-07T02:30Z = 04:30 EET), upid null"]
    bare = "the run finished 2026-11-01T22:41:37Z, nothing scheduler-shaped nearby"
    cases_27 = [
        ("F-27: a scheduler field 100+ chars away does NOT exempt the later stamp",
         exempt_for([far], 1, "2026-11-01T22:41:37Z"), "False"),
        ("F-27: a ledger row's LEADING stamp is always judged on its own value",
         exempt_for([far], 1, "2026-10-31T20:00:00Z"), "False"),
        ("F-27: a scheduler field INSIDE the window exempts a real future read-back",
         exempt_for([near], 1, "2026-11-07T02:30Z"), "True"),
        ("F-27: wrapped prose — the field on the PREVIOUS line still exempts",
         exempt_for(wrapped, 2, "2026-11-07T02:30Z"), "True"),
        ("F-27: no scheduler field anywhere -> no exemption",
         exempt_for([bare], 1, "2026-11-01T22:41:37Z"), "False"),
        # ---- stamp-quoted (F-26): a QUOTED value is not an assertion, but must SAY SO ----
        ("F-26: the token beside a quoted withdrawn stamp exempts it",
         exempt_for(["the row read `2026-11-01T22:41:37Z` (stamp-quoted: withdrawn, true value "
                     "2026-10-31T22:41:37Z)"], 1, "2026-11-01T22:41:37Z"), "True"),
        ("F-26: a fixture value named with the token exempts (red-test proof)",
         exempt_for(["`2027-01-01T00:00:00Z` (stamp-quoted: red-test fixture) -> rc=1"],
                    1, "2027-01-01T00:00:00Z"), "True"),
        ("F-26: the token 120+ chars away does NOT exempt",
         exempt_for(["stamp-quoted " + "y" * 120 + " the run finished 2026-11-01T22:41:37Z"],
                    1, "2026-11-01T22:41:37Z"), "False"),
        ("F-26: a token inside a ledger row cannot exempt that row's LEADING stamp",
         exempt_for(["| 2026-11-01T22:41:37Z | @J | drill (stamp-quoted) | prod | #135 |"],
                    1, "2026-11-01T22:41:37Z"), "False"),
    ]
    for label, got, want in cases_27:
        ok = want == got
        print("%-4s %s (exempt=%s, want %s)" % ("ok" if ok else "FAIL", label, got, want))
        if not ok:
            failed += 1
    failed += self_test_checkout_shape()
    failed += self_test_rule2_claims()
    failed += self_test_shallow_clone()
    return 1 if failed else 0


def main(argv):
    use_git = "--git" in argv
    args = [a for a in argv if not a.startswith("--")]
    if "--self-test" in argv:
        rc = self_test()
        if rc:
            print("self-test FAILED — the checker itself is broken; trusting it would be unsafe")
            return rc
        print("self-test passed (both stamp classes detected; schedules and local refs are not)")
    cwd = os.getcwd()
    discovered = discover_corpus(cwd) if not args else []
    # The named core always applies (CHANGELOG.md and AGENTS.md live outside CORPUS_TREES); the trees add
    # the records that describe each change. Deduplicated, order preserved: repo-relative so the debt keys
    # keep the coordinate form F-51 established.
    paths = args or list(dict.fromkeys(list(DEFAULT_FILES) + discovered))
    if not paths:
        print("STAMP CHECK INCOMPLETE: corpus discovery returned no file at all from %s, so this run "
              "verified nothing (F-44/F-63) — check that CORPUS_TREES still name real directories in this "
              "checkout." % (", ".join(CORPUS_TREES),))
        return 2
    scanned = 0           # F-56: the PASS line must count files READ, not arguments spoken
    incomplete = []       # files where rule 2 ran but could judge nothing, or could not run at all
    unread = []           # F-63: named targets rule 1 could not read, so could not verify
    # F-49: `--git` is an explicit request for rule 2. If no repository is reachable, say so and fail
    # — a rule-1-only run must never be printable as `STAMP CHECK PASS (… + commit-bound)`.
    if use_git and git_dir(cwd) is None:
        print("ERROR: --git requires commit history but %s is not inside a git repository, so rule "
              "2 cannot run. Failing closed instead of reporting a rule-1-only PASS (F-49)." % cwd)
        return 2
    total = 0
    bound_total = stamped_total = 0
    reasons = collections.Counter()
    quoted_lines = []
    for path in paths:
        findings, exempt, status, binding = scan(path, datetime.now(timezone.utc), use_git, cwd)
        if status in ("missing", "unreadable"):
            # F-63: a target the caller named but cannot be read is not a pass, in EITHER mode.
            # F-56 had corrected only the summary count and left rule 1 answering SKIP + rc=0, so a
            # mistyped or renamed path printed `PASS (0 file(s))`. Being unable to look is a failure
            # OF THE CHECK, not a verdict about the file.
            print("SKIP (%s): %s" % (CAUSES[status], path))
            (incomplete if use_git else unread).append((path, status))
            continue
        if status in ("nogit", "unbound", "outside", "shallow"):
            # NOT a `continue`: an incomplete file may still carry rule-1 findings and those must print.
            incomplete.append((path, status))
        scanned += 1
        bound_total += binding[0]
        stamped_total += binding[1]
        for no, stamp, why in findings:
            print("ERROR %s:%d stamp %s is %s — a stamp labelled Z must be an instant that had "
                  "already happened when the record was written" % (path, no, stamp, why))
        for no, stamp, why in exempt:
            reasons[why] += 1
            if why == "quoted":
                # Honour-system exemptions are printed by name every run, so a token added to hide a
                # bad stamp is reviewable rather than invisible (cost stated in the docstring).
                quoted_lines.append("%s:%d %s" % (path, no, stamp))
        total += len(findings)
    summary = ", ".join("%s=%d" % (k, reasons[k]) for k in sorted(reasons)) or "none"
    # F-50: the summary states the ratio rule 2 actually achieved, never a bare "+ commit-bound".
    bound_clause = ""
    if use_git:
        bound_clause = " + commit-bound for %d of %d stamped line(s)" % (bound_total, stamped_total)
    # INCOMPLETE outranks FAILED, but no longer REPLACES it (self-review of #351, minor 4): a run that
    # found broken stamps AND could not bind half of them must show both counts, not just the second.
    if total:
        print("STAMP CHECK FAILED: %d stamp(s) are not verifiable UTC instants%s (exempt: %s). Fix: "
              "take one `date -u` reading at the event, cite the artifact whose mtime proves the "
              "instant, or mark a QUOTED value with the `%s` token."
              % (total, bound_clause, summary, QUOTED_TOKEN))
    if incomplete:
        detail = _causes(incomplete)
        print("STAMP CHECK INCOMPLETE: rule 2 was not verifiable for %d of %d file(s) — %s. "
              "Reporting this as a pass would hide that part of the checker judged nothing, or judged "
              "it against a history that is not the one the record was written into "
              "(F-49/F-50/F-61)." % (len(incomplete), len(paths), detail))
        return 2
    # F-63: the two limbs that used to finish green while verifying nothing. They print AFTER any
    # FAILED line above, because INCOMPLETE outranks FAILED but must never replace it (#351).
    if not scanned:
        print("STAMP CHECK INCOMPLETE: this run read 0 of %d target(s), so it verified nothing "
              "(F-63) — %s. A PASS here would be a claim about files that were never opened."
              % (len(paths), _causes(unread)))
        return 2
    if unread:
        print("STAMP CHECK INCOMPLETE: %d of %d target(s) could not be read and were NOT verified "
              "— %s. Naming a target and skipping it proves nothing about it (F-63)."
              % (len(unread), len(paths), _causes(unread)))
        return 2
    if total:
        return 1
    print("STAMP CHECK PASS (%d file(s), every Z-labelled stamp is a real past instant%s; exempt: %s)"
          % (scanned, bound_clause, summary))
    if quoted_lines:
        print("  %s exemptions to review (each must really be a quotation, not an assertion):"
              % QUOTED_TOKEN)
        for item in quoted_lines:
            print("    " + item)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
