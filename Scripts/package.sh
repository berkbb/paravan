#!/bin/bash
# Paravan'ı dağıtıma hazır paketler: arm64 .app ve .dmg.
#
# Kullanım: package.sh [--skip-tests]
#   --skip-tests   Testleri çalıştırmadan paketle
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUN_TESTS=1
for arg in "$@"; do
  case "$arg" in
    --skip-tests) RUN_TESTS=0 ;;
    -h|--help) sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Bilinmeyen seçenek: $arg" >&2; exit 2 ;;
  esac
done

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Support/Info.plist")"
DIST="$ROOT/dist"
APP="$ROOT/build/Paravan.app"
NAME="Paravan-$VERSION"

if [ "$RUN_TESTS" = 1 ]; then
  echo "▸ Testler çalıştırılıyor…"
  PREFS_BEFORE="$(mktemp -t paravan-prefs)"
  "$ROOT/Scripts/dev/test-preferences.sh" snapshot "$PREFS_BEFORE"
  swift test --package-path "$ROOT"
  "$ROOT/Scripts/dev/test-preferences.sh" check "$PREFS_BEFORE"
  rm -f "$PREFS_BEFORE"
fi

"$ROOT/Scripts/build_app.sh"
"$ROOT/Scripts/verify_bundle.sh" "$APP"

echo "▸ Dağıtım dosyaları hazırlanıyor…"
mkdir -p "$DIST"
# Önceki paketler üzerine yazılır (hdiutil -ov, > yönlendirmeleri); silme gerekmez.
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/paravan-dmg.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
# ditto paket üst verisini ve genişletilmiş öznitelikleri (imza dahil) olduğu gibi korur.
ditto "$APP" "$STAGING/Paravan.app"
ln -s /Applications "$STAGING/Applications"
cp "$ROOT/LICENSE" "$STAGING/LICENSE.txt"
cp "$ROOT/THIRD_PARTY_NOTICES.md" "$STAGING/THIRD_PARTY_NOTICES.txt"
hdiutil create -quiet -ov -volname "Paravan $VERSION" -srcfolder "$STAGING" -fs HFS+ -format UDZO "$DIST/$NAME.dmg"

DMG_PATH="$DIST/$NAME.dmg"
# Önceki paketlemeden kalan imzalar yeni DMG'ye ait değildir (release.sh .sig ve .relsig dosyalarını zorunlu tutar).
rm -f "$DMG_PATH.sig" "$DMG_PATH.relsig"
# İmza üretilemez ya da doğrulanamazsa yarım kalan imza dosyaları bırakılmaz.
signing_failed() { rm -f "$DMG_PATH.sig" "$DMG_PATH.relsig"; echo "HATA: $*" >&2; exit 1; }
SIGNING_TOOL=(xcrun swift "$ROOT/Scripts/update_signing.swift")
APP_PUBLIC_KEY="$(/usr/libexec/PlistBuddy -c 'Print :ParavanUpdatePublicEDKey' "$ROOT/Support/Info.plist" 2>/dev/null || true)"

if [ -n "$APP_PUBLIC_KEY" ]; then
  KEYCHAIN_PUBLIC_KEY="$("${SIGNING_TOOL[@]}" public-key 2>/dev/null || true)"
  if [ "$APP_PUBLIC_KEY" = "$KEYCHAIN_PUBLIC_KEY" ]; then
    echo "▸ DMG imzalanıyor (Ed25519)…"
    # .sig yalnızca dosyanın baytlarını kapsar: kurulu eski sürümler bu imzayı ister, anlamı değişmez.
    "${SIGNING_TOOL[@]}" sign "$DMG_PATH" > "$DMG_PATH.sig" || signing_failed ".sig üretilemedi"
    "${SIGNING_TOOL[@]}" verify "$DMG_PATH" "$(cat "$DMG_PATH.sig")" "$APP_PUBLIC_KEY" || signing_failed ".sig doğrulanamadı"
    echo "✓ İmza doğrulandı ($DMG_PATH.sig)"
    # .relsig dosyanın özetini ve sürüm numarasını kapsar: uygulama başka bir sürüm için atılmış imzayı kabul etmez.
    "${SIGNING_TOOL[@]}" sign-release "$VERSION" "$DMG_PATH" > "$DMG_PATH.relsig" || signing_failed ".relsig üretilemedi"
    "${SIGNING_TOOL[@]}" verify-release "$VERSION" "$DMG_PATH" "$(cat "$DMG_PATH.relsig")" "$APP_PUBLIC_KEY" || signing_failed ".relsig doğrulanamadı"
    echo "✓ Sürüm imzası doğrulandı ($DMG_PATH.relsig)"
  else
    echo "UYARI: Keychain anahtarı ile Info.plist'teki ParavanUpdatePublicEDKey uyuşmuyor; .sig ve .relsig üretilemedi." >&2
  fi
fi

echo "▸ SHA-256 özetleri oluşturuluyor…"
(cd "$DIST" && shasum -a 256 "$NAME.dmg" > SHA256SUMS.txt)

echo "✓ Paketler hazır:"
READY_FILES=("$DIST/$NAME.dmg" "$DIST/SHA256SUMS.txt")
if [ -f "$DMG_PATH.sig" ]; then READY_FILES+=("$DMG_PATH.sig"); fi
if [ -f "$DMG_PATH.relsig" ]; then READY_FILES+=("$DMG_PATH.relsig"); fi
for file in "${READY_FILES[@]}"; do
  printf '   %s\t%s\n' "$(du -h "$file" | cut -f1)" "$file"
done
