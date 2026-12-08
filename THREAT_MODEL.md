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
| Spoofing | A program poses as a trusted app (copied bundle identifier, same path, renamed binary) | Rules with a signing identity match only the same identifier and team; a team identifier counts only with an Apple-issued certificate chain; Apple rules require the `anchor apple` requirement (flags inside the signature are ignored); ad-hoc rules are bound to the CDHash and rules for unsigned files to the file hash; "Any Process" allow rules skip unsigned, invalid or unreadable code; general-purpose macOS tools are recognised by signing identifier, wherever they are copied |
| Spoofing | A program reports a fake host name or SNI to match an allow rule | Server-name verification against the connected address; unverifiable names fall back to address-based decisions |
| Spoofing | A helper process acts for a trusted app | The helper is recorded as "via"; rules can require it; identity checks apply to the reporting app |
| Tampering | A changed or re-signed binary keeps its old permissions | Signature-change tracking per path; revoked certificates, library-invalidated signatures and unreadable executables are reported; precautionary deny rules |
| Tampering | A standard user disables the editing lock or edits the rule file | Root-owned lock marker (only an administrator can remove it); root-owned snapshot restores protected rules at launch. Allow and ask rules are protected whatever origin they carry, so a rule written into the file as a "blocklist" or "identity check" entry cannot add a permission; only deny rules of those two origins stay outside the snapshot. With the marker present, session allow and ask rules found in the rule file at launch are removed, so a session rule cannot be forged into the file; session rules created by alerts while locked last until Paravan quits. The snapshot also covers the active profile, profile switching and the enabled state of blocklist entries (snapshots taken by older versions do not compare these). While locked, the filter switch, the operation mode and the protections in Settings › Security can only be raised, never lowered, in the model as well as in the interface |
| Tampering | A blocklist download is modified in transit | https only, from a public host (no user name or password, no local, private or NAT64-local address), and redirects are checked like the first address; a list's rules never apply to other lists' entries; managed lists cannot be removed by the user |
| Tampering | A malicious rule file is imported | Imports merge as unapproved rules (setting), never replace silently; backups before restore. The origin, list, group and counters in the file are ignored: every imported rule is a visible user rule. A timed rule cannot outlive its duration through the file, and a session rule dated in the future is removed |
| Tampering | The rule file is damaged or made unreadable | An unreadable file is not treated as missing: copies are kept, and nothing is sent to the extension or written to disk until the user restores a backup or continues with factory rules. A single unreadable rule is skipped, counted and reported |
| Repudiation | A rule change or decision cannot be traced | Log window and unified logging (`com.babadogantech.paravan`); rule origin, creation date, last use and approval state |
| Information disclosure | Traffic history read from disk | Encrypted at rest; key kept in the keychain, not next to the file. History that cannot be read is set aside, never overwritten. The notification history (`notifications.json`, up to 500 entries) and the log file are plain text readable by the owner only; see §5 |
| Elevation of privilege | A standard user adds a rule for everyone through a rule group, a side path or the command line | With "administrator for rules that affect everyone" on: new lists reject allow rules and accepting them asks; every path that adds, changes, deletes, enables or disables a rule for everyone or for another account asks; `paravan-cli` refuses such a change from a non-administrator. Group rules never carry a user |
| Information disclosure | Paravan itself leaks browsing data | No telemetry; network use limited to the downloads in boundary 3, each opt-in or on user action; reverse DNS is opt-in |
| Denial of service | Alerts flood the user or a flow waits forever | Alert queue, minimized alerts, timeout with a default decision; the extension's flow queue is never blocked by name resolution |
| Denial of service | A huge, endless or malformed download exhausts memory | Size and total-time limits enforced while the body arrives (64 MB lists), at most 500,000 entries per list (reported when cut), streaming parsers for the geolocation and ASN databases, a value and size budget for MaxMind-format files, bounded caches |
| Spoofing | A program with accessibility access clicks "Allow" in an alert for itself | Alert buttons, the signature-change panel and the scope and lifetime controls accept only events from the HID system (real keyboard and mouse); simulated input is ignored and reported (VoiceOver is honoured). A scope, lifetime, port, profile or "once" change without a real event (an accessibility action) is refused unless VoiceOver runs or the menu was opened by a real click or key. Decisions are ignored for the first 0.8 seconds after a panel appears or queue rows shift, and the panel does not take keyboard focus when it opens (it does while VoiceOver runs) |
| Spoofing | A program's name misleads the user in an alert | Names are reduced to one line without control or direction-changing characters, at most 64 characters, and the destination is shown on its own line |
| Spoofing | A rogue access point with a known Wi-Fi name triggers a permissive profile | Profile switching identifies a network by its router's hardware address (or the BSSID), never by the name or the router's IP address alone; the hardware address is used only when it belongs to the current gateway and interface. On a network that cannot be identified the unknown-network policy applies ("ask" turns the automatically activated profile off and notifies), so a permissive profile does not stay active there |
| Elevation of privilege | Another local process drives the root extension over XPC | Code-signing requirement on every XPC connection (fail closed) |
| Elevation of privilege | Privileged commands built from user input | Administrator commands (`pfctl`, lock marker, traffic capture) are built from fixed strings. Addresses in the `pf` ruleset are rewritten from the parsed value (`inet_ntop`), never copied from a rule, and text with control characters, whitespace or NUL is not an address. Root never opens, writes or changes the owner of a path the user can replace or create beforehand: the lock snapshot travels inside the command (base64) instead of a temporary file, and a traffic capture is written to a directory root creates with `mktemp -d`, handed over with `chown -h` and moved to Downloads by the app itself |

