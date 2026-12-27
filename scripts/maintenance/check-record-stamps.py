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

Exit: 0 clean, 1 new findings, 2 usage/IO error OR `--git` with no readable repository — the last is
      F-49's fail-closed limb: being unable to check rule 2 is never reported as a PASS.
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
UNCOMMITTED = "0000000000000000000000000000000000000000"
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

# Grandfathered rule-2 debt: rows inherited from back-filled September history whose stamp sits
# ahead of the commit that carries them. Not part of the two classes above and not re-derivable
# from an artifact here, so they are recorded rather than guessed. Key = "<path>:<stamp>"; the list
# may only shrink, exactly like TICKET_DEBT_BASELINE in check-changelog-table.py.
STAMP_DEBT_BASELINE = {
    "CHANGELOG.md:2026-09-19T15:00:00Z",
    "CHANGELOG.md:2026-09-16T18:30:00Z",
}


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
    times, sha, cur = {}, None, None
    for line in out.splitlines():
        head = re.match(r"^([0-9a-f]{40}) \d+ (\d+) ", line)
        if head:
            sha, cur = head.group(1), int(head.group(2))
        elif line.startswith("committer-time ") and cur is not None and sha != UNCOMMITTED:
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
    """(findings, exemptions, status); status is "ok", "missing" or "nogit"."""
    if not os.path.exists(path):
        return [], [], "missing"
    with open(path, encoding="utf-8") as fh:
        lines = fh.readlines()
    if not use_git:
        times = {}
    else:
        try:
            times = commit_times(path, cwd)
        except RuleTwoUnavailable as exc:
            sys.stderr.write("ERROR: --git asked for rule 2 but it cannot run on %s: %s\n"
                             % (path, exc))
            return [], [], "nogit"
    findings, exempt = [], []
    for no, text in enumerate(lines, 1):
        for match in STAMP.finditer(text):
            stamp = parse(match)
            why = exemption(text, match, lines, no)
            if why:
                exempt.append((no, match.group(0), why))
                continue
            if stamp > now + SLACK:
                findings.append((no, match.group(0),
                                 "future of now (%s)" % now.strftime("%Y-%m-%dT%H:%MZ")))
            elif no in times and stamp > times[no] + SLACK:
                key = "%s:%s" % (path, match.group(0))
                if key in STAMP_DEBT_BASELINE:
                    exempt.append((no, match.group(0), "grandfathered"))
                else:
                    findings.append((no, match.group(0),
                                     "future of its own commit (%s)"
                                     % times[no].strftime("%Y-%m-%dT%H:%MZ")))
    return findings, exempt, "ok"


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

        c_find, c_exempt, c_status = scan(os.path.join(clone, "LEDGER.md"), now, True, clone)
        w_find, w_exempt, w_status = scan(os.path.join(wtree, "LEDGER.md"), now, True, wtree)
        # Deliberate negative case: scan() writes an ERROR line because rule 2 genuinely cannot
        # run there. Capturing it keeps a green hook output free of the word ERROR, and the
        # assertions below are what the case is worth. Nothing about production reporting changes.
        with contextlib.redirect_stderr(io.StringIO()) as captured:
            b_find, b_exempt, b_status = scan(os.path.join(bare, "LEDGER.md"), now, True, bare)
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
    paths = args or DEFAULT_FILES
    cwd = os.getcwd()
    nogit = 0
    # F-49: `--git` is an explicit request for rule 2. If no repository is reachable, say so and fail
    # — a rule-1-only run must never be printable as `STAMP CHECK PASS (… + commit-bound)`.
    if use_git and git_dir(cwd) is None:
        print("ERROR: --git requires commit history but %s is not inside a git repository, so rule "
              "2 cannot run. Failing closed instead of reporting a rule-1-only PASS (F-49)." % cwd)
        return 2
    total = 0
    reasons = collections.Counter()
    quoted_lines = []
    for path in paths:
        findings, exempt, status = scan(path, datetime.now(timezone.utc), use_git, cwd)
        if status == "missing":
            print("SKIP (not found): %s" % path)
            continue
        if status == "nogit":
            nogit += 1
            continue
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
    if nogit:
        print("STAMP CHECK INCOMPLETE: rule 2 could not run for %d of %d file(s); reporting this as "
              "a pass would hide that half the checker was never applied (F-49)."
              % (nogit, len(paths)))
        return 2
    if total:
        print("STAMP CHECK FAILED: %d stamp(s) are not verifiable UTC instants (exempt: %s). Fix: "
              "take one `date -u` reading at the event, cite the artifact whose mtime proves the "
              "instant, or mark a QUOTED value with the `%s` token."
              % (total, summary, QUOTED_TOKEN))
        return 1
    print("STAMP CHECK PASS (%d file(s), every Z-labelled stamp is a real past instant%s; exempt: %s)"
          % (len(paths), " + commit-bound" if use_git else "", summary))
    if quoted_lines:
        print("  %s exemptions to review (each must really be a quotation, not an assertion):"
              % QUOTED_TOKEN)
        for item in quoted_lines:
            print("    " + item)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
