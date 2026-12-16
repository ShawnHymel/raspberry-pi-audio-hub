#!/usr/bin/env bash
#
# check-levels.sh — record a sample from the HiFiBerry ADC and report levels.
#
# Play a LOUD passage on your source before running this.
#
# Usage:
#   ./check-levels.sh           # 30 second sample
#   ./check-levels.sh 10        # 10 second sample
#
set -euo pipefail

CARD=sndrpihifiberry
DURATION="${1:-30}"
OUT="${TMPDIR:-/tmp}/levels-$$.wav"
trap 'rm -f "$OUT"' EXIT

command -v sox >/dev/null || { echo "sox not installed: sudo apt install -y sox"; exit 1; }

printf '\n\033[1;36m==> Recording %ss from %s\033[0m\n\n' "$DURATION" "$CARD"
arecord -D "hw:CARD=$CARD" -f S16_LE -r 44100 -c 2 -V stereo -d "$DURATION" "$OUT"

stat_of() { sox "$OUT" -n "$@" stat 2>&1; }
field()   { grep -F "$1" | awk -F: '{gsub(/ /,"",$2); print $2}'; }

PEAK=$(stat_of | field 'Maximum amplitude')
RMS=$(stat_of | field 'RMS     amplitude')
DC=$(stat_of  | field 'Mean    amplitude')
LPEAK=$(stat_of remix 1 | field 'Maximum amplitude')
LRMS=$(stat_of  remix 1 | field 'RMS     amplitude')
RPEAK=$(stat_of remix 2 | field 'Maximum amplitude')
RRMS=$(stat_of  remix 2 | field 'RMS     amplitude')

db() { awk -v v="$1" 'BEGIN{ if (v+0<=0) print "   -inf"; else printf "%7.1f", 20*log(v)/log(10) }'; }

printf '\n\033[1;36m==> Levels\033[0m\n\n'
printf '              amplitude      dBFS\n'
printf '  peak        %9s   %s\n'   "$PEAK"  "$(db "$PEAK")"
printf '  rms         %9s   %s\n\n' "$RMS"   "$(db "$RMS")"
printf '  left  peak  %9s   rms %9s\n'   "$LPEAK" "$LRMS"
printf '  right peak  %9s   rms %9s\n\n' "$RPEAK" "$RRMS"
printf '  dc offset   %9s\n\n' "$DC"

# ------------------------------------------------------------- assessment ---
awk -v p="$PEAK" -v l="$LRMS" -v r="$RRMS" '
BEGIN {
  if (p >= 0.999)
    print "\033[1;31m  CLIPPING. Reduce PGA gain by 3-6 dB and re-run.\033[0m"
  else if (p < 0.02)
    print "\033[1;31m  Essentially silent. Check the source is connected to J2 (the 3.5mm\n  jack) and NOT the RCA jacks, which are the DAC output.\033[0m"
  else if (p < 0.35)
    print "\033[1;33m  Low. Raise PGA gain ~3-6 dB.\033[0m"
  else if (p > 0.80)
    print "\033[1;33m  Hot. Lower PGA gain ~3 dB to leave headroom for vinyl\n  transients and louder pressings.\033[0m"
  else if (p >= 0.55)
    print "\033[1;32m  Good. Peak is in the target range (0.55-0.70).\033[0m"
  else
    print "\033[1;33m  Slightly low but usable. +1.5 to +3 dB would be ideal.\033[0m"

  if (l > 0 && r > 0) {
    d = 20*log(l/r)/log(10); if (d < 0) d = -d
    if (d > 3.0)
      printf "\033[1;33m  Channel imbalance: %.1f dB. Over ~3 dB suggests a cable, cartridge\n  or preamp fault rather than program material.\033[0m\n", d
    else
      printf "  Channel balance: %.1f dB difference (normal is under ~2 dB).\n", d
  }
}'

printf '\n  Adjust with:\n'
printf "    amixer -c %s sset 'PGA Gain Left'  '3.0dB'\n" "$CARD"
printf "    amixer -c %s sset 'PGA Gain Right' '3.0dB'\n" "$CARD"
printf '\n  Then persist:  sudo alsactl store\n\n'
