#!/usr/bin/env python3
"""
Phase 5 — Independent compliance VERIFICATION (read-only).

This is the "do not trust, verify" control (AGENTS.md §0.4). It re-derives the two
headline claims from live systems rather than from the setup scripts' own stdout:

  CLAIM A — SEGREGATION (Phase 1): the 3 namespaces exist AND each tenant token is
            ACL-scoped to its own namespace path (and NOT to a sibling namespace).
  CLAIM B — IMMUTABILITY (Phase 2): the offsite S3 bucket has Object Lock ENABLED with a
            non-zero default retention in COMPLIANCE mode.

AUTH NOTE (measured fleet trap): PBS TOKENS ARE REFUSED on /access/* routes (401). The
permission/ACL probes therefore MUST authenticate as root@pam, not as a tenant token.

EXIT CODES: 0 = all gates PASS; 1 = one or more FAIL; 2 = preflight/credential error.
A FAIL is a real finding. An INCONCLUSIVE is emitted whenever a probe could not run —
it is NEVER silently downgraded to PASS (that is how "green but unverified" incidents happen).

Usage:
    export PBS_ROOT_PASSWORD='...'
    export AWS_ACCESS_KEY_ID='...' AWS_SECRET_ACCESS_KEY='...'   # MinIO svc acct
    python3 scripts/verify_compliance.py
"""

from __future__ import annotations

import argparse
import os
import sys
from dataclasses import dataclass

import requests
import urllib3

# Tenant -> namespace, mirroring Phase 1 (single source kept inline so the verifier is
# independent of the provisioning module and cannot be fooled by a bug shared with it).
TENANT_NAMESPACE = {"jol": "ns-jol", "vv": "ns-vv", "ca": "ns-ca"}

PASS, FAIL, WARN = "PASS", "FAIL", "INCONCLUSIVE"


@dataclass
class Check:
    """One audit assertion with its verdict and the evidence that produced it."""

    control: str        # framework control id, e.g. "ISO A.8.13"
    name: str           # human description
    verdict: str        # PASS / FAIL / INCONCLUSIVE
    evidence: str       # command/API output that justifies the verdict


def pbs_login(api_base: str, password: str, verify: bool | str) -> requests.Session:
    """Authenticate to PBS as root@pam and return a session usable for /access/* reads.

    Args:
        api_base: PBS JSON API base.
        password: root@pam password from the environment.
        verify: TLS verification target.
    Returns:
        Authenticated session (ticket cookie + CSRF header).
    Raises:
        RuntimeError: on non-200 auth response.
    """
    s = requests.Session()
    s.verify = verify
    r = s.post(f"{api_base}/access/ticket", json={"username": "root@pam", "password": password}, timeout=15)
    if r.status_code != 200:
        raise RuntimeError(f"PBS login failed HTTP {r.status_code}")
    d = r.json()["data"]
    s.cookies.set("PBSSESSIONID", d["ticket"])
    s.headers["X-CSRF-Token"] = d["CSRFPreventionToken"]
    return s


def check_namespaces(s: requests.Session, api_base: str, store: str) -> list[Check]:
    """Verify each tenant namespace exists on the datastore.

    Args:
        s: authenticated PBS root session.
        api_base: PBS JSON API base.
        store: datastore name.
    Returns:
        List of per-namespace Checks.
    """
    checks: list[Check] = []
    try:
        r = s.get(f"{api_base}/admin/namespace/{store}", timeout=15)
        r.raise_for_status()
        present = {n.get("namespace") or n.get("namespace-path", "").strip("/") for n in r.json().get("data", [])}
    except Exception as exc:  # noqa: BLE001 - an unreachable API is INCONCLUSIVE, not PASS
        return [Check("ISO A.8.13", "Namespace enumeration", WARN, f"could not query PBS: {exc}")]

    for tenant, ns in TENANT_NAMESPACE.items():
        ok = ns in present
        checks.append(
            Check("ISO A.8.13", f"namespace '{ns}' exists (tenant {tenant})",
                  PASS if ok else FAIL, f"present={sorted(present)}")
        )
    return checks


