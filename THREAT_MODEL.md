# Threat Model

This document describes what Paravan protects, where its trust boundaries are, the threats it considers (grouped with [STRIDE](https://learn.microsoft.com/azure/security/develop/threat-modeling-tool-threats)) and the limitations it does not address. To report a vulnerability, see [`SECURITY.md`](SECURITY.md).

## 1. System overview

- **Paravan app** (`Sources/Paravan`): user interface, rule editing, alerts, monitor. Runs as the logged-in user.
- **Network system extension** (`Sources/ParavanExtension`, `NEFilterDataProvider`): runs as root, decides every new socket flow with the rule engine, pauses flows while an alert waits, and persists its configuration in `/Library/Application Support/Paravan/filter-configuration.json` (root-owned, `0600`). It loads only when the app and the extension are signed with a provisioning profile that carries the Network Extension capability.
- **Observation mode**: ad-hoc builds cannot load the extension; the app samples `lsof` and `nettop` and evaluates the rules without filtering ("would be denied").
- **`paravan-cli`**: reads the rule file and the preferences. The commands that change them (`profile`, `rulegroup`, `update-rule-groups`, `restore`, `write-preference`) are refused while the editing lock is on, unless the user turned off the lock's command-line coverage.

## 2. Assets

| Asset | Where | Protection |
| :--- | :--- | :--- |
| Rules, profiles, blocklist subscriptions | `~/Library/Application Support/Paravan/rules.paravanrules` (`0600`), daily backups in `Backups/` | Editing lock; root-owned lock marker and snapshot (`/Library/Application Support/Paravan/editing-lock`, `locked-rules.json`) restore the protected part if the file is edited outside Paravan while locked |
| Filter configuration in force | Extension memory and its root-owned file | Accepted only from the signed Paravan app (XPC code-signing requirement) |
| Traffic history | `history.paravanhistory` | LZFSE + AES-GCM; key in the login keychain (`WhenUnlockedThisDeviceOnly`) |
| Code-signature observations | `signatures.json` | Used to detect changed signatures; changes are shown, not silently trusted |
| Settings | User defaults (`com.babadogantech.paravan`) | Organization-managed keys are forced by a configuration profile (`objectIsForced`) |

## 3. Trust boundaries

1. **Processes → extension**: a process's identity comes from its audit token and code signature (`SecCodeCopyGuestWithAttributes`), not from its name or path.
2. **App ↔ extension (XPC)**: the extension accepts only a client that satisfies `anchor apple generic`, the Paravan bundle identifier and the same team; it rejects every client when its own team cannot be read.
3. **Network data the app downloads**: blocklists and rule groups (https only), GitHub release list (after consent), registry, DB-IP city and ASN data (opt-in). Parsed as data; never executed.
4. **Files the user or other apps provide**: imported rule files (Paravan and other-firewall JSON), `InternetAccessPolicy.plist` inside other apps (shown only for correctly signed bundles), managed configuration profiles.
5. **Optional listeners and senders**: the IPFIX / NetFlow collector (off by default) accepts UDP datagrams only from local-network senders and parses them with bounds-checked readers; remote notifications (off by default) are sent only to an https address the user entered, at most 30 a minute; IPFIX export (off by default) sends connection records, including app and server names, unencrypted over UDP to the collector the user entered, so it belongs on a trusted network; latency measurement sends ICMP echo requests only when the user asks.
6. **Names reported by programs**: host names in flows and TLS ClientHello (SNI) are claims; with "Verify server names" the extension checks that the name resolves to the connected address before a name-based rule decides.

## 4. Threats and mitigations (STRIDE)

| Category | Threat | Mitigation |
| :--- | :--- | :--- |
| Spoofing | A program poses as a trusted app (copied bundle identifier, same path, renamed binary) | Rules with a signing identity match only the same identifier and team; Apple rules require the `anchor apple` requirement; ad-hoc rules are bound to the CDHash; "Any Process" allow rules skip unsigned or invalid code |
| Spoofing | A program reports a fake host name or SNI to match an allow rule | Server-name verification against the connected address; unverifiable names fall back to address-based decisions |
| Spoofing | A helper process acts for a trusted app | The helper is recorded as "via"; rules can require it; identity checks apply to the reporting app |
| Tampering | A changed or re-signed binary keeps its old permissions | Signature-change tracking per path; revoked certificates, library-invalidated signatures and unreadable executables are reported; precautionary deny rules |
| Tampering | A standard user disables the editing lock or edits the rule file | Root-owned lock marker (only an administrator can remove it); root-owned snapshot restores protected rules at launch. Allow and ask rules are protected whatever origin they carry, so a rule written into the file as a "blocklist" or "identity check" entry cannot add a permission; only deny rules of those two origins and session rules created by alerts stay outside the snapshot |
| Tampering | A blocklist download is modified in transit | https only; a list's rules never apply to other lists' entries; managed lists cannot be removed by the user |
| Tampering | A malicious rule file is imported | Imports merge as unapproved rules (setting), never replace silently; backups before restore |
| Repudiation | A rule change or decision cannot be traced | Log window and unified logging (`com.babadogantech.paravan`); rule origin, creation date, last use and approval state |
| Information disclosure | Traffic history read from disk | Encrypted at rest; key kept in the keychain, not next to the file |
| Information disclosure | Paravan itself leaks browsing data | No telemetry; network use limited to the downloads in boundary 3, each opt-in or on user action; reverse DNS is opt-in |
| Denial of service | Alerts flood the user or a flow waits forever | Alert queue, minimized alerts, timeout with a default decision; the extension's flow queue is never blocked by name resolution |
| Denial of service | A huge or malformed download exhausts memory | Size limits (64 MB lists), streaming parsers for the geolocation and ASN databases, bounded caches |
| Spoofing | A program with accessibility access clicks "Allow" in an alert for itself | Alert buttons accept only events from the HID system (real keyboard and mouse); simulated input is ignored and reported (VoiceOver is honoured) |
| Elevation of privilege | Another local process drives the root extension over XPC | Code-signing requirement on every XPC connection (fail closed) |
| Elevation of privilege | Privileged commands built from user input | Administrator commands (`pfctl`, lock marker, traffic capture) are built from fixed strings. Addresses in the `pf` ruleset are rewritten from the parsed value (`inet_ntop`), never copied from a rule, and text with control characters, whitespace or NUL is not an address. Root never opens, writes or changes the owner of a path the user can replace or create beforehand: the lock snapshot travels inside the command (base64) instead of a temporary file, and a traffic capture is written to a directory root creates with `mktemp -d`, handed over with `chown -h` and moved to Downloads by the app itself |

## 5. Known limitations

- **Observation mode does not filter.** Ad-hoc builds only show what would be denied.
- **Same-user tampering outside the protected part.** A process running as the user can change user defaults that are not managed, delete identity-check deny rules from the rule file, or quit Paravan. The extension, once loaded, keeps filtering with its last configuration.
- **Unsigned programs are identified by path** (or bundle identifier). Replacing an unsigned binary at the same path is reported only as a signature change when it gains or loses a signature.
- **Name-based rules depend on names.** Without a verifiable name a connection is decided by its address; DNS-over-HTTPS inside an app can hide the name entirely.
- **macOS hides link-layer (MAC) addresses** from unprivileged processes, so local devices may be listed without them.
- **Downloaded data is trusted for display.** Registry, DB-IP and blocklist publishers can be wrong; their data never grants a connection by itself.

## 6. Review

This model is reviewed with every release that changes the extension, the rule engine, the lock or the data Paravan downloads.
