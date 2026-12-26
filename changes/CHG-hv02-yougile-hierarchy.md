# CHG-hv02-yougile-hierarchy — Journey Of Life board structure created on 316 via REST

**Status: APPLIED 2026-12-26 (agent-executed under owner instruction).**
**Date:** 2026-12-26  **Change class:** application configuration (YouGile content)  **Risk:** LOW (additive, idempotent, no host or network change)
**Authority:** ADR-0013 (YouGile = Journey of Life spoke-owned) · `changes/CHG-hv02-yougile-install.md` (#329) · owner instruction 2026-12-26.

## 0. Measured pre-state

- Company already titled **`Journey Of Life`**, id `c56123b5-2ea2-4f79-999d-55401876e154`.
- Seeded demo content from the boxed build: project **`Example Project`** (`df5fd44c-5312-41e4-9bc7-abd2dfe2ec2c`) with two Russian boards («Сайт для зоомагазина», «Develop…») and three Russian string-stickers (`Приоритет`, `Тип задачи`, `Устройство`), plus departments «Основной отдел» / «Подчинённый отдел».
- One account, `isAdmin: true`; licence **plan `platform`, valid until 2031-12-25**, seats 1 of 2.
- No API key existed. **The boxed UI has no API-key screen** — every `API key` / `apiKey` string under `public/` belongs to the Stoplight docs renderer and the Firebase error table. Keys are minted only via `POST /api-v2/auth/companies` then `POST /api-v2/auth/keys` (both require `login` + `password`), so the operator typed credentials at the guest prompt; raw responses were `shred -u` and the key stored `0600` at `/root/yougile-api-key` on 316 only.

## 1. How the API surface was established (not assumed)

`GET http://127.0.0.1:8001/api-json` on the instance returns its own **OpenAPI 3.0** document — *YouGile REST API v2.0*, **73 operations**. Three facts from it changed the implementation:

1. List endpoints return **`{paging, content}`**, not `items` — parsing the wrong envelope would have silently seen zero existing objects and duplicated everything on re-run.
2. `GET /api-v2/users/me` returns `id, email, isAdmin, realName, status, lastActivity` — **no company field**; the company comes from `GET /api-v2/companies`.
3. `idempotencyKey` exists on **projects / boards / columns** but **not** on `string-stickers` (schema is `name`, `icon`, `states`); sending it there fails validation. `columns` additionally requires `boardId` to be a UUID.

## 2. Created (all 201, ids from `GET` read-back)

| Object | Ids |
|---|---|
| Projects (4) | `custos-arcae` 21117cf2-73c4-4689-babd-559d143379ed · `journeyoflife` f675d7e4-b2e6-4ac7-bab4-e62c2918d625 · `viavitae` 623a8546-3bef-4c5c-8220-764238db3c4e · `jolarca` 1516a005-c7c0-44f2-afab-f87eecfa3c80 |
| Boards (8) | Delivery + Governance per project — ids in `/root/yougile-hierarchy.json` (0600, on 316) |
| Columns (48) | 6 per board: `Backlog, Ready, In progress, Review, Testing, Done` |
| String-stickers (6) | `security`(shield) `gdpr`(key) `blocked`(alarm) `backup`(box) `tenant`(user) `infra`(gear) |

## 3. Verification — read-back, not write acknowledgement

- `GET /api-v2/projects` → 5 (4 estate + 1 seeded demo).
- Per project: `boards=2 columns=12 titles=['Delivery','Governance']` — identical for all four.
- `GET /api-v2/string-stickers` → 9 (6 new + 3 seeded).
- **Idempotency proven by a second full run:** `columns: created=0 existed=48 failed=0`, no project/board/sticker re-created, identical counts.
- Runner retained at `/root/yougile_bootstrap.py` (0700, root) — re-runnable, paced 1.5 s against the documented **50 req/min/company** limit.

## 4. Portfolio timing — what was and was not measured

There is **no `portfolio` endpoint** among the 73 operations, so the portfolio view is client-side aggregation. Measured on loopback with the key: `GET /api-v2/projects` = **0.00 s**, four `GET /api-v2/boards?projectId=` = **0.01 s** total, repeated three times identically. **The data layer is not the risk to the <60 s target; the browser render is unmeasured** and needs one timed load in the client (owner action, §6).

## 5. Security findings surfaced by this work

- The boxed app has a native company setting **"Who can connect AI assistants (MCP)"**, currently **`All users`**. Any account could attach an agent carrying *its* rights. Restrict to administrators before a second user exists.
- The minted key inherits an **`isAdmin: true`** account → treat `/root/yougile-api-key` as an admin credential; it is the input to the open `yg-secret-custody` decision, and must not be copied into this repository.
- **No DELETE operation exists** for projects, boards, columns or stickers in the spec (deletes exist only for `users/{id}`, `projects/{id}/roles/{id}` and `auth/keys/{key}`). Rollback of this change is therefore UI deletion or guest restore — see §6.

## 6. Rollback path

1. Per object: delete in the UI (no API path exists).
2. Whole state: restore `ns/jol-hv02/vm/316/2026-12-26T02:50:03Z` (pre-install snapshot) — discards the app install as well.
3. Key revocation: `DELETE /api-v2/auth/keys/{key}` (supported), or remove it in the admin console.

## 7. Outstanding

- Demo content (`Example Project` + 2 Russian boards + 3 Russian stickers + 2 departments) — **owner decision: delete or keep as scratch**; deletion is destructive and API-unsupported.
- Desktop client still pointed at `yougile.com`; SMTP still placeholder; CA private key escrow; `/admin` exposure; #323 rename.
- Portfolio wall-clock measurement in the browser against the <60 s target.
