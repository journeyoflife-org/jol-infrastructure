# scripts/yougile — operational tooling for the boxed YouGile server (VMID 316)

Moved out of `/root` on the guest on 2026-12-26 (see
`changes/CHG-hv02-yougile-codify.md`). None of these files contains a secret;
each reads credentials from a `0600` path on the host and never echoes them.

| Script | Runs on | Purpose |
|---|---|---|
| `bootstrap-hierarchy.py` | the guest (`sudo python3`) | Idempotently create the Journey Of Life structure: 4 projects, Delivery/Governance boards, six columns each, six string-stickers. Uses the instance's own OpenAPI (`GET /api-json`) shapes: list envelopes are `{paging, content}`, company id comes from `GET /api-v2/companies`, and `idempotencyKey` is sent only where the schema accepts it. Paced 1.5 s against the documented 50 req/min/company limit; retries on 429. |
| `mint-api-key.sh` | the guest (`sudo bash`) | Mints an `/api-v2` key via `POST /api-v2/auth/companies` then `POST /api-v2/auth/keys`. Prompts for credentials on the operator's terminal, sends bodies over stdin (never argv), shreds raw responses, stores the key `0600`, then verifies with `GET /api-v2/users/me`. There is **no API-key screen** in the boxed UI. |
| `store-api-key.sh` | the guest (`sudo bash`) | Safe alternative for pasting an existing key: prompts with `read -rs`, rejects empty input, warns when the input contains whitespace (the tell of a pasted command), and verifies by a live authenticated GET. |
| `watch-company-pref.sh` | the guest (`sudo bash`) | Prints the persisted value + mtime of a company preference until it changes. Company preferences commit over the **websocket**, so HTTP access logs show nothing — this is the only reliable check that a UI Save landed. |
| `trace-company-save.sh` | the guest (`sudo bash`) | 150 s window combining nginx (non-heartbeat) traffic with the preference watch, for diagnosing a Save that appears to do nothing. |

## Credential handling rules that apply here

- `database/db.api-key.data` is keyed **by the secret itself** (`keys/<userId>/<apiKeyValue>`);
  never print key names, and never dump structure without masking keys as well as values.
- The MCP connection URL and the API key inherit admin rights — treat both as
  admin credentials, store them `0600` on the host, and never commit or paste them.
- Revocation proof is a live `401` from `GET /api-v2/users/me`, not the file:
  this app flushes memory to disk with lag.
