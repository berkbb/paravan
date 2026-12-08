#!/bin/bash
# Finder'da çift tıklayınca projedeki coğrafi konum verisini (Resources/GeoIP) RIR kayıtlarının son sürümüne günceller.
# Derlenmiş build/Paravan.app paketine dokunulmaz: paket imzalandıktan sonra içindeki bir dosyayı değiştirmek imzayı
# bozar (codesign --verify başarısız olur). Yeni veri bir sonraki derlemede pakete girer.
cd "$(dirname "$0")" || exit 1
./Scripts/update-geoip.sh install --dest "$(pwd)/Resources/GeoIP"
STATUS=$?
if [ $STATUS -eq 0 ] && [ -d build/Paravan.app ]; then
  echo
  echo "ℹ︎ build/Paravan.app eski veriyi içeriyor; yeni veriyle paket için yeniden derleyin: ./Scripts/build_app.sh"
fi
echo
read -r -p "Kapatmak için Enter'a basın…" _
exit $STATUS
