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

- **Approver**: [[@JourneyOfLife]]  Date: ______
