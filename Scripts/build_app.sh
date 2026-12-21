#!/bin/bash
# Paravan.app paketini derler ve hazırlar (arm64). Ağ uzantısı
# Contents/Library/SystemExtensions/com.babadogantech.paravan.extension.systemextension içine yerleştirilir.
#
# Ortam değişkenleri:
#   CONFIG          debug | release (varsayılan: release)
#   ARCHS           Derlenecek mimariler (varsayılan: "arm64"; yalnızca bu Mac için: ARCHS=native)
#   SIGN_IDENTITY   İmza kimliği (varsayılan: "-", ad-hoc). Ad-hoc derleme yalnızca gözlem kipinde çalışır: macOS, ağ
#                   süzgeci uzantısını ancak Apple Developer sağlama profiliyle imzalanmışsa yükler.
#   TEAM_ID         Sağlama profilindeki takım kimliği; yetki dosyalarındaki TEAM_IDENTIFIER yerine konur.
#   APP_PROFILE     Uygulamanın .provisionprofile dosyası (Network Extension + System Extension yetenekleri).
#   EXT_PROFILE     Uzantının .provisionprofile dosyası (Network Extension yeteneği).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${CONFIG:-release}"
ARCHS="${ARCHS:-arm64}"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/Paravan.app"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
TEAM_ID="${TEAM_ID:-}"
APP_PROFILE="${APP_PROFILE:-}"
EXT_PROFILE="${EXT_PROFILE:-}"
SIGN_ARGS=(--force --sign "$SIGN_IDENTITY")
if [ "$SIGN_IDENTITY" != "-" ]; then SIGN_ARGS+=(--options runtime --timestamp); fi

BUILD_ARGS=(-c "$CONFIG" --package-path "$ROOT")
if [ "$ARCHS" != "native" ]; then
  for arch in $ARCHS; do BUILD_ARGS+=(--arch "$arch"); done
fi

echo "▸ Swift paketi derleniyor ($CONFIG, ${ARCHS})…"
swift build "${BUILD_ARGS[@]}" --product Paravan
swift build "${BUILD_ARGS[@]}" --product ParavanExtension
swift build "${BUILD_ARGS[@]}" --product ParavanCLI
BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"

# Kestirmeler (App Intents) meta verisi. Derleyici sabit değerleri (*.swiftconstvalues) üretir; Xcode'un derleme sırasında
# yaptığı gibi bunlardan Metadata.appintents paketini appintentsmetadataprocessor oluşturur. Meta veri mimariden
# bağımsızdır; derlenen ilk mimarinin dosyaları kullanılır.
echo "▸ Kestirmeler meta verisi üretiliyor…"
CONFIG_DIR="$(printf '%s' "${CONFIG:0:1}" | tr '[:lower:]' '[:upper:]')${CONFIG:1}"
if [ "$ARCHS" = "native" ]; then META_ARCH="$(uname -m)"; else META_ARCH="${ARCHS%% *}"; fi
OBJ_DIR="$ROOT/.build/out/Intermediates.noindex/Paravan.build/$CONFIG_DIR/Paravan-p.build/Objects-normal/$META_ARCH"
INTENTS_DIR="$ROOT/.build/appintents"
rm -rf "$INTENTS_DIR"
mkdir -p "$INTENTS_DIR"
find "$OBJ_DIR" -maxdepth 1 -name "*.swiftconstvalues" > "$INTENTS_DIR/constvalues.txt" 2>/dev/null || true
if [ ! -s "$INTENTS_DIR/constvalues.txt" ] || [ ! -f "$OBJ_DIR/Paravan.SwiftFileList" ]; then
  echo "⚠ Sabit değer dosyaları bulunamadı ($OBJ_DIR); Kestirmeler meta verisi üretilemedi." >&2
  exit 1
fi
TOOLCHAIN_DIR="$(dirname "$(dirname "$(dirname "$(xcrun --find swiftc)")")")"
MIN_MACOS="$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$ROOT/Support/Info.plist")"
xcrun appintentsmetadataprocessor \
  --output "$INTENTS_DIR" \
  --toolchain-dir "$TOOLCHAIN_DIR" \
  --module-name Paravan \
  --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
  --xcode-version "$(xcodebuild -version | awk '/Build version/ { print $3 }')" \
  --platform-family macOS \
  --deployment-target "$MIN_MACOS" \
  --target-triple "$META_ARCH-apple-macos$MIN_MACOS" \
  --source-file-list "$OBJ_DIR/Paravan.SwiftFileList" \
  --swift-const-vals-list "$INTENTS_DIR/constvalues.txt" \
  --force >/dev/null 2>"$INTENTS_DIR/processor.log" || { cat "$INTENTS_DIR/processor.log" >&2; exit 1; }
[ -d "$INTENTS_DIR/Metadata.appintents" ] || { echo "⚠ Metadata.appintents üretilmedi." >&2; cat "$INTENTS_DIR/processor.log" >&2; exit 1; }

if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
  echo "▸ Uygulama simgesi çiziliyor…"
  swift "$ROOT/Scripts/make_icon.swift" "$ROOT/Resources/AppIcon.icns"
