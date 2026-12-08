#!/bin/bash
# Coğrafi konum verisini (IP → ülke) beş bölgesel internet kayıt kuruluşunun (RIR) herkese açık "delegated-extended"
# dosyalarından indirir ve Paravan'ın okuduğu sıkıştırılmış CSV'lere çevirir:
#   ipv4.csv : başlangıç(UInt32),adet,ÜLKE      (başlangıca göre sıralı)
#   ipv6.csv : başlangıç(16 bayt hex),önek,ÜLKE  (başlangıca göre sıralı)
#   SOURCE.txt : kaynaklar ve indirme tarihi
#
# Kullanım: update-geoip.sh install [--dest <klasör>]   (varsayılan: Resources/GeoIP)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/Resources/GeoIP"
COMMAND="${1:-install}"
shift || true
while [ $# -gt 0 ]; do
  case "$1" in
    --dest) DEST="$2"; shift 2 ;;
    -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Bilinmeyen seçenek: $1" >&2; exit 2 ;;
  esac
done
[ "$COMMAND" = "install" ] || { echo "Bilinmeyen komut: $COMMAND" >&2; exit 2; }

SOURCES=(
  "https://ftp.apnic.net/stats/apnic/delegated-apnic-extended-latest"
  "https://ftp.ripe.net/pub/stats/ripencc/delegated-ripencc-extended-latest"
  "https://ftp.arin.net/pub/stats/arin/delegated-arin-extended-latest"
  "https://ftp.lacnic.net/pub/stats/lacnic/delegated-lacnic-extended-latest"
  "https://ftp.afrinic.net/pub/stats/afrinic/delegated-afrinic-extended-latest"
)

WORK="$(mktemp -d "${TMPDIR:-/tmp}/paravan-geoip.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
RAW="$WORK/delegated.txt"
: > "$RAW"
for url in "${SOURCES[@]}"; do
  echo "▸ İndiriliyor: $url"
  curl -fsSL --proto =https --max-filesize 67108864 --max-time 600 --retry 3 --connect-timeout 20 "$url" >> "$RAW"
  echo >> "$RAW"
done

echo "▸ Sıkıştırılıyor…"
# registry|cc|type|start|value|date|status[|extensions]; yalnızca allocated/assigned ve geçerli ülke kodu.
awk -F'|' '
  $3 == "ipv4" && length($2) == 2 && ($7 == "allocated" || $7 == "assigned") {
    split($4, o, ".")
    printf "%u,%s,%s\n", ((o[1] * 256 + o[2]) * 256 + o[3]) * 256 + o[4], $5, toupper($2)
  }' "$RAW" | sort -t, -k1,1n > "$WORK/ipv4.csv"
awk -F'|' '
  $3 == "ipv6" && length($2) == 2 && ($7 == "allocated" || $7 == "assigned") {
    printf "%s,%s,%s\n", $4, $5, toupper($2)
  }' "$RAW" > "$WORK/ipv6.raw"
# IPv6 başlangıçları tam 32 haneli hex'e açılır ve sıralanır (Swift tarafı da bu biçimi okur).
python3 - "$WORK/ipv6.raw" "$WORK/ipv6.csv" <<'PY'
import ipaddress, sys
rows = []
for line in open(sys.argv[1]):
    start, prefix, cc = line.strip().split(",")
    try:
        value = int(ipaddress.IPv6Address(start))
    except ValueError:
        continue
    rows.append((value, int(prefix), cc))
rows.sort()
with open(sys.argv[2], "w") as out:
    for value, prefix, cc in rows:
        out.write(f"{value:032x},{prefix},{cc}\n")
PY

mkdir -p "$DEST"
cp "$WORK/ipv4.csv" "$DEST/ipv4.csv"
cp "$WORK/ipv6.csv" "$DEST/ipv6.csv"
{
  echo "Paravan GeoIP data (IP address → country), compacted from the public RIR delegated-extended statistics."
  echo "Downloaded: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "Sources:"
  for url in "${SOURCES[@]}"; do echo "  $url"; done
  echo "Format: ipv4.csv = start(UInt32),count,CC ; ipv6.csv = start(32 hex),prefix,CC ; sorted by start."
} > "$DEST/SOURCE.txt"
echo "✓ GeoIP verisi hazır: $DEST ($(wc -l < "$DEST/ipv4.csv") IPv4, $(wc -l < "$DEST/ipv6.csv") IPv6 aralığı)"
