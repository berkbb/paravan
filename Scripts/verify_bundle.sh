#!/bin/bash
# Derlenmiş Paravan.app paketinin içeriğini denetler: uygulama, ağ uzantısı, dil dosyaları, lisanslar ve imza.
#
# Kullanım: verify_bundle.sh [Paravan.app]   (varsayılan: build/Paravan.app)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-$ROOT/build/Paravan.app}"
SYSEXT="$APP/Contents/Library/SystemExtensions/com.babadogantech.paravan.extension.systemextension"
FAILURES=0

fail() { echo "✘ $1" >&2; FAILURES=$((FAILURES + 1)); }
check_file() { [ -f "$1" ] || fail "Eksik: ${1#"$APP/"}"; }

[ -d "$APP" ] || { echo "✘ Paket bulunamadı: $APP" >&2; exit 1; }

[ -x "$APP/Contents/MacOS/Paravan" ] || fail "Eksik ya da çalıştırılamaz: Contents/MacOS/Paravan"
[ -x "$SYSEXT/Contents/MacOS/com.babadogantech.paravan.extension" ] || fail "Eksik ya da çalıştırılamaz: ağ uzantısı"
check_file "$SYSEXT/Contents/Info.plist"
check_file "$APP/Contents/Resources/AppIcon.icns"
check_file "$APP/Contents/Resources/Paravan-License.txt"
check_file "$APP/Contents/Resources/Third-Party-Notices.txt"
check_file "$APP/Contents/Resources/InternetAccessPolicy.plist"
check_file "$APP/Contents/Resources/GeoIP/ipv4.csv"
check_file "$APP/Contents/Resources/GeoIP/ipv6.csv"
check_file "$APP/Contents/Resources/GeoIP/SOURCE.txt"

for LPROJ in "$ROOT/Resources/"*.lproj; do
  LANG_DIR="$(basename "$LPROJ")"
  for FILE in "$LPROJ"/*.strings; do
    TARGET="$APP/Contents/Resources/$LANG_DIR/$(basename "$FILE")"
    check_file "$TARGET"
    if [ -f "$TARGET" ]; then
      plutil -lint -s "$TARGET" >/dev/null 2>&1 || fail "Bozuk dizge dosyası: ${TARGET#"$APP/"}"
    fi
  done
  check_file "$SYSEXT/Contents/Resources/$LANG_DIR/InfoPlist.strings"
done

for BIN in "$APP/Contents/MacOS/Paravan" "$APP/Contents/MacOS/paravan-cli" "$SYSEXT/Contents/MacOS/com.babadogantech.paravan.extension"; do
  if [ -f "$BIN" ]; then
    ARCHS="$(lipo -archs "$BIN" 2>/dev/null || echo "")"
    [ "$ARCHS" = "arm64" ] || fail "Yalnızca arm64 değil ($ARCHS): ${BIN#"$APP/"}"
  else
    fail "Eksik ya da çalıştırılamaz: ${BIN#"$APP/"}"
  fi
done

# Süzgeç sağlayıcısının sınıf adı (Info.plist) ikilideki gerçek Swift sınıfıyla eşleşmeli; eşleşmezse sistem
# sağlayıcıyı oluşturamaz ve süzgeç hiç başlamaz. "Modül.Sınıf" adı "_TtC<n>Modül<m>Sınıf" olarak aranır.
PROVIDER_CLASS="$(/usr/libexec/PlistBuddy -c 'Print :NetworkExtension:NEProviderClasses:com.apple.networkextension.filter-data' "$SYSEXT/Contents/Info.plist" 2>/dev/null || true)"
PROVIDER_MODULE="${PROVIDER_CLASS%%.*}"
PROVIDER_NAME="${PROVIDER_CLASS#*.}"
if [ -z "$PROVIDER_CLASS" ] || [ "$PROVIDER_MODULE" = "$PROVIDER_CLASS" ]; then
  fail "Süzgeç sağlayıcısının sınıf adı okunamadı: ${PROVIDER_CLASS:-yok}"
else
  PROVIDER_SYMBOL="_OBJC_CLASS_\$__TtC${#PROVIDER_MODULE}${PROVIDER_MODULE}${#PROVIDER_NAME}${PROVIDER_NAME}"
  # grep -c tüm girdiyi okur; -q erken çıkınca "pipefail" altında nm'in kesilmesi hata sayılırdı.
  nm "$SYSEXT/Contents/MacOS/com.babadogantech.paravan.extension" 2>/dev/null | grep -c "${PROVIDER_SYMBOL}\$" >/dev/null \
    || fail "Süzgeç sağlayıcısının sınıfı ikilide yok: $PROVIDER_CLASS"
fi

# Kestirmeler eylemleri: macOS, Takım Kimliği olmayan (ad-hoc) imzanın eylem bağlantısını reddeder. Böyle bir pakette meta
# veri bulunmamalı (eylemler Kestirmeler'de görünür ama çalışmazdı); Takım Kimliği olan pakette bulunmalıdır.
TEAM_ID="$(codesign -dv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [ -z "$TEAM_ID" ] || [ "$TEAM_ID" = "not set" ]; then
  [ ! -e "$APP/Contents/Resources/Metadata.appintents" ] || fail "Ad-hoc imzalı pakette Kestirmeler meta verisi var (eylemler görünür ama çalışmaz)"
else
  [ -f "$APP/Contents/Resources/Metadata.appintents/extract.actionsdata" ] || fail "Eksik: Contents/Resources/Metadata.appintents (Kestirmeler eylemleri bulamaz)"
fi

codesign --verify --deep --strict "$APP" 2>/dev/null || fail "İmza doğrulanamadı"

if [ "$FAILURES" -gt 0 ]; then
  echo "✘ Paket denetimi başarısız: $FAILURES sorun." >&2
  exit 1
fi
echo "✓ Paket denetimi geçti: $APP"
