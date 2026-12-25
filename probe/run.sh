#!/bin/bash
cd "$(dirname "$0")/.."
annotate() { echo "::notice title=$1::$(cut -c1-600 | head -c 3800 | sed 's/%/%25/g' | awk '{printf "%s%%0A",$0}')"; }
if [ "$1" = strings ]; then
  b=/usr/libexec/cups/backend/ipp
  strings - $b | grep -iE "scaling|media|mandatory|fidelity|fit-to|InputSlot|job-creation" | sort -u | annotate "backend strings"
  { for f in /System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_arm64e*; do case $f in *.map|*.symbols) continue;; esac
      LC_ALL=C grep -a -o -E "[a-z-]*(print-scaling|mandatory-job|cupsMandatory|job-mandatory|media-source|fit-to-page)[a-z-]*" "$f" 2>/dev/null; done | sort | uniq -c | head -40; } | annotate "cache strings"
  exit 0
fi
newest=$(ls -d /Applications/Xcode_*.app 2>/dev/null | grep -v -i beta | sort -V | tail -1); [ -n "$newest" ] && sudo xcode-select -s "$newest/Contents/Developer"
nohup python3 scripts/fake-selphy.py "$RUNNER_TEMP/received" 8632 > /dev/null 2>&1 &
sudo lpadmin -p Canon_SELPHY_CP1500 -E -v ipp://127.0.0.1:8632/ipp/print -P Tests/Fixtures/Canon_SELPHY_CP1500.ppd
swift build --build-tests > "$RUNNER_TEMP/build.log" 2>&1 || { grep -E "error" "$RUNNER_TEMP/build.log" | sort -u | head -40 | annotate "build errors"; exit 1; }
mkdir -p "$RUNNER_TEMP/shots"
SELPHY_DIALOG_PROBE="$RUNNER_TEMP/shots" perl -e 'alarm 180; exec @ARGV' swift test --skip-build --filter DialogProbeTests > "$RUNNER_TEMP/dialog.log" 2>&1
grep -E "probe|error|passed|failed" "$RUNNER_TEMP/dialog.log" | annotate "dialog"
cat "$RUNNER_TEMP"/received/*.json | grep -E "job-name|color-mode|copies|document-format" | annotate "received"
find "$HOME" "$TMPDIR" -name "probe-*.pdf" -mmin -5 2>/dev/null | annotate "pdf files"
for n in gray pdf print-left gray-left pdf-left; do
  f="$RUNNER_TEMP/shots/$n.png"; [ -s "$f" ] || { echo none | annotate "shot $n none"; continue; }
  sips -Z 800 -s format jpeg -s formatOptions 35 "$f" --out "$RUNNER_TEMP/$n.jpg" > /dev/null
  base64 -b 0 < "$RUNNER_TEMP/$n.jpg" | fold -w 3800 | { i=0; while read -r l || [ -n "$l" ]; do printf '::notice title=shot %s %02d::%s\n' $n $i "$l"; i=$((i+1)); done; }
done
