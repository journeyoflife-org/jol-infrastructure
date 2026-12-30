# Personal-Data Exposure in a Public Repository — Operator Contact Details

| Field | Value |
|-------|-------|
| **Record ID** | JOL-PII-20261230-01 |
| **Date** | 2026-12-30 |
| **Severity** | **MEDIUM** — personal data published to an unauthorised audience (the public internet) for 60 days on `main`; **no third-party data subject is involved**. The control findings in §4–§5 are the more consequential outcome of this record. |
| **Classification** | GDPR Art. 5(1)(c) data-minimisation and Art. 5(1)(f)/Art. 32(1)(b) confidentiality finding; **not** an Art. 17 erasure request (see §6) |
| **Data subject** | The operator — the estate's sole owner, who also acts as controller and DPO (recorded as such in `docs/compliance/erasure-log.md` §D-4). No natural person other than the owner is affected. |
| **Status** | **OPEN — determination requested.** This record changes nothing on any host and redacts nothing; it measures the exposure and states the options. |
| **Values withheld** | **No mailbox and no public IPv4 value is written in this document** — with one deliberate exception, disclosed here rather than glossed: the *sending domain* is quoted in §1, because it is the search key the §10 recipe needs and it carries no more identifying weight than the host names already published across 8 lines in 4 files. Per `docs/compliance/erasure-log.md` header ("never attach raw personal data to entries") and the precedent set in `incident-20261022-pbs-token-secret-exposure.md` (its header states the value is "deliberately not recorded here" because "writing it into a tracked file would create a second copy"). Every locator below is a `file:line` plus a detection recipe, so an auditor can enumerate the values without this record duplicating them. |

## 1. What is exposed (measured, not assumed)

All counts were taken on `origin/main` = `3754399` in a clean worktree and **re-verified unchanged on `6f06f609`** after PR #361 merged (mailbox 4 lines / 3 files; egress IPv4 #1 5 / 3; IPv4 #2 2 / 2); only the locators move, and they are tabulated in §2. 216 commits are reachable from
`main`, 379 author fields exist across all local refs, and 191 distinct `CHANGELOG.md` blob objects are reachable from them — each one a revision a reader can
`git show`.

