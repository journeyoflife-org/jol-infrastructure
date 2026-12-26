# Runbook: Escrowing an internal CA private key (openssl-ca estate services)

**Change class:** secrets / key custody · **Executor:** owner only · **Agent role:** drafts,
verifies, never handles key material.
**Governing regime:** `docs/compliance/sops-age-key-custody-plan.md` (C4, APPROVED). This
runbook is *how* a secret joins that regime; the register (§3b) is *what* joined it.

> ⚠ `docs/runbooks/certificate-renewal.md` is **not** this path. It describes cert-manager and
> Let's Encrypt on Kubernetes — legacy EKS-era content that does not apply to the estate's
> hand-rolled openssl CA. It is flagged for correction as its own change class.

## 0. Gate 0 — prove the recipient can actually decrypt (do this first)

Escrowing to a public key whose private half nobody can reconstruct produces a blob that is
**indistinguishable from deletion**. Before any wrap:

```bash
# RECIPIENT is taken from the repo, never typed from memory
R=$(grep -m1 -oE 'age1[a-z0-9]+' .sops.yaml)
echo "recipient: ${R:0:9}…${R: -6}"            # prefix/suffix only
# Reconstruct the age identity per C4 §2 D1–D4 (2 of 3 shares, ssss-combine), into a
# tmpfs-backed file with mode 600 — never into a repo path or $HOME by default.
age --decrypt -i /dev/shm/age-id-$$ -o /dev/null <(printf 'age-encryption.org/v1\n') 2>&1 | head -1
rm -f /dev/shm/age-id-$$
```

**Gate 0 pass criterion:** a previously encrypted fixture in the tree (or a throwaway fixture
made in this session and destroyed) round-trips to a recorded sha256. If no such fixture can
be decrypted, **stop**: that is a custody incident affecting every `*.enc.yaml`, and it must be
repaired before any new secret is wrapped.

Measured 2026-12-26, this gate is **open**: `~/.config/sops/age/keys.txt` is absent on the
workstation, `DR-JOL*` is not mounted, and no Vaultwarden answers `127.0.0.1:8090` locally or
on `terraform.jol.lan` (`10.60.60.33`: 8090/8080/443 all closed). Nothing has been shown to be
broken — but nothing has been shown to work either.

## 1. What is escrowed, and what is not

| Object | Escrow? | Why |
|---|---|---|
| `ca.key` | **yes** | only material that can sign; loss forces a new trust anchor on every client |
| `ca.crt` | **yes** | pairs with the key; lets a restore self-prove identity |
| `ca.srl` | **yes** | serial counter; a restored CA without it can re-issue a **duplicate serial**, which some stacks treat as a revoked/ambiguous chain |
| `tls.key` / leaf | **no** | regenerable and re-signable in minutes once the CA is available |
| index/CRL files | n/a | this CA is ad-hoc openssl: no `index.txt`, no CRL, no `openssl.cnf` database |

## 2. Wrap (streaming — plaintext never lands on any disk)

```bash
set -o pipefail                                   # a dead ssh must not yield a short blob
R=$(grep -m1 -oE 'age1[a-z0-9]+' .sops.yaml)
OUT=/mnt/<custody-media>/custody/jol-internal-ca-$(date -u +%Y%m%dT%H%M%SZ).tar.age
ssh -T ca-lab-admin@<host> 'sudo tar cf - -C /etc/ssl yougile-ca' | age -r "$R" -o "$OUT"
echo "wrapped rc=$? size=$(stat -c %s "$OUT")"      # expect ≈ blob of 4.1 KB input
```

`pipefail` is load-bearing: without it, an ssh auth failure still writes a valid-looking
encrypted file containing nothing.

## 3. Verify without ever writing plaintext

```bash
age -d -i <age-identity> "$OUT" | tar xf - -O yougile-ca/ca.key \
  | openssl pkey -pubout 2>/dev/null | sha256sum | cut -c1-16
```

Compare that 16-char prefix against the **recorded anchor** (below). Success is a match —
nothing about the key itself is ever printed, and no decrypted file exists on disk.

