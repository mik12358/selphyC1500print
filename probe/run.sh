#!/bin/bash
cd "$(dirname "$0")/.."
annotate() { echo "::notice title=$1::$(cut -c1-600 | head -c 3900 | sed 's/%/%25/g' | awk '{printf "%s%%0A",$0}')"; }
b=/usr/libexec/cups/backend/ipp
{ ls -l /usr/libexec/cups/backend; strings - $b | grep -iE "scaling|media|mandatory|fidelity|fit-to|InputSlot|job-creation" | sort -u; } | annotate "backend strings"
cache=$(ls /System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_arm64e* 2>/dev/null | head -20)
{ for f in $cache; do strings -a "$f" 2>/dev/null | grep -E "print-scaling|printer-mandatory-job|cupsMandatory|job-mandatory|media-col.media" ; done | sort | uniq -c | head -40; } | annotate "cache strings"
otool -L $b | annotate "backend libs"