## 5. Known limitations

- **Observation mode does not filter.** Ad-hoc builds only show what would be denied.
- **Same-user tampering outside the protected part.** A process running as the user can change user defaults that are not managed, delete identity-check deny rules from the rule file, or quit Paravan. The extension, once loaded, keeps filtering with its last configuration.
- **Unsigned programs are identified by path** (or bundle identifier) and, when the rule carries one, by file hash. Replacing an unsigned binary at the same path is reported as a signature change only when it gains or loses a signature.
- **"Also apply to programs it starts" follows the live process tree.** A process whose parent has exited (double fork) is no longer a descendant, so it escapes a deny rule that relied on inheritance; such a process is decided by its own rules.
- **Rules for everyone under a standard account.** With "administrator for rules that affect everyone" on, a rule created from a monitor connection of another account's process asks for an administrator and is written for that account; rules created from suggestions, the process list or listening sockets are limited to the user's own account, so for another account's process the editor (with an administrator) is the way.
- **The administrator gate is not a file protection.** "Administrator for rules that affect everyone" is enforced by the app and by `paravan-cli`. The rule file belongs to the user, so a process running as that user (or a text editor) can still write a rule for everyone into it; only the administrator-protected lock, with its root-owned snapshot, detects that at the next launch. A root-owned rule store needs a privileged helper and therefore a signed build.
- **Session rules under the protected lock do not survive a relaunch.** The app cannot tell a session rule it wrote earlier in the same boot from a forged one, so with the lock marker present it removes session allow and ask rules at launch and the programs are asked again.
- **Notification history and log are plain text.** `notifications.json` (owner-only, cleared with "Clear notification history" and "Delete saved history") and `~/Library/Logs/Paravan/Paravan.log` hold program names; notification bodies can also hold remote hosts. A remote notification (webhook) is a JSON POST with `app`, `title`, `message` (the full notification body) and `date`, sent only to the HTTPS address the user entered.
- **Network identity can be cloned.** A rogue access point that copies both the name and the hardware address of a known router is indistinguishable; assign permissive profiles only to networks whose access is controlled.
- **Subscriptions are checked by address, not by resolution.** A public host name that resolves to a private address (DNS rebinding) is not detected.
- **IPFIX.** Export also sends account names and may target any address; the collector's "local network" check is the sender's private source address, which another host on a shared or carrier network can have.
- **Name-based rules depend on names.** Without a verifiable name a connection is decided by its address; DNS-over-HTTPS inside an app can hide the name entirely.
- **macOS hides link-layer (MAC) addresses** from unprivileged processes, so local devices may be listed without them.
- **Downloaded data is trusted for display.** Registry, DB-IP and blocklist publishers can be wrong; their data never grants a connection by itself.

## 6. Review

This model is reviewed with every release that changes the extension, the rule engine, the lock or the data Paravan downloads.
