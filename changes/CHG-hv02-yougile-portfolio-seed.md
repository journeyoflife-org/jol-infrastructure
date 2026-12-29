# CHG-hv02-yougile-portfolio-seed — Portfolio board + 12 seed backlog tasks created on 316 via REST

**Status: APPLIED 2026-12-28 (agent-executed under owner instruction, S1 then S2).**
**Date:** 2026-12-28  **Change class:** application configuration (YouGile content)  **Risk:** LOW-MEDIUM — additive content, but **irreversible via the API (no DELETE for boards, columns or tasks)**
**Authority:** ADR-0013 (YouGile = Journey of Life spoke-owned) · `changes/CHG-hv02-yougile-hierarchy.md` · owner instructions "S1: Create Portfolio board" and "S2: Seed backlog tasks".

## 0. Measured pre-state

- Four estate projects (lowercase slugs), each with boards `Delivery` + `Governance` and the six standard columns; **all estate columns held 0 tasks** before this change. Verified live via `GET /api-v2/projects` / `boards` / `columns`.
- `custos-arcae` id `21117cf2-73c4-4689-babd-559d143379ed` carried only boards `Delivery`, `Governance` — **no `Portfolio`**.
- Credential read in-process from `/root/yougile-api-key` on the guest (validated by `GET /api-v2/users/me` → 200); **never printed, never copied into this repository.**

## 1. How the API surface was established (not assumed)

Read the instance's own OpenAPI (`GET /api-json`, "YouGile REST API v2.0") and resolved `$ref`s rather than trusting the operator-supplied prompt, which contained stale field names:

- Board create: **`POST /api-v2/boards`**, required `title` + `projectId`; `idempotencyKey` accepted.
- Task create: **`POST /api-v2/tasks`** (`/task-list` is GET-only), required `title`; `columnId` used to place the task; `idempotencyKey` accepted.
- **`DELETE` exists only for** `users/{id}`, `projects/{id}/roles/{id}`, `auth/keys/{key}` — **not** for boards, columns or tasks. So both S1 and S2 are programmatically irreversible; the only remedies are UI deletion, `PUT …/tasks/{id} {archived:true}` (soft-hide a task), or guest restore.
- Project objects expose `title` and `timestamp` (epoch ms), **not** `name`/`createdAt`; list envelopes are `{content, paging}`, so per-column totals must be read from `paging.count`, not `len(content)`.

## 2. Created

### S1 — Portfolio board (single write)

| Object | Id | Result |
|---|---|---|
| Board `Portfolio` in `custos-arcae` | `6a02e945-f40f-44c0-85a8-cbc61f25dcca` | `POST /api-v2/boards` → **HTTP 201**, guarded by a fresh `idempotencyKey` |

- Read-back `GET /api-v2/boards?projectId=21117cf2…` → boards `Delivery`, `Governance`, **`Portfolio` (count of Portfolio = 1, id matches)**.
- Follow-up read-back `GET /api-v2/columns?boardId=6a02e945…` → **`paging.count = 0`, empty** — the board was created with **no columns** (the API does not auto-populate the default six). Column seeding, if wanted, is a **separate** owner decision.

### S2 — 12 seed backlog tasks (3 per project Backlog)

Endpoints confirmed above; each `POST /api-v2/tasks` carried the resolved Backlog `columnId` and a per-task `idempotencyKey`. Titles:

1. `[Seed] Read AGENTS.md and confirm project rules`
2. `[Seed] Verify YouGile MCP read access from Qoder`
3. `[Seed] Link this task to an Obsidian decision note`

| Project | Delivery/Backlog column id | Writes |
|---|---|---|
| `journeyoflife` | `17a4fd84-bac6-4d29-ba01-b0adb924d26d` | 3 × HTTP 201 |
| `jolarca` | `d7f45807-4dd1-42c5-a361-84abd0e0c936` | 3 × HTTP 201 |
| `viavitae` | `acfde627-1a3e-4e29-a6bd-ecf0073e0485` | 3 × HTTP 201 |
| `custos-arcae` | `70d9d797-b207-4d56-8c79-87164b510db5` | 3 × HTTP 201 |

- **No task was written to any column other than `Delivery → Backlog`; no write to `Governance`; no board/column change; no DELETE.**
- Paced ~1.3 s/request against the documented **50 req/min/company** limit; 429 would back off (none hit).

## 3. Verification — read-back, not write acknowledgement

- `GET /api-v2/task-list?columnId=<backlog>&limit=200` for each project → **`paging.count = 3`** on all four Backlogs; **total = 12**.
- Portfolio board existence and emptiness proven by `GET /boards` and `GET /columns` (see S1 above).
- The audit scripts were **piped to `python3 -` over ssh and never written to the guest disk**; only a transient `/tmp/s2_plan.json` (slug→column-id map, non-secret) was created on the guest and can be removed.

## 4. Rollback path (no API DELETE)

1. **Board `Portfolio` / any columns:** UI deletion only, or restore a pre-change snapshot of VM 316.
2. **Seed tasks:** `PUT /api-v2/tasks/{id}` with `archived: true` to soft-hide (the only programmatic remedy), or UI deletion, or guest restore.
3. Nothing else was altered: no host, network, credential, ACL or application config touched.

## 5. Honest limits / residual

- **This is additive demo-grade content on a guest holding synthetic data**, not production tenant work — it establishes board/task scaffolding and proves the write path end to end.
- **Irreversibility is the real risk**, not the content: 1 board + 12 tasks cannot be removed through the API. Any future correction is UI-or-restore, so this record is the recovery anchor.
- **Left open (owner decision):** whether `Portfolio` gets a column set (and which), display-form project renames (a write), disposition of the seeded `Example Project` demo content, and repointing the desktop client off `yougile.com`.

