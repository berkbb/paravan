# Security Policy

Paravan is a network monitor and application firewall. A flaw in it can let a program reach the network without the user's consent, or let someone change the rules without permission, so security reports are handled before any other work.

For the threat model, see [`THREAT_MODEL.md`](THREAT_MODEL.md). For how incidents are handled, see [`INCIDENT_RESPONSE.md`](INCIDENT_RESPONSE.md).

## Supported versions

Only the latest release receives security fixes. Builds from the `main` branch are fixed in place.

## Reporting a vulnerability

Please report vulnerabilities **privately** through GitHub: open the repository's **Security** tab and choose **Report a vulnerability** (private vulnerability reporting). Do not open a public issue for a vulnerability.

Please include:

- the Paravan version and build (Help › About), the macOS version and whether the network filter or observation mode was active;
- the steps to reproduce, and what you expected to happen;
- the impact as you see it (for example: a connection that should have been denied was allowed, or rules could be changed while editing was locked).

What you can expect:

- an acknowledgement within 7 days and an assessment with an expected fix date;
- updates while the fix is in progress, and credit in the advisory unless you prefer otherwise;
- no legal action against good-faith research that follows this policy: do not access other people's data, do not degrade other people's systems, and give us reasonable time to fix the problem before you disclose it.

## Scope

In scope: the Paravan app, its network system extension, the `paravan-cli` tool, the release artifacts and the build and release scripts in this repository.

Out of scope: vulnerabilities in macOS itself, in third-party blocklists or in the DB-IP and registry data that Paravan downloads (report those to their publishers), and the known limitations listed in [`THREAT_MODEL.md`](THREAT_MODEL.md#5-known-limitations).