| Identifier class | Masked rendering | Tip-tree occurrences | Ever in git history | In commit metadata |
|---|---|---|---|---|
| Operator secondary mailbox (also `root@pam`'s PVE address) | `m***s@gmail.com` | **4 lines / 3 files** | **1 commit on `main`** (`fe13218`, 2026-10-31). The earlier `7a7fd90` (2026-10-23) is the pre-squash branch commit: **not an ancestor of `main`**, yet still served — `gh api commits/7a7fd90` resolves and `remediation/hv01-offsite-backup-20261023` remains a live head | **0** of 379 author fields |
| Public egress IPv4 #1 (in the Gmail bounce) | `62.212.*.*` | **5 lines / 3 files** | 5 commits | n/a |
| Public egress IPv4 #2 (same send path, later) | `62.212.*.*` | **2 lines / 2 files** | — | n/a |
| Sending mail domain | `pve.prod.lt9` | **8 lines / 4 files** | — | n/a |
| Operator legal name | *withheld* | 5 tracked files | — | **351** of 379 author `Name` fields |
| Operator primary mailbox | `j***e@gmail.com` | 4 files, all under `docs/compliance/evidence/retirement-jol-frontend-platform-20260911/` | — | **354** of 379 author fields |

Exact locators (reproduce with the recipe in §10; nothing here quotes a full value):

- `CHANGELOG.md:216` — carries the mailbox **and** egress IPv4 #1 **and** the domain, in one row.
- `docs/compliance/evidence/pbs01-admin-ssh-20261022.txt:581,589` (mailbox), `:583,706` (IPv4 #1), `:707` (IPv4 #2).
- `docs/runbooks/hv01-storage-backup-reconfiguration.md:702` (mailbox + IPv4 #1), `:483` (IPv4 #1), `:796` (IPv4 #2).

Negative measurements, so the inventory is not silently incomplete:

- **No** `+370` phone-number shape and **no** IBAN (`LT` + 16 digits) anywhere in the tracked tree.
- Other mailbox domains present: `@journeyoflife.org` (12 lines, organisational), `@test.lt` (16 lines,
  synthetic fixtures), `@github.com` (7), `@pve.prod.lt` (3), `@jol.internal` (1). The
  `@journeyoflife.org` set was **not** individually assessed for personal content — see §9 item 4.
- Two distinct public IPv4 addresses appear for the same sending host within the 48-hour window that
  `pbs01-admin-ssh-20261022.txt` §23b describes. That is **consistent with a dynamically assigned
  uplink address**, which would bound how long each value identifies the premises. The repository
  nowhere states that the uplink is dynamic, so this stays an **inference, not a fact** — §9 item 3.

## 2. The locator in the task statement is stale, not wrong

The request named `CHANGELOG.md:217`. That number was valid for exactly one revision and stale for the
one it was written against. Positions of **the same row**, re-resolved by content per revision after PR
#361 merged (`6f06f609`, 2026-12-30T13:38:03Z) — each figure below is printed by `grep -n` against that
commit, none of them is carried over from an earlier reading:

| Revision | Locator | Why it differs |
| --- | --- | --- |
| `3754399` — `main` when this record was written | **`:216`** | the coordinate §1 reports |
| `c292e8d` — PR #361 head, one row above | **`:217`** | the number in the task statement |
| `825b90c` — PR #361 final head, two rows above | **`:218`** | the merge-authorisation record added a second row |
| `6f06f609` — `main` now, #361 merged | **`:218`** | both #361 rows are now on `main` |
| `HEAD` — this record's branch | **`:219`** | this record's own row is the third insertion |

This is **not** a correction of the request. `217` was a true coordinate for the branch it came from, and
`216` was true for the `main` this record was drafted against; both were simply revision-local. The finding
is that a line number in an append-mostly table is not a durable reference at all: the only safe locator is
by content, re-resolved per revision, which is how §10's recipes are written. The rebase that produced the
final row above is the demonstration — and this record is itself one of the insertions that moved the
target, so the document indicts its own numbering as much as the task statement's.

## 3. Editing these lines is not a redaction

A tip-tree edit removes the value from **the checked-out files and nothing else**. Measured by
performing exactly that edit on a throwaway branch off `origin/main`:

- After committing the edit, `grep -rlF` over the tree returns **0 files** — the working copy is clean.
- The same tree leaves `git log -S<value>` still returning the original **`fe13218`**, and
  `git show fe13218:CHANGELOG.md` prints the value unchanged. Commits holding the value went from 2 to
  **3**, because the redaction commit is itself another copy.
- The repository is **`visibility=public`** (`private=false`) and the row has been on `main` since `fe13218` on
  2026-10-31 — **60 days**. A redaction merged to `main` would not remove the earlier copy either: `7a7fd90` is
  off `main` but still resolves on the server, and
  `remediation/hv01-offsite-backup-20261023` is still a live branch head (`caa4988a`). Measured today: `stars=0 forks=0 watchers=0`. Those counters are a
  snapshot, **not** evidence of non-retrieval: GitHub's search index, the public REST API, and any
  clone or archive snapshot taken in that window are not recallable by a later commit.

Therefore a row edit reduces *future* propagation into new tooling and new readers, and does **not**
reduce *availability* of the existing copies. Any record reporting the value as "redacted" without
saying so would overstate its own effect.

## 4. Control finding: the CC8.1 stamp gate tolerates an in-place rewrite of history, silently

This is the durable result of the exercise, and it is wider than PII. `CHANGELOG.md` is the SOC 2
CC8.1 evidence artifact, and `scripts/maintenance/check-record-stamps.py` rule 2 exists so that an
auditor can reconstruct the order of production changes from its stamps.

Experiment (branch off `origin/main`, single commit, hooks enabled, no `--no-verify`):

| Step | Result |
|---|---|
| Edit historical row 216 in place, keeping its original stamp `2026-10-23T19:50:00Z` | — |
| Commit → `git blame -L 216,216` | the line is now owned by the **new** commit `33a8376c`, not by `fe13218` |
| `check-record-stamps.py --git` | **PASS**, rc=0 — "every Z-labelled stamp is a real past instant + commit-bound for **1145 of 1145** stamped line(s)" |
| `check-changelog-table.py` | **PASS**, rc=0 — 6 delimiters per data row, all stamps strict |

Rule 2 only rejects a stamp **later** than the commit that introduced its line. A stamp *older* than
the line's newest commit is exactly what a legitimate `--git` run expects to see, so the gate cannot
distinguish "an author wrote an old-dated row" from "someone rewrote an existing row today". Before
the edit the run reported `1143 of 1145`; after it, **`1145 of 1145`** — the rewrite did not merely
pass, it *improved* the binding statistic, because blame moved to a commit that exists.

Compounding factor measured earlier on this estate: under the spoke's **squash-only** merge law, every
line a PR touches is re-attributed to one commit whose committer time is the server's merge instant, so
rule 2's tolerance window already equals the PR's lifetime.

**Consequence:** append-only integrity of the CC8.1 artifact is enforced by **review and the
`protect-main` ruleset only** — no automated check would notice a silent historical edit, a re-stamped
row, or a value removed from a merged record. Any claim that the stamp gate "protects the evidence
chain from modification" is false as measured.

## 5. Control finding: the secret scanners do not see personal data at all

- `gitleaks 8.30.1` run locally with **this repository's own `.gitleaks.toml`** over full history:
  **363 commits scanned, ~11.3 MB, `no leaks found`, 0 findings** — including 0 findings on the three
  files in §1 while all their locators were present.
- `scripts/maintenance/check-tracked-secrets.sh` passes with the values present (rc=0); by its own
  output it inspects only `.tfstate`/`.tfvars`/`.key`/`.pem`/`.enc` **blob types**, so it is not a
  content scanner.
- `trufflehog` is **absent** on this workstation; CI's `trufflehog-scan` job was therefore **not
  reproduced locally**. Its verdict on this content class is unmeasured, not known to be clean.

So neither the pre-commit surface nor the shape-based scanner can catch a repeat of this exposure.
Detection today depends entirely on a human noticing that a mailbox was typed into a row.

## 6. Why this is not an Art. 17 erasure item

The data subject is the operator, who is also controller and DPO. Art. 17 gives a data subject a right
*against a controller*; where both roles are the same person, the operative obligations are the
controller's own duties — **Art. 5(1)(c)** minimisation, **Art. 5(1)(f)** and **Art. 32(1)(b)**
confidentiality/integrity of processing — not a request workflow. Consequently:

- **No row is added to the `erasure-log.md` Register.** That register records data-subject requests,
  and its own scope note warns that "an entry here is not evidence of an Art. 17 request". Filing this
  there would create a false record of a request that was never made.
- Dynamic IP addresses are personal data for our purposes (Recital 26; CJEU C-580/13 *Breyer*), so the
  egress IPv4s are in scope even though they identify a connection rather than a person.
- Art. 33/34 notification is **not** triggered: no unauthorised access to a system occurred, the data
  was published by the controller, and the subject is the controller. This is a disclosure-hygiene
  finding, not a breach — stated as an owner/DPO determination, not as legal advice.

## 7. Determination — options, with the recommendation

| | Option | Effect | Cost / risk |
|---|---|---|---|
| **A** | **Do not edit the tip tree. Treat the remedy as the ADR-0007 visibility flip and accelerate it for this repository.** | Removes the *audience*: after the flip the repository is no longer publicly readable, which is the only control that changes who can retrieve the data going forward. | Copies already released stay released to whoever took them. Requires the owner's GitHub-settings action, which ADR-0016 R2 already commits to by **2027-02-11**. |
| B | Marked redaction commit: mask the 4 mailbox and 7 IPv4 locators in the tip tree **and** state the masking here and in a CHANGELOG row. | Lowers further propagation into tooling, new clones and downstream AI context windows. | Destroys the evidentiary value of the CC8.1 artifacts it edits — the recipient address and the bounce IP **are** the proof that failure-alert transport was dead; and per §3 it does not reduce availability. It is also silently permissible under the gate (§4), which is an argument for documenting it, not for doing it quietly. |
| C | Rewrite history (`git filter-repo`) and force-push `main`. | Would actually remove the values from the branch's reachable objects. | **Rejected.** Violates the estate's no-force-push rule; voids every GPG signature and the commit-bound stamps of the ~216 commits on `main`; and `protect-main-ruleset-pre-change-20261224.json` plus the override records for #312/#313/#319–#323 all key on SHAs the rewrite would orphan. It trades a MEDIUM privacy finding for a HIGH integrity finding on the same evidence chain. |

**Recommendation: A, plus §9 items 1–2 regardless of which option is chosen.** The marginal privacy
gain from B is close to zero while the repository keeps publishing the operator's legal name on 351 of
379 commit author fields (§1) — an identity no row-level masking can undo, and the one thing only the
visibility flip actually restricts.

The estate's own Art. 17 policy already made this choice once, for a different medium:
`erasure-log.md` policy summary item 2 — "**Backups are NOT rewritten** — residual copies age out at
backup expiry … declared in the Privacy Notice and the DPIA". Git history is the same object class: an
immutable copy set. The consistent action is to **declare the residual**, not to destroy evidence.

## 8. Residual risk (declared, not closed)

1. The exposed values remain retrievable from `fe13218` on `main`, from off-`main` commits the server still
   serves (`7a7fd90`, plus the live `remediation/hv01-offsite-backup-20261023` head), and in every clone, including clones
   taken after any visibility flip. No recall is possible; this record does not claim one.
2. **This review created one additional surface**: during measurement, raw values appeared unmasked in
   a scratch probe log (`/tmp/p4.out` on the workstation) and in the agent session transcript for
   2026-12-30, because a masked-variable plan was applied to derived fields but not to the `git grep`
   output. That is the same "agent session transcript on disk" class already listed in
   `incident-20261022-pbs-token-secret-exposure.md` §2. The scratch log is outside the repository; the
   transcript is not recallable from the provider.
3. The repository is **public while failing every trigger of ADR-0007 §1's classification test** —
   management-network topology (`docs/architecture/network-topology.md`), production host inventory
   (`docs/servers/*`, `inventory/prod/hosts.yml`), secret *references* by name
   (`/etc/pve/priv/storage/pbs01.enc`, `pbs01.pw`), and approval-gate internals
   (`docs/compliance/evidence/owner-override-*.md`). The personal data in §1 is the smallest consequence
   of that mismatch, and it is the only part this record was asked to fix.
4. Known tension, unresolved and material: on the current plan tier, branch protection and rulesets for
   this repository exist **because it is public**. Option A's flip may delete the `protect-main` ruleset
   and the hub's classic protection — trading the privacy fix for the loss of the governance gate that
   PR #361 and ADR-0016 are built on. The flip must not be executed before §9 item 5 is settled.

## 9. Prevention

1. **Add a personal-data locator to a gate.** No `regex`/`pattern` content hook exists in
   `.pre-commit-config.yaml`, and `.gitleaks.toml` is measurably silent on this class (§5). Cheapest
   durable form: a `scripts/maintenance/` checker alongside `check-tracked-secrets.sh` that fails on a
   non-`noreply` mailbox or a public IPv4 outside an allow-list, with the existing corpus baselined
   shrink-only the way `check-doc-claims.py` already does.
2. **Make the stamp gate able to see a historical edit.** §4 shows it cannot. A rule flagging any commit
   that *modifies an existing row* of `CHANGELOG.md` instead of appending above the newest row is
   implementable from `git diff --unified=0` against `origin/main`, and would convert today's
   review-only invariant into an enforced one. The exemption classes the checker already carries
   (`superseded=21`, `quoted=6`) show the mechanism is extensible.
3. `TODO(owner)` — confirm whether the site's uplink IPv4 is dynamically assigned. It decides how long
   each egress address identifies the premises, and is the one §1 inference this repository cannot settle.
4. `TODO(owner)` — assess the 12 `@journeyoflife.org` lines for personal mailboxes; not done here.
5. Owner/DPO action, already decided elsewhere: execute the ADR-0016 R2 visibility flip for this
   repository **and** re-establish `protect-main` in the same change, so privacy does not arrive by
   deleting the control that gates production.

## 10. Verification (auditor-facing)

Every number in §1–§6 is reproducible from a clean worktree on `origin/main`. These recipes print
locators only; none prints a raw value.

```bash
# mailbox: expect 4 lines / 3 files
git grep -nI -E '\bm[A-Za-z0-9._%+-]+@gmail\.com' --
# public egress IPv4s: expect 7 lines / 3 files
git grep -nI -E '\b62\.212\.[0-9]{1,3}\.[0-9]{1,3}\b' --
# sending domain: expect 8 lines / 4 files on main (a branch carrying this record reads 10 / 5, because
# §1 and §10 quote the domain themselves — see the withholding exception in the header)
git grep -nI -F 'pve.prod.lt9' --
# history reachability of the mailbox: expect 2 commits, incl. fe13218
git log --all --oneline -S"$(git grep -hoE '\bm[A-Za-z0-9._%+-]+@gmail\.com' -- | head -1)"
# commit-metadata identity floor: expect 351 name fields, 0 for the secondary mailbox
git log --all --format='%an' | sort | uniq -c | sort -rn
# scanner blindness: expect "no leaks found"
gitleaks detect --source . --config .gitleaks.toml --no-banner
# visibility: expect public
gh api repos/journeyoflife-org/jol-infrastructure --jq .visibility
```

Gate status expected on any branch carrying this record: `check-changelog-table.py` PASS,
`check-record-stamps.py --git` PASS, `check-doc-claims.py` PASS with debt A=1 B=8 C=1 D=1 unchanged,
`check-tracked-secrets.sh` PASS. This file is documentation under `docs/compliance/evidence/` and is
not in the stamp checker's `DEFAULT_FILES` corpus.

## 11. Rollback

`git revert <merge commit of this PR>` — the record mutates no host, no configuration and no existing
evidence row. If option B is later executed, its rollback is `git restore` of the three files in §1
from the commit preceding it, plus an appended dated section here recording what was restored.

## 12. References

- `docs/compliance/erasure-log.md` — policy summary items 1–2 (copies are not rewritten; the residual is
  declared), §D-4 (operator = sole owner & DPO), header confidentiality rule.
- `docs/compliance/evidence/incident-20261022-pbs-token-secret-exposure.md` — structural precedent for
  an exposure record; source of the "value deliberately not recorded here" convention.
- `docs/compliance/evidence/incident-20260925-prox01-root-password-exposure.md` — second precedent.
- `docs/compliance/evidence/pbs01-admin-ssh-20261022.txt` §21a/§23b and
  `docs/runbooks/hv01-storage-backup-reconfiguration.md` — the artifacts carrying the values, and the
  reason they carry them (proof that failure-alert transport was dead).
- hub `docs/adr/0007-repository-visibility-classification.md` §1–3 and hub
  `docs/adr/0016-self-hosted-forge-governance-gate.md` §0 **R2** — the classification test and the
  2027-02-11 expiry of the public interim.
- `docs/compliance/evidence/erratum-admin-bypass-necessity-20261229.md` (PR #361, merged as `6f06f609`) — why `BLOCKED` and
- `docs/compliance/evidence/owner-override-jol-pr361-20261230.md` (`JOL-OWNEROVR-20261230-01`, same merge) — records that this
  base was reached through an admin squash after a plain squash was refused, so a reader of §4's tolerance finding has the
  contemporaneous authorisation trail for the revision these locators cite.
  stamp-binding statistics must be read as what they measure, not as what they imply.

---

## 13. Erratum (2026-12-30T20:23:07Z): §2's "`main` now" row has expired - the revision figures were right, the word "now" was not

Sections 1-12 and the existing Change History rows are left **verbatim** above, per the append-only
precedent used by `owner-override-jol-pr312-20261224.md` section 8 and by PR #361's own correction pass.
One statement in section 2 needs correction, and it is a statement about the **present tense**, not about a
revision. Quoted exactly as it stands in section 2:

> | `6f06f609` — `main` now, #361 merged | **`:218`** | both #361 rows are now on `main` |

Re-resolved by `grep -n '2026-10-23T19:50:00Z'` against each commit on 2026-12-30T20:23:07Z:

| Revision | Locator | Standing of the section-2 claim |
| --- | --- | --- |
| `6f06f609` | **`:218`** | **still true for that revision** - nothing in the table's numbering was wrong |
| `fae1ed9a` - `main` since PR #362 merged at 2026-12-30T20:18:55Z | **`:220`** | the word "now" has expired; two further rows (this record's own row and its merge-authorisation row) were inserted above the target |
| `ba4efa8` - branch head carrying sections 13 and 14 | **`:221`** | measured **after** the insert, never predicted; superseded one commit later by the merge-authorisation record, whose row is the fourth insertion |
| the commit carrying this section (SHA deliberately absent - see below) | **`:222`** | measured after that row was inserted; the SHA of this commit is not written here, because a commit hash covers this file's own bytes and the row would then be false by construction - it is recorded in the PR comment instead. Note the irony this section exists to teach: the previous version of this row read "head of this erratum's branch", a deictic label of exactly the kind section 2 condemns - so it is now keyed to a named commit |

**The defect was a deictic term inside a revision-indexed table.** `HEAD`, "live `main`" and "now" are
resolved by whatever the reader has checked out, so they cannot be recorded facts. Every figure in section 2
was measured against a named commit and remains correct for that commit; the sentence wrapping it was the
error. The remedy for a reader is unchanged and is already stated in section 2: resolve by **content** using
section 10's recipes, and cite the revision you resolved against.

**What this erratum deliberately does not do.** It does not rewrite any existing CHANGELOG row: exactly one
row is appended: at head `ba4efa8` `git diff --numstat origin/main HEAD -- CHANGELOG.md` reported
**1 0**, and at the final head it reads **`2 0`** - the added row for the merge-authorisation record is
the difference, and **zero** deletions is the invariant that carries the argument, which is the measurable distinction between appending and rewriting - the latter being
the act section 4 shows no gate detects. It redacts nothing, so the personal data section 1 inventory
remains on `main` exactly as described. It does not alter section 7's recommendation, the record's
**OPEN** status, or the determination owed by the owner, and it adds no `erasure-log.md` entry, consistent
with section 6.

---

## 14. Reader convenience (2026-12-30T21:23:25Z): PR #362's pushed head, resolved to 40 characters - convenience, not correction

**Nothing is being corrected here.** Section 13 corrected a phrase; this section adds a value that was never
wrong by being absent. `owner-override-jol-pr362-20261230.md` states its position deliberately, and it is
still the better rule for a file talking about itself:

> Final head | Deliberately **not** quoted in this file: a commit hash covers this file's own bytes, so any
> SHA written here would be false by construction. The merged head is pinned by `--match-head-commit`, named
> in the bypass comment, and provable from the merge commit

That refusal holds for the commit containing the refusal. It does **not** forbid a *later* commit from naming
an *earlier* one, which is what this section does: `2735e6c...` is the head PR #362 was merged from, not the
commit carrying these words. So the values below are safe to record and worth recording, because the only
prior reference was the 7-character form in the bypass comment, and an abbreviation that is transcribed rather
than copied can silently diverge past its prefix - one already did in a working note during this thread, where
the tail after `2735e6c` was wrong while the prefix stayed right. A 40-character object ID cannot be half
correct.

| Item | Value | How any reader re-derives it |
| --- | --- | --- |
| PR #362 head ref | `2735e6ce4d7939477bd1cd300fea4c749d261770` | `git fetch origin refs/pull/362/head && git rev-parse FETCH_HEAD` |
| PR #362 merge commit on `main` | `fae1ed9a62b805a16f1b4c62a287339b7add2afc` | `gh api repos/journeyoflife-org/jol-infrastructure/pulls/362 --jq .merge_commit_sha` |
| Merged at | 2026-12-30T20:18:55Z | same call, `--jq .merged_at` |
| This record at that head | `d47268097ce1b7a44534f388aca5a71449a389ec` | `git rev-parse refs/remotes/gh/362:docs/compliance/evidence/pii-exposure-operator-contact-20261230.md` |
| `CHANGELOG.md` at that head | `93d860f4e3005eebf94422fdcf4b3653983b6caf` | `git rev-parse refs/remotes/gh/362:CHANGELOG.md` |
| The override record at that head | `9a5c1baebb4f9b7ffec189586395f5d3c8e16ef6` | `git rev-parse refs/remotes/gh/362:docs/compliance/evidence/owner-override-jol-pr362-20261230.md` |

`refs/pull/N/head` is retained by the forge after the branch itself is deleted, which is what makes the
abbreviated form durable as well as this file's claims checkable; `git merge-base --is-ancestor` confirms the
interim revisions that were superseded by `--force-with-lease` during that PR's rebase remain reachable
*through that ref* rather than having vanished with the branch. Two revisions are therefore pinned here in
full. This PR's **own** superseded head is deliberately not stated: it advances the moment this section is
pushed, so the value is recorded in the PR comment instead - which is exactly the discipline the row
quoted above says it follows.

This section adds no personal data, names no secret, changes no determination in section 7, and does not
modify any existing CHANGELOG row: this PR still appends exactly one row, and `git diff --numstat
origin/main HEAD -- CHANGELOG.md` reported **1 0** at `ba4efa8` and **`2 0`** once the
merge-authorisation record added its own row - in both cases with **zero** deletions, which is the property being asserted.

## Change History

| Date | Change | Evidence |
|------|--------|----------|
| 2026-12-30 | Third pass on this PR, before landing: added section 14 (reader-convenience head pin, not a correction) and amended three sentences in sections 13 and 14 that the merge-authorisation record's own CHANGELOG row would otherwise falsify - the `1 0` numstat figures and the deictic `head of this erratum's branch` locator label. Superseded wording is preserved inline rather than deleted. Sections 1-12 remain verbatim. | probes h1-h7; `git diff --numstat origin/main HEAD`; `grep -n` per revision |
| 2026-12-30 | Appended section 13 as a dated erratum. The section 2 table row for `6f06f609` paired a correct measured locator with the phrase "`main` now", which expired when PR #362 landed (`fae1ed9a`, 2026-12-30T20:18:55Z): the subject row is at `:220`, not `:218`. No earlier section was edited; the branch locator in the new table was measured after this correction's own row was inserted, because the insert moves the target by one again. | `grep -n` per revision on 2026-12-30; `git diff --numstat origin/main HEAD -- CHANGELOG.md` = `1 0`; probes e1/e2 |
| 2026-12-30 | Re-resolved after PR #361 merged: §2's locator claim was rewritten as a per-revision table (measured `:216` / `:217` / `:218` / `:218` / `:219`) because the paragraph it replaced asserted a single live `main` position that the merge had already invalidated; §1's counts were re-verified unchanged on `6f06f609`; the branch was rebuilt onto `6f06f609` by reset-and-reapply with the record blob kept byte-identical, superseding head `0bbfeae`, and the row re-inserted by computed stamp position rather than line number. | `git merge-tree` between the two heads had already returned `rc=1 CONFLICT (content): Merge CHANGELOG.md`; locators by `grep -n 2026-10-23T19:50:00Z` per revision; `git diff --numstat origin/main HEAD -- CHANGELOG.md` = `1 0`; probes r15/r16. |
| 2026-12-30 | Corrected two claims in this record after measuring them: the exposure window is **60 days on `main`**, not 68 — `7a7fd90` (2026-10-23) is **not an ancestor of `main`** and the row only reached `main` in `fe13218` (2026-10-31), so the draft had read the row's event stamp as its publish date, the same conflation §4 warns about; and egress IPv4 #2 occupies **2 lines in 2 files**, not 3. The withholding statement was narrowed to name its own exception (the sending domain), and §2 gained the observation that this branch's own insert moved the target row to `:217`. | `git merge-base --is-ancestor` 7a7fd90 origin/main → false; `git branch -a --contains 7a7fd90`; `git ls-remote --heads`; probes p16/p17. Also disclosed as a near-miss: an earlier pass of this record stated 143 reachable `CHANGELOG.md` blobs, typed before the counting command returned; the measured value is 191 and is what now stands — the same failure mode §4 exists to catch, reproduced here in the draft. |
| 2026-12-30 | Record created. Measures 4 mailbox lines / 3 files and 7 public-IPv4 lines / 3 files on `origin/main` `3754399`; shows a tip-tree edit is not a redaction (`git log -S` still returns `fe13218` after the edit, and the edit adds a third commit); records the measured control gaps that `check-record-stamps.py --git` **passes** on an in-place rewrite of a historical row (bound count `1143/1145` → `1145/1145`, blame moved to `33a8376c`) and that `gitleaks` with this repository's own config reports **0 findings over 363 commits**; determines this is an Art. 5(1)(c)/(f) finding and **not** an Art. 17 register entry; recommends the ADR-0016 R2 visibility flip over redaction; rejects history rewrite. | this document; probes `p1`–`p12` on the operator workstation 2026-12-30; `git blame` / `git log -S` / `gitleaks` output transcribed in §3–§5 |
