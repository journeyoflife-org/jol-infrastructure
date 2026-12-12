# 06-PROTECT-PREREQ — snapshot protection (N-2) — needs one human step first

> `06-protect-snapshots.sh` runs via `proxmox-backup-client`, which needs an authenticated
> session on pbs01. Over non-interactive SSH there is no cached login, so the script aborts
> (proven 2026-12-09: `p0-06-dry.txt`). **The login is a human step; the password must never
> reach the agent, a script, an env var, or shell history.**

## Step 1 — HUMAN, in a pbs01 terminal (interactive)
```bash
# RUNS ON: pbs01 (operator's own root shell)
proxmox-backup-client login --repository root@pam@localhost:pbs-store
# password typed at the prompt only. proxmox-backup-client status should then show the user.
```

## Step 2 — Qoder, on `GO P0b`
```bash
# DRY (default): enumerate + confirm 'green-try' is EXCLUDED
ssh pbs01 'bash -s' < scripts/pbs01-remediation/06-protect-snapshots.sh
# APPLY after the human reviews the list (name the weekly/monthly epochs, or PROTECT_ALL_NONTEST=1):
ssh pbs01 'APPLY=1 I_HAVE_A_CHANGE_TICKET=yes PROTECT_TIMES="<e1,e2,...>" bash -s' \
  < scripts/pbs01-remediation/06-protect-snapshots.sh
```

## Step 3 — verify (read-only)
```bash
# RUNS ON: pbs01
proxmox-backup-client snapshot list vm/210 --repository root@pam@localhost:pbs-store --ns jolarca-hv03 --output-format json \
  | python3 -c 'import json,sys; [print(s["backup-time"],"protected=",s.get("protected"),"comment=",s.get("comment","-")) for s in json.load(sys.stdin) if s.get("backup-id")=="210"]'
```
Expected: intended weekly/monthly groups `protected=True`; the **`green-try`** manual test stays
`protected=False`.

## Guardrails
- Do NOT modify `06` to bypass the login or to pass a password in argv.
- Protection is **defense-in-depth only** — defeatable by single-factor `root@pam` until H-4
  closes, and NOT true immutability until the off-site object-lock target (#178/H-3). Record
  N-2 as "mitigated", never "closed", from this step alone.
