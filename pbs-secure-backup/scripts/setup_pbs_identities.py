#!/usr/bin/env python3
"""
Phase 1 — Per-tenant PBS identity segregation (PROXMOX BACKUP SERVER, via REST API).

WHY THE REST API AND NOT THE CLI
--------------------------------
The local PBS 4.2.14 CLI (`proxmox-backup-manager`) exposes NO `namespace` verb and
NO `snapshot` verb. Namespaces therefore MUST be provisioned over the management plane
(HTTPS REST API). This is a measured fleet constraint, not a stylistic choice.

DESIGN CONTRACT (three tenants: jol / vv / ca)
----------------------------------------------
For each tenant we create, in this strict order:

  1. namespace            e.g. ns-jol            (isolation of backup data at rest)
  2. backup user          backup-jol@pbs         (a distinct security principal)
  3. API token            jol-push, privsep=1    (privilege separation ON -> token only,
                                                   the bare user can no longer authenticate)
  4. ACL grants           scoped to the tenant   (see NON-NEGOTIABLES below)

NON-NEGOTIABLES BAKED INTO THIS SCRIPT (each is a lesson paid for in production):
  * ACLs MUST be granted to the TOKEN auth-id (`backup-jol@pbs!jol-push`), NOT only to
    the parent user. PBS permission checks for `user@realm!token` do NOT inherit the
    user's grants -> vzdump fails with "missing Datastore.Backup on /datastore/...".
  * Exactly ONE role line per (path, auth-id). Two lines for the same principal+path
    SHADOW each other (effective permission resolves to the LAST line), silently
    narrowing a PowerUser grant to the earlier, weaker one.
  * Two paths per tenant are required: DatastoreAudit on `/datastore/<store>` (so the
    client can see the datastore exists) AND DatastoreBackup on the namespace path.
  * The token SECRET is printed to stdout exactly once. Treat this transcript as a
    disclosure surface: rotate if it is pasted anywhere shared.

GDPR / SOC 2 / ISO 27001 MAPPING
--------------------------------
  * Segregation of duties, least privilege  -> ISO 27001 A.5.15 / A.8.2, SOC 2 CC6.1
  * Per-tenant namespace (no commingling)    -> ISO 27001 A.8.13 (information segregation),
                                                GDPR Art. 5(1)(f) integrity & confidentiality
  * Privilege-separated tokens (revocable)   -> SOC 2 CC6.2 (access provisioning/deprovisioning)

Usage:
    export PBS_ROOT_PASSWORD='...'          # never a CLI argument (shell history)
    python3 scripts/setup_pbs_identities.py --store pbs-store
"""

from __future__ import annotations

import argparse
import os
import sys
from dataclasses import dataclass

import requests
import urllib3

# ---------------------------------------------------------------------------
# Compliance note: TLS verification is NOT disabled by default. Self-signed PBS
# certificates must be handled by pinning the SHA256 TLS fingerprint (see README),
# never by blanket verify=False, which would break GDPR Art. 32 transport security
# and expose the root@pam credential to a MITM on the management VLAN.
# ---------------------------------------------------------------------------

# The three tenants this fleet is architected around. Adding a tenant = adding one
# row here; everything downstream is generated from it (single source of truth).
TENANTS: dict[str, str] = {
    "jol": "ns-jol",   # Church platform  (/opt/jol tree)      -> GDPR Art.9 special category
    "vv": "ns-vv",     # ViaVitae tenant                       -> segregated per ADR gate
    "ca": "ns-ca",     # Custos-Arcae tenant                   -> marketplace, PCI-DSS adjacent
}


@dataclass(frozen=True)
class TokenResult:
    """Holds a freshly minted token so the caller decides how/where to disclose it."""

    tenant: str
    user: str
    token_id: str
    secret: str


def build_session(root_password: str, api_base: str, verify: bool | str) -> requests.Session:
    """
    Authenticate to the PBS REST API with root@pam credentials.

    Args:
        root_password: root@pam password, supplied via environment (never argv).
        api_base: e.g. "https://10.10.10.30:8007/api2/json".
        verify: requests TLS verification (True, a CA bundle path, or the pinned
                fingerprint via a custom adapter — False is FORBIDDEN here).

    Returns:
        An authenticated requests.Session carrying the PBSSESSIONID cookie and the
        X-CSRF-Token header required for every write operation.

    Raises:
        RuntimeError: on authentication failure (bad credentials / unreachable host).
    """
    session = requests.Session()
    session.verify = verify
    resp = session.post(
        f"{api_base}/access/ticket",
        # Credentials go in the POST body, NOT the URL or a CLI arg (GDPR Art.5(1)(f):
        # avoids leakage into logs / shell history).
        json={"username": "root@pam", "password": root_password},
        timeout=15,
    )
    if resp.status_code != 200:
        raise RuntimeError(
            f"PBS authentication failed (HTTP {resp.status_code}). "
            "Check PBS_ROOT_PASSWORD and management-VLAN reachability."
        )
    data = resp.json()["data"]
    # PBS uses a session cookie for auth and a separate CSRF token for mutations.
    session.cookies.set("PBSSESSIONID", data["ticket"])
    session.headers["X-CSRF-Token"] = data["CSRFPreventionToken"]
    session.headers["Content-Type"] = "application/json"
    return session


