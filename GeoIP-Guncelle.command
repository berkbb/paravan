#!/bin/bash
# Finder'da çift tıklayınca projedeki coğrafi konum verisini (Resources/GeoIP) ve varsa derlenmiş
# build/Paravan.app içindeki kopyayı RIR kayıtlarının son sürümüne günceller.
cd "$(dirname "$0")" || exit 1
./Scripts/update-geoip.sh install --dest "$(pwd)/Resources/GeoIP"
STATUS=$?
if [ $STATUS -eq 0 ] && [ -d build/Paravan.app ]; then
  ./Scripts/update-geoip.sh install --dest "$(pwd)/build/Paravan.app/Contents/Resources/GeoIP"
  STATUS=$?
fi
echo
read -r -p "Kapatmak için Enter'a basın…" _
exit $STATUS
