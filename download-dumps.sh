#!/bin/bash
# Download the enwiki dump files needed for the MediaWiki mirror, then verify them.
# Resumable: re-run to continue. Usage: download-dumps.sh [YYYYMMDD]
set -u
D=${1:-20261201}
B=https://ftpmirror.your.org/pub/wikimedia/dumps/enwiki/$D
OUT=/mnt/nas/mediawiki/dumps/$D
mkdir -p "$OUT" && cd "$OUT"
TABLES="page redirect linktarget pagelinks templatelinks categorylinks category page_props page_restrictions langlinks iwlinks imagelinks externallinks site_stats"
FILES="enwiki-$D-pages-articles-multistream.xml.bz2 enwiki-$D-pages-articles-multistream-index.txt.bz2"
for t in $TABLES; do FILES="$FILES enwiki-$D-$t.sql.gz"; done

curl -sf "$B/enwiki-$D-sha1sums.txt" -o sha1sums.txt
curl -sf "$B/dumpstatus.json" -o dumpstatus.json
for f in $FILES; do
  echo "$(date '+%F %T') downloading $f"
  for try in 1 2 3 4 5; do wget -c -q "$B/$f" && break; echo "  retry $try"; sleep 30; done
done

echo "$(date '+%F %T') verifying"
fail=0
for f in $FILES; do
  if grep -q " $f\$" sha1sums.txt; then
    grep " $f\$" sha1sums.txt | sha1sum -c --quiet - || fail=1
  else   # recombined multistream files have no sha1 published; check size instead
    want=$(python3 -c "import json;j=json.load(open('dumpstatus.json'))['jobs']['articlesmultistreamdumprecombine']['files'];print(j['$f']['size'])")
    [ "$(stat -c %s "$f")" = "$want" ] || { echo "$f: size mismatch"; fail=1; }
  fi
done
[ $fail = 0 ] && echo "$(date '+%F %T') ALL OK" || echo "$(date '+%F %T') VERIFY FAILED"
