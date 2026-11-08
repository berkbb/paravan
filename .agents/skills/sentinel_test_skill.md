# Sentinel Test Skill — Test Execution & Bundle Validation

> **Memory Category:** TencentDB Procedural Memory (Skill Asset)
> **Trigger:** Before committing, packaging, or completing any code or resource change in `Paravan`.

---

## 1. Standard Execution Procedure

### Step 1: Run the Full Swift Test Suite
```bash
swift test
```
- **Expected Result:** All `ParavanCoreTests` and `ParavanAppTests` suites pass. Tests use `TestDefaults` (temporary `UserDefaults`) and temporary rule folders; nothing is written to `~/Library/Preferences`, `~/Library/Application Support/Paravan` or `~/Library/Logs/Paravan`.

### Step 2: Build & Verify the Universal App Bundle
```bash
./Scripts/build_app.sh && ./Scripts/verify_bundle.sh
```
- Verifies the universal (`arm64` + `x86_64`) `Paravan` executable, the bundled system extension `Contents/Library/SystemExtensions/com.babadogantech.paravan.extension.systemextension`, `AppIcon.icns`, `InternetAccessPolicy.plist`, license files, trilingual `.lproj` string files (`plutil -lint`) and `codesign --verify --deep --strict`.

### Step 3: Localization Parity
- `LocalizationTests` fails on missing or extra keys, mismatched format specifiers or English fallbacks in `tr`/`ro`. Fix the tables, not the test.
- `HardcodedTextGuardTests` fails on literal user-facing text in `Sources/Paravan`. Add an `LKey` instead.

### Step 4: Static Checks
```bash
bash -n Scripts/*.sh
for f in Support/*.plist Support/*.entitlements Resources/*.plist Resources/*/*.strings; do plutil -lint "$f"; done
```

## 2. Failure Protocol (3-Strike Rule)
- After three consecutive failed attempts on the same test, stop, revert unstable changes and ask the user for architectural guidance.
- Never mark a test as skipped or weaken an assertion to make the suite pass.