Record in Git (public values only): CA subject, `notBefore`/`notAfter`, certificate
sha256 fingerprint, the pubkey-comparison prefix, blob filename + blob sha256, byte sizes,
date, custodian role, and the media identifier. Never: key material, share contents,
passphrases, or a Vaultwarden item name that carries a secret.

## 4. Copies and locations

Per C4 D2–D4, and never co-locating two shares of the same identity in one container:

1. **hot** — `custody/` on the on-site LUKS stick;
2. **cold** — second removable copy, sealed, **separate building**;
3. **cyber** — only if a live Vaultwarden instance is confirmed (Gate 0 evidence).

## 5. Restore rehearsal (the step that makes it an escrow)

Quarterly (C4 D5), on a scratch VM or a container, never on the live CA host:

1. reconstruct the age identity from 2 shares → `ssss-combine`;
2. decrypt the blob into a tmpfs;
3. `openssl x509 -in ca.crt -noout -pubkey | sha256sum` vs
   `openssl pkey -in ca.key -pubout | sha256sum` → **must match** (proves the pair survived);
4. **sign a throwaway CSR** with the recovered `ca.key` and verify the signature
   (`openssl x509 -req … | openssl verify -CAfile ca.crt`) — proves signing capability,
   which a mere file-hash match does not;
5. confirm `ca.srl` advanced without collision;
6. shred the tmpfs copies (`shred -u`) and record the rehearsal row: date, operator role,
   outcome, anchors compared — no material.
7. **Prove the identity *serves*, not that it exists.** A decrypted file on disk is not a usable
   identity: the age key must be accepted by `sops` from the standard location. Copy the **public**
   recipient stanza only (never the private block) into
   `docs/compliance/evidence/c4-rehearsal-recipient-age-jol.txt`, then on a clean machine run
   `sops --decrypt` against a scratch file wrapped for that recipient and confirm it succeeds. The
   evidence is the successful decrypt **plus** the recorded public key; possession of a decrypted blob
   attests nothing about recoverability.

> **Dated correction 2026-12-26 — this step 7 was missing when the plan was first drafted, and the
> PR body claimed a "receipt mechanism" that the file did not contain.** Steps 1-6 prove the key
> *bytes* survived; they never prove the identity is installable and accepted by `sops`. That is the
> same distinction this estate keeps re-learning — *declared is not enforced*, *exists is not serves* —
> applied to the escrow itself. Until step 7 has been executed once, no register row may be marked
> "proven"; this is why C4 §3b still reads `rehearsal: —` for `age-jol`.

## 6. Stop conditions

- Gate 0 unrecoverable → stop, raise a custody incident, do not wrap.
- `PAIR_MATCH=NO` on the live host → stop; the on-disk key is not the key that issued the cert.
- Any step that would write plaintext `ca.key` outside the streaming pipe → abort.
- **Do not perform the wrap through Ansible.** `record_vars`, `log_plays` callbacks and task
  output would persist key material into logs and possibly the transcript. Human terminal only.
- Never bundle removal of the original with the wrap. Removal is its own approved operation —
  and normally there is **no removal**: the live key stays on the host by design.
- No key material, and never a Vault path carrying a secret, in Git, a ticket, a PR, a chat
  window, or shell history that is later captured.

## 7. Rollback

Escrow is additive: delete the encrypted copies (`shred -u` on media, delete the Vaultwarden
item if used) and remove the §3b row via a dated correction. The host is never modified by this
runbook — if it is, that is a defect.

## 8. If the key is lost

Re-issue: new CA (same procedure as `yougile_server` `40_pki.yml`, which deliberately will not
overwrite an existing `ca.crt`) → re-sign every leaf → **redistribute the trust anchor to every
client** (per-machine, not estate-wide; today that is the operator workstation only) →
update `~/.local/share/jol-ca/` and `/usr/local/share/ca-certificates/` on each → re-verify with
`curl` that needs neither `-k` nor `--cacert`. Budget an hour per client class and treat it as a
maintenance window, because TLS-dependent services will error until their anchor is updated.