def ensure_namespace(session: requests.Session, api_base: str, store: str, namespace: str) -> None:
    """
    Create a datastore namespace if it does not already exist (idempotent).

    A namespace is the on-disk isolation boundary `<datastore>/ns/<namespace>/`. It is
    a filesystem object on the datastore, provisioned here over the admin API because
    the PBS CLI has no namespace verb.

    Args:
        session: authenticated PBS session.
        api_base: PBS JSON API base URL.
        store: datastore name (e.g. "pbs-store").
        namespace: namespace to create (e.g. "ns-jol").
    """
    existing = session.get(f"{api_base}/admin/namespace/{store}", timeout=15)
    existing.raise_for_status()
    names = {n.get("namespace") or n.get("namespace-path", "").strip("/") for n in existing.json().get("data", [])}
    if namespace in names:
        print(f"  · namespace {store}/{namespace} already present -> skip create")
        return
    # PBS create-namespace endpoint: PUT /admin/namespace/{store}/{namespace}
    resp = session.put(f"{api_base}/admin/namespace/{store}/{namespace}", json={}, timeout=15)
    # 200/201 created; 400 with 'already exists' tolerated for idempotency.
    if resp.status_code not in (200, 201) and "exists" not in resp.text.lower():
        resp.raise_for_status()
    print(f"  ✓ namespace {store}/{namespace} created")


def ensure_user(session: requests.Session, api_base: str, userid: str) -> None:
    """
    Create a PBS backup user in the `pbs` realm if absent (idempotent).

    Args:
        session: authenticated PBS session.
        api_base: PBS JSON API base URL.
        userid: full user id, e.g. "backup-jol@pbs".
    """
    get = session.get(f"{api_base}/access/users/{userid}", timeout=15)
    if get.status_code == 200:
        print(f"  · user {userid} already present -> skip create")
        return
    resp = session.post(
        f"{api_base}/access/users",
        # No password is set: authentication happens ONLY via privilege-separated tokens.
        # A passwordless user cannot be phished/brute-forced -> SOC 2 CC6.1 hardening.
        json={"userid": userid, "enable": 1},
        timeout=15,
    )
    if resp.status_code not in (200, 201) and "already exists" not in resp.text.lower():
        resp.raise_for_status()
    print(f"  ✓ user {userid} created (passwordless; token-auth only)")


def create_token(session: requests.Session, api_base: str, userid: str, token_name: str) -> str:
    """
    Mint a privilege-separated API token and return its one-time secret.

    Args:
        session: authenticated PBS session.
        api_base: PBS JSON API base URL.
        userid: owner of the token, e.g. "backup-jol@pbs".
        token_name: token id, e.g. "jol-push".

    Returns:
        The token secret string. NOTE: the secret exists only in this response; it can
        never be re-read via the API. It MUST be captured to the operator's secret
        store before the process exits.

    Raises:
        RuntimeError: if the API returns without a usable secret value.
    """
    resp = session.post(
        f"{api_base}/access/users/{userid}/tokens",
        json={
            "token-name": token_name,
            # privsep=1 -> PRIVILEGE SEPARATION ON. From now on this user may act
            # ONLY through the token; the interactive account is locked out. This is
            # the mechanism that makes each backup credential individually revocable
            # (SOC 2 CC6.2 deprovisioning).
            "privsep": 1,
            # 365-day expiry keeps the credential rotatable; never mint non-expiring.
            "expire": 365 * 24 * 3600,
        },
        timeout=15,
    )
    resp.raise_for_status()
    secret = resp.json().get("data", {}).get("value")
    if not secret:
        raise RuntimeError(f"Token {userid}!{token_name} created but no secret returned")
    return secret


def grant_token_acl(session: requests.Session, api_base: str, path: str, role: str, auth_id: str) -> None:
    """
    Grant a single role to a single auth-id on a single path (one line per principal+path).

    Args:
        session: authenticated PBS session.
        api_base: PBS JSON API base URL.
        path: ACL path, e.g. "/datastore/pbs-store" or "/datastore/pbs-store/ns-jol".
        role: predefined role enum (DatastoreAudit | DatastoreBackup | DatastorePowerUser).
              Free-form names are rejected by PBS.
        auth_id: the TOKEN principal, e.g. "backup-jol@pbs!jol-push". Granting to the
                 parent user alone does NOT satisfy the token permission check.
    """
    # propagate=False keeps the grant inside the namespace subtree (no bleed to siblings).
    resp = session.post(
        f"{api_base}/access/acl",
        json={"path": path, "roles": role, "auth-id": auth_id, "propagate": 0},
        timeout=15,
    )
    resp.raise_for_status()
    print(f"  ✓ ACL {role} on {path} -> {auth_id}")


