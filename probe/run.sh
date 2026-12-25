#!/bin/bash
# Throwaway: how a JPEG goes from the app to the SELPHY through the print system.
cd "$(dirname "$0")/.."
kept="$RUNNER_TEMP/received"; mkdir -p "$kept"
python3 scripts/fake-selphy.py "$kept" 8632 & 
sleep 2
sudo lpadmin -p Canon_SELPHY_CP1500 -E -v ipp://127.0.0.1:8632/ipp/print -P Tests/Fixtures/Canon_SELPHY_CP1500.ppd
sudo cupsctl --debug-logging
app="$RUNNER_TEMP/Probe.app"; mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>it.spinolo.probe</string><key>CFBundleExecutable</key><string>probe</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
P
clang -fobjc-arc -o "$app/Contents/MacOS/probe" probe/probe.m -framework AppKit -framework ApplicationServices -framework ImageIO -lcups 2>&1 | tail -20
cp "$app/Contents/MacOS/probe" "$RUNNER_TEMP/plain"
codesign --force --options runtime --entitlements Packaging/SELPHYCP1500Print.entitlements --sign - "$app"
annotate() { echo "::notice title=$1::$(cut -c1-900 | head -c 3900 | sed 's/%/%25/g' | awk '{printf "%s%%0A",$0}')"; }
one() { # name, command...
  local title="$1"; shift
  local before=$(ls "$kept"/*.json 2>/dev/null | wc -l)
  perl -e 'alarm 60; exec @ARGV' "$@" > "$RUNNER_TEMP/out.txt" 2>&1; echo "exit $?" >> "$RUNNER_TEMP/out.txt"
  for i in $(seq 40); do [ $(ls "$kept"/*.json 2>/dev/null | wc -l) -gt $before ] && break; sleep 1; done
  sleep 2
  { cat "$RUNNER_TEMP/out.txt"
    for f in $(ls -t "$kept"/*.json 2>/dev/null | head -$(( $(ls "$kept"/*.json 2>/dev/null | wc -l) - before ))); do
      echo "received $(shasum -a 256 "${f%.json}.bin" | cut -c1-12) $(file -b "${f%.json}.bin" | cut -c1-90)"
      python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(json.dumps(d,separators=(",",":")))' "$f"
    done
    lpstat -W completed -o | head -3; lpstat -p; } | annotate "$title"
}
P="$RUNNER_TEMP/plain"; S="$app/Contents/MacOS/probe"
one "1 pm plain" "$P" pm-plain
one "2 pm fill" "$P" pm-fill
one "3 cups fill" "$P" cups-fill
one "4 normal" "$P" normal
one "5 sandbox pm fill" "$S" pm-fill
one "6 sandbox cups fill" "$S" cups-fill
one "7 sandbox pm copies" "$S" pm-copies
sudo grep -E "ipp_attribute|print-scaling|media-col|Started filter|cupsFilter|argv\[5\]" /var/log/cups/error_log | tail -60 | annotate "9 cups log"
{ grep -n "PMPrinterPrintWithFile" -B12 -A12 "$(xcrun --show-sdk-path)/System/Library/Frameworks/ApplicationServices.framework/Frameworks/PrintCore.framework/Headers/PMCore.h" | tail -50; } | annotate "9 header"