fi

if [ ! -f "$ROOT/Resources/GeoIP/ipv4.csv" ]; then
  echo "▸ Coğrafi konum verisi indiriliyor…"
  "$ROOT/Scripts/update-geoip.sh" install --dest "$ROOT/Resources/GeoIP"
fi

echo "▸ Paket hazırlanıyor…"
# Önceki paket, yalnızca depo içindeki build/ klasöründeyse silinir.
case "$APP" in
  "$ROOT"/build/Paravan.app) [ -d "$APP" ] && rm -rf "$APP" ;;
  *) echo "Beklenmeyen paket yolu: $APP" >&2; exit 1 ;;
esac
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Paravan" "$APP/Contents/MacOS/Paravan"
cp "$BIN_DIR/ParavanCLI" "$APP/Contents/MacOS/paravan-cli"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/"
cp "$ROOT/Resources/InternetAccessPolicy.plist" "$APP/Contents/Resources/"
cp "$ROOT/Resources/ServiceCategories.tsv" "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/GeoIP"
cp "$ROOT/Resources/GeoIP/"*.csv "$ROOT/Resources/GeoIP/SOURCE.txt" "$APP/Contents/Resources/GeoIP/"
cp -R "$ROOT/Resources/"*.lproj "$APP/Contents/Resources/"
# Kestirmeler eylemleri yalnızca Takım Kimliği taşıyan bir imzayla pakete girer: macOS, ad-hoc imzalı uygulamanın eylem
# bağlantısını reddeder (eylem Kestirmeler'de görünür ama çalışmaz). Ad-hoc derlemede meta veri üretilir, pakete konmaz.
if [ "$SIGN_IDENTITY" != "-" ]; then
  cp -R "$INTENTS_DIR/Metadata.appintents" "$APP/Contents/Resources/Metadata.appintents"
else
  echo "▸ Kestirmeler eylemleri pakete konmadı: ad-hoc imza (SIGN_IDENTITY ile imzalanınca eklenir)."
fi
cp "$ROOT/LICENSE" "$APP/Contents/Resources/Paravan-License.txt"
cp "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/Third-Party-Notices.txt"

# Yetki dosyaları: takım kimliği verilmişse yer tutucu değiştirilir (geçici kopyalar build/ içinde).
ENT_DIR="$BUILD_DIR/entitlements"
mkdir -p "$ENT_DIR"
sed "s/TEAM_IDENTIFIER/${TEAM_ID:-TEAM_IDENTIFIER}/g" "$ROOT/Support/Paravan.entitlements" > "$ENT_DIR/app.entitlements"
sed "s/TEAM_IDENTIFIER/${TEAM_ID:-TEAM_IDENTIFIER}/g" "$ROOT/Support/ParavanExtension.entitlements" > "$ENT_DIR/ext.entitlements"

echo "▸ Ağ uzantısı paketleniyor…"
SYSEXT="$APP/Contents/Library/SystemExtensions/com.babadogantech.paravan.extension.systemextension"
mkdir -p "$SYSEXT/Contents/MacOS" "$SYSEXT/Contents/Resources"
cp "$BIN_DIR/ParavanExtension" "$SYSEXT/Contents/MacOS/com.babadogantech.paravan.extension"
sed "s/TEAM_IDENTIFIER/${TEAM_ID:-TEAM_IDENTIFIER}/g" "$ROOT/Support/Extension-Info.plist" > "$SYSEXT/Contents/Info.plist"
for LPROJ in "$ROOT/Resources/"*.lproj; do
  LANG_DIR="$SYSEXT/Contents/Resources/$(basename "$LPROJ")"
  mkdir -p "$LANG_DIR"
  cp "$LPROJ/InfoPlist.strings" "$LANG_DIR/"
done
if [ -n "$EXT_PROFILE" ]; then cp "$EXT_PROFILE" "$SYSEXT/Contents/embedded.provisionprofile"; fi
if [ -n "$APP_PROFILE" ]; then cp "$APP_PROFILE" "$APP/Contents/embedded.provisionprofile"; fi

if [ "$SIGN_IDENTITY" = "-" ]; then
  echo "▸ Ad-hoc imzalanıyor (gözlem kipi; ağ süzgeci uzantısı yüklenmez)…"
  # Ad-hoc imzada kısıtlı yetkiler eklenmez: eklenirse macOS uygulamayı başlatmaz.
  codesign --force --sign - "$APP/Contents/MacOS/paravan-cli"
  codesign --force --sign - "$SYSEXT"
  codesign --force --sign - "$APP"
else
  echo "▸ İmzalanıyor: $SIGN_IDENTITY"
  codesign "${SIGN_ARGS[@]}" "$APP/Contents/MacOS/paravan-cli"
  codesign "${SIGN_ARGS[@]}" --entitlements "$ENT_DIR/ext.entitlements" "$SYSEXT"
  codesign "${SIGN_ARGS[@]}" --entitlements "$ENT_DIR/app.entitlements" "$APP"
fi
echo "▸ Mimariler: $(lipo -archs "$APP/Contents/MacOS/Paravan")"
echo "✓ Hazır: $APP"