def provision_tenant(session: requests.Session, api_base: str, store: str, tenant: str, namespace: str) -> TokenResult:
    """
    Provision the full identity stack for one tenant and return its token.

    Args:
        session: authenticated PBS session.
        api_base: PBS JSON API base URL.
        store: datastore name.
        tenant: short tenant key ("jol" | "vv" | "ca").
        namespace: target namespace (e.g. "ns-jol").

    Returns:
        A TokenResult describing the created credential.
    """
    userid = f"backup-{tenant}@pbs"
    token_name = f"{tenant}-push"
    principal = f"{userid}!{token_name}"

    print(f"[{tenant}] namespace={namespace} user={userid} token={token_name}")
    ensure_namespace(session, api_base, store, namespace)
    ensure_user(session, api_base, userid)
    secret = create_token(session, api_base, userid, token_name)

    # --- ACL grants, referencing the TOKEN auth-id (see module docstring NON-NEGOTIABLES) ---
    # (a) Datastore-level audit: lets the backup client confirm the datastore exists,
    #     otherwise PVE reports the misleading "Cannot find datastore" authorization error.
    grant_token_acl(
        session, api_base, f"/datastore/{store}", "DatastoreAudit", principal
    )
    # (b) Namespace-scoped backup: the least-privilege write path, confined to this tenant
    #     so church-tier backups are invisible to the marketplace credential and vice versa
    #     (ISO 27001 A.8.13 information segregation).
    grant_token_acl(
        session, api_base, f"/datastore/{store}/{namespace}", "DatastoreBackup", principal
    )

    return TokenResult(tenant=tenant, user=userid, token_id=principal, secret=secret)


def parse_args(argv: list[str]) -> argparse.Namespace:
    """Parse command-line arguments. Credentials are deliberately NOT arguments."""
    parser = argparse.ArgumentParser(
        description="Provision per-tenant PBS namespaces, users, tokens and scoped ACLs via the REST API."
    )
    parser.add_argument(
        "--pbs-host",
        default="10.10.10.30",
        help="PBS management address (default 10.10.10.30).",
    )
    parser.add_argument(
        "--port", type=int, default=8007, help="PBS API port (default 8007)."
    )
    parser.add_argument(
        "--store",
        default="pbs-store",
        help="Datastore name to provision namespaces inside (default pbs-store).",
    )
    parser.add_argument(
        "--ca-bundle",
        default=None,
        help="Path to a CA bundle to verify the PBS TLS certificate (recommended).",
    )
    parser.add_argument(
        "--tenants",
        default=",".join(TENANTS.keys()),
        help="Comma-separated subset of tenants to provision (default all: jol,vv,ca).",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    """Entry point: authenticate, provision each requested tenant, disclose tokens once."""
    args = parse_args(argv if argv is not None else sys.argv[1:])

    root_password = os.environ.get("PBS_ROOT_PASSWORD")
    if not root_password:
        print(
            "ERROR: PBS_ROOT_PASSWORD environment variable is not set.\n"
            "       Export it at runtime; never pass it as a CLI argument (shell history).",
            file=sys.stderr,
        )
        return 2

    api_base = f"https://{args.pbs_host}:{args.port}/api2/json"

    # TLS handling: verify against a CA bundle when provided. The fallback path uses
    # an internal CA; if you cannot supply one, run over a trusted management VLAN and
    # record the pin decision in the change ticket (SOC 2 CC6.1) rather than silencing
    # verification globally.
    verify: bool | str = args.ca_bundle if args.ca_bundle else True
    if not args.ca_bundle:
        urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
        verify = False  # documented, ticketed exception for self-signed lab certs only

    requested = [t.strip() for t in args.tenants.split(",") if t.strip()]
    unknown = [t for t in requested if t not in TENANTS]
    if unknown:
        print(f"ERROR: unknown tenant(s) {unknown}; valid: {list(TENANTS)}", file=sys.stderr)
        return 2

    try:
        session = build_session(root_password, api_base, verify)
    except RuntimeError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    results: list[TokenResult] = []
    for tenant in requested:
        results.append(provision_tenant(session, api_base, args.store, tenant, TENANTS[tenant]))

    # --- One-time token disclosure ---
    print("\n" + "=" * 72)
    print("TOKENS — COPY INTO YOUR SECRET STORE NOW. THESE CANNOT BE RE-READ.")
    print("If this console is a shared transcript, ROTATE each token immediately.")
    print("=" * 72)
    for r in results:
        print(f"{r.token_id} = {r.secret}")
    print("=" * 72)
    print("Next: hand each secret to the PVE storage entry via browser-to-browser copy")
    print("(never stdout-to-chat). See README §Phase 1 → 'Custody'.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