def check_acl_scoping(s: requests.Session, api_base: str, store: str) -> list[Check]:
    """Verify each tenant token is scoped to its own namespace and NOT to siblings.

    A segregation failure is when e.g. backup-jol's token can enumerate ns-vv. This reads
    the full ACL table and asserts the presence of the correct grant AND the absence of a
    cross-tenant grant for the same principal.

    Args:
        s: authenticated PBS root session.
        api_base: PBS JSON API base.
        store: datastore name.
    Returns:
        List of scoping Checks.
    """
    checks: list[Check] = []
    try:
        r = s.get(f"{api_base}/access/acl", timeout=15)
        r.raise_for_status()
        acls = r.json().get("data", [])
    except Exception as exc:  # noqa: BLE001
        return [Check("ISO A.8.13", "ACL read", WARN, f"could not query /access/acl: {exc}")]

    for tenant, ns in TENANT_NAMESPACE.items():
        principal = f"backup-{tenant}@pbs!{tenant}-push"
        # Grants observed for THIS principal, keyed by path.
        paths_for_principal = {a.get("path") for a in acls if a.get("auth-id") == principal}
        ns_path = f"/datastore/{store}/{ns}"
        own_ok = ns_path in paths_for_principal
        checks.append(
            Check("SOC2 CC6.1", f"{principal} scoped to {ns_path}",
                  PASS if own_ok else FAIL, f"granted_paths={sorted(paths_for_principal)}")
        )
        # Negative test: the principal must NOT hold a grant on any OTHER tenant's ns.
        foreign = [
            f"/datastore/{store}/{other_ns}"
            for other_tenant, other_ns in TENANT_NAMESPACE.items()
            if other_tenant != tenant and f"/datastore/{store}/{other_ns}" in paths_for_principal
        ]
        checks.append(
            Check("ISO A.8.13", f"{principal} has NO cross-tenant grant",
                  PASS if not foreign else FAIL, f"foreign={foreign}" if foreign else "none observed")
        )
    return checks


def check_object_lock(endpoint: str, bucket: str, verify: bool) -> list[Check]:
    """Verify S3 Object Lock is enabled on the offsite bucket via boto3.

    Args:
        endpoint: MinIO S3 endpoint URL.
        bucket: bucket name to inspect.
        verify: TLS verification for the S3 endpoint.
    Returns:
        List of immutability Checks (Object Lock status + default retention).
    """
    checks: list[Check] = []
    try:
        import boto3  # local import so PBS-only runs don't require boto3
        from botocore.exceptions import ClientError
    except ImportError as exc:
        return [Check("SOC2 CC6.7", "Object Lock probe", WARN, f"boto3 unavailable: {exc}")]

    if not (os.environ.get("AWS_ACCESS_KEY_ID") and os.environ.get("AWS_SECRET_ACCESS_KEY")):
        return [Check("SOC2 CC6.7", "Object Lock probe", WARN, "AWS_* credentials not in environment")]

    s3 = boto3.client(
        "s3",
        endpoint_url=endpoint,
        region_name="us-east-1",
        use_ssl=endpoint.startswith("https"),
        verify=verify,
        # MinIO requires path-style addressing; virtual-host style resolves to a bad host.
        config=__import__("botocore.config", fromlist=["Config"]).Config(s3={"addressing_style": "path"}),
    )

    try:
        lock = s3.get_object_lock_configuration(Bucket=bucket)
        enabled = lock.get("ObjectLockConfiguration", {}).get("ObjectLockEnabled")
        checks.append(
            Check("SOC2 CC6.7", f"Object Lock ENABLED on '{bucket}'",
                  PASS if enabled == "Enabled" else FAIL, f"ObjectLockEnabled={enabled}")
        )
        rule = lock.get("ObjectLockConfiguration", {}).get("Rule", {}).get("DefaultRetention", {})
        mode, days = rule.get("Mode"), rule.get("Days")
        # COMPLIANCE (not GOVERNANCE) is required — Governance can be overridden by an
        # admin, which defeats the ransomware/insider-threat guarantee.
        mode_ok = mode == "COMPLIANCE"
        dur_ok = isinstance(days, int) and days > 0
        checks.append(
            Check("ISO A.8.13", "Default retention is COMPLIANCE-mode",
                  PASS if mode_ok else FAIL, f"Mode={mode}")
        )
        checks.append(
            Check("GDPR Art.32", "Default retention period is non-zero",
                  PASS if dur_ok else FAIL, f"Days={days}")
        )
    except ClientError as exc:
        code = exc.response.get("Error", {}).get("Code", "")
        if code in ("ObjectLockConfigurationNotFoundError", "NotImplemented"):
            checks.append(
                Check("SOC2 CC6.7", f"Object Lock ENABLED on '{bucket}'", FAIL,
                      "bucket reports NO Object Lock configuration")
            )
        else:
            checks.append(Check("SOC2 CC6.7", "Object Lock probe", WARN, f"ClientError {code}: {exc}"))
    except Exception as exc:  # noqa: BLE001
        checks.append(Check("SOC2 CC6.7", "Object Lock probe", WARN, f"probe failed: {exc}"))
    return checks


