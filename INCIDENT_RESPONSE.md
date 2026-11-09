# Incident Response Plan

This document describes how security incidents in Paravan are handled. To report a vulnerability, see [`SECURITY.md`](SECURITY.md); for the threat model, see [`THREAT_MODEL.md`](THREAT_MODEL.md).

## Scope

An incident is anything that compromises, or could compromise, Paravan or its users:

- a vulnerability in the app, the network extension, `paravan-cli` or the build and release scripts;
- a tampered release artifact (DMG, checksum file) or a compromised signing identity;
- unauthorized commits, tags or releases, or a compromised maintainer account;
- a compromised data source that Paravan downloads by default (for example a suggested blocklist).

## Roles

- **Incident lead:** the project maintainer. Owns the response and all external communication.
- **Reporter:** credited in the advisory unless they prefer otherwise.
- **Helpers:** trusted contributors may be invited into the private advisory to review the fix.

## Process

1. **Triage (within 7 days):** confirm the report in a private GitHub security advisory, reproduce it and rate the severity (CVSS) — anything that lets a connection bypass a deny rule, or lets rules change while locked, is at least *high*.
2. **Contain:** if a release artifact or account is affected, revoke the credentials, pull the affected release and its checksums, and mark it as unsafe in the release notes.
3. **Fix:** develop the fix in the private advisory fork; add a regression test; run the full test suites and `Scripts/verify_bundle.sh`.
4. **Release:** publish a new version with new checksums (`SHA256SUMS.txt`); the in-app update check offers it to users who allowed update checks.
5. **Disclose:** publish the advisory with affected versions, impact, workarounds and credit; request a CVE when the impact warrants it.
6. **Review:** record the root cause and the lesson in `.agents/context/reflexion_memory_log.md` and update [`THREAT_MODEL.md`](THREAT_MODEL.md).

## Communication

All communication about an open incident stays in the private advisory until the fix is released. Users are informed through the release notes and the advisory; the app itself never sends data about the user to report an incident.