## 6. S3 — Portfolio column set decided and applied 2026-12-29 (owner choice, agent-executed)

**Owner decision (2026-12-29):** of the four options offered — the estate six-column set, a portfolio-style
`Now/Next/Later/Done`, leaving the board column-less, or deleting the board by hand — the owner chose **the
estate six-column set**, and separately chose to **leave the Governance boards unseeded**.

### Measured pre-state (read-only, 13:46-13:47Z)

- `GET /api-v2/columns?boardId=6a02e945…&includeDeleted=false` → **0 columns**, so §S1's follow-up read still
  held six days later.
- Instance-wide enumeration: **5 projects** (`Example Project` + the four estate slugs, matching
  `scripts/yougile_to_github.config.json`'s mapping exactly), **11 boards**, **56 columns**, **39 tasks**
  (12 estate + 27 demo). Only the four `Delivery → Backlog` columns held tasks (3 each); all **24 Governance
  columns were empty**; the arithmetic `3 + 5 + (8 × 6) = 56` independently proves `Portfolio` was the only
  board with no columns.
- `GET /api-v2/companies` returned an **empty list** for this key, where the runbook §8 had recorded two
  companies. Deliberately **not reconciled here** and no conclusion drawn: the runbook read those values from
  disk, not from this endpoint, so the scopes differ.

### Applied

`POST /api-v2/columns` with body `{"title","boardId","idempotencyKey"}` — required fields taken from the
instance's own `/api-json` (`CreateColumnDto`: required `title`, `boardId`), not guessed. Each
`idempotencyKey` is derived **deterministically** as
`uuid5(NAMESPACE_URL, "custos-arcae/portfolio/<boardId>/<title>")`, so re-running the script cannot duplicate a
column; S2 used random keys, which only protect a retry inside a single process. Paced 1.6 s against the
50 req/min/company limit.

| Column | HTTP | id |
|---|---|---|
| `Backlog` | 201 | `53480f98-22a2-4a5b-9df8-1c54e2a4b855` |
| `Ready` | 201 | `e474e2e0-3bdb-458e-9f63-31d0f4c0755a` |
| `In progress` | 201 | `00e8f2cd-0644-4d31-afe3-0e1228f0426c` |
| `Review` | 201 | `58e4b8f6-9117-4af4-bf65-5eeda708d35b` |
| `Testing` | 201 | `b196d761-30c9-4270-88c9-74a86832b811` |
| `Done` | 201 | `b2d2765b-a502-4d02-841c-b0ab6ca82104` |

### Verification — read-back, not a write acknowledgement

`GET /api-v2/columns?boardId=6a02e945…&includeDeleted=false&limit=200` → HTTP 200, **`paging.count = 6`**,
titles returned in creation order `Backlog, Ready, In progress, Review, Testing, Done`. A column object carries
**no** ordering field (`order`, `position`, `priority`, `sort` all checked in the response — none present), so
sequence is creation order and the client renders what the API returns.

`In progress` kept that exact spelling deliberately: `scripts/yougile_to_github.py` matches a column whose title
lower-cased and de-spaced equals `inprogress`. A `Now/Next` set would have made this board permanently invisible
to the GitHub pilot **without any error** — the same vacuous-filter class as the two §12 probe defects.

## 7. §4 and §5 of this record are **wrong** about irreversibility — corrected, and proven

§4 and §5 say a board, its columns and its tasks "cannot be removed through the API" and that any correction is
UI-or-restore. That was inferred from the absence of an HTTP **DELETE verb** and it is too strong. Every
`Update*Dto` exposes a boolean `deleted` field — `UpdateColumnDto` properties are `boardId`, `color`, `deleted`,
`title`, described as *"Если true, значит объект удален"* — and `PUT /api-v2/columns/{id}` accepts it.

Proven on this board rather than cited, using a throwaway column:

1. `POST /api-v2/columns {"title":"zz-softdelete-probe", …}` → **201**, id `6333656d-519a-4731-9b29-6d5928b271e6`;
   the visible list became 7.
2. `PUT /api-v2/columns/6333656d…` with `{"deleted":true}` → **HTTP 200**.
3. `GET …?includeDeleted=false` → back to **6** columns, probe absent.
4. `GET …?includeDeleted=true` → 7 rows, the probe present with `deleted: true`.

**Consequences for this change class:**

- The six columns are **forward-repairable from the API**: rollback is one `PUT {"deleted":true}` per id in the
  table above. A wrong column set no longer requires a guest restore, which changes §4's risk rating.
- Soft-delete leaves a **tombstone** that `includeDeleted=true` still lists — hidden from the board, not purged.
  Hard purge remains a UI-or-restore act, so the probe's tombstone is a **known residual** named here.
- `{"archived":true}`, the remedy §4 offered for tasks, is a **different flag** and does not remove a task from
  `task-list`. §4 named the wrong mechanism.

## 8. Still open after S3 — owner-side only

| Item | Why this is not agent-actionable |
|---|---|
| Desktop client still `ESTAB` to `168.113.248.67:8443` (`yougile.com`), re-measured 13:29Z today | in-app GUI step — DoD line 6 |
| CA-key and backup-key custody with serving proofs | physical Shamir shares — DoD line 3 |
| Admin-account recovery: SMTP empty, so a lost password has no reset path | owner acceptance or an SMTP relay reference — DoD line 5's replacement item |
| Disposition of `Example Project` (27 demo tasks) and project display renames | now reversible by `PUT deleted:true`, so it is a content decision awaiting the owner, not a capability gap |

- **Approver**: [[@JourneyOfLife]]  Date: ______