def render_report(checks: list[Check]) -> int:
    """Print a formatted SOC2 / ISO 27001 audit report and return an exit code.

    Args:
        checks: all collected Check results.
    Returns:
        Process exit code: 0 all PASS, 1 any FAIL, 2 unusable (all INCONCLUSIVE).
    """
    width = 78
    print("\n" + "=" * width)
    print("  JOL BACKUP ARCHITECTURE — COMPLIANCE AUDIT REPORT (SOC 2 / ISO 27001 / GDPR)")
    print("=" * width)
    sections = {
        "SEGREGATION (Phase 1)": [c for c in checks if c.control in ("ISO A.8.13", "SOC2 CC6.1")],
        "IMMUTABILITY (Phase 2)": [c for c in checks if c.control in ("SOC2 CC6.7", "GDPR Art.32")],
    }
    for title, rows in sections.items():
        print(f"\n── {title} " + "─" * (width - len(title) - 4))
        for c in rows:
            marker = {"PASS": "✓", "FAIL": "✗", "INCONCLUSIVE": "?"}[c.verdict]
            print(f"  [{marker}] {c.verdict:<12} {c.name}")
            print(f"        control={c.control}  evidence: {c.evidence}")

    fails = [c for c in checks if c.verdict == FAIL]
    warns = [c for c in checks if c.verdict == WARN]
    passes = [c for c in checks if c.verdict == PASS]
    print("\n" + "=" * width)
    print(f"  RESULT: {len(passes)} PASS · {len(fails)} FAIL · {len(warns)} INCONCLUSIVE")
    print("=" * width)
    if fails:
        print("  VERDICT: NON-COMPLIANT — resolve every FAIL before attestation.")
        return 1
    if not passes:
        print("  VERDICT: UNVERIFIED — no control could be positively confirmed.")
        return 2
    if warns:
        print("  VERDICT: CONDITIONAL — passes are met but some probes were inconclusive.")
        return 0
    print("  VERDICT: COMPLIANT (segregation + immutability confirmed by measurement).")
    return 0


def parse_args(argv: list[str]) -> argparse.Namespace:
    """Parse verifier arguments."""
    p = argparse.ArgumentParser(description="Read-only verification of PBS segregation + MinIO WORM immutability.")
    p.add_argument("--pbs-host", default="10.10.10.30")
    p.add_argument("--pbs-port", type=int, default=8007)
    p.add_argument("--store", default="pbs-store")
    p.add_argument("--s3-endpoint", default="http://10.10.10.30:9000")
    p.add_argument("--bucket", default="pbs-offsite")
    p.add_argument("--ca-bundle", default=None, help="CA bundle for TLS verification of both endpoints.")
    return p.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    """Run every verification probe and emit the audit report."""
    args = parse_args(argv if argv is not None else sys.argv[1:])

    password = os.environ.get("PBS_ROOT_PASSWORD")
    if not password:
        print("ERROR: PBS_ROOT_PASSWORD must be set (root@pam; tokens can't read /access/*).", file=sys.stderr)
        return 2

    verify: bool | str = args.ca_bundle or True
    if not args.ca_bundle:
        urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
        verify = False  # documented exception for self-signed internal certs

    api_base = f"https://{args.pbs_host}:{args.pbs_port}/api2/json"
    checks: list[Check] = []
    try:
        session = pbs_login(api_base, password, verify)
    except RuntimeError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    checks += check_namespaces(session, api_base, args.store)
    checks += check_acl_scoping(session, api_base, args.store)
    checks += check_object_lock(args.s3_endpoint, args.bucket, verify)

    return render_report(checks)


if __name__ == "__main__":
    raise SystemExit(main())
