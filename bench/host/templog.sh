#!/bin/sh
# Schreibt alle 30 s Temperatur, Takt und Last nach /var/lib/templog/templog.csv.
# Liegt auf der SD-Karte (nicht im RAM-Log), damit die Werte einen Absturz ueberleben.
D=/var/lib/templog
F=$D/templog.csv
mkdir -p "$D"
[ -f "$F" ] || echo "zeit,temp_C,takt_MHz,last1" > "$F"
while :; do
  t=$(cat /sys/class/thermal/thermal_zone0/temp)
  f=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq)
  echo "$(date +%FT%T),$((t / 1000)),$((f / 1000)),$(cut -d' ' -f1 /proc/loadavg)" >> "$F"
  sync "$F" 2>/dev/null || sync
  # Datei auf die letzten 20000 Zeilen (ca. 1 Woche) begrenzen
  if [ "$(wc -l < "$F")" -gt 21000 ]; then
    { head -1 "$F"; tail -20000 "$F" | grep -v '^zeit'; } > "$F.tmp" && mv "$F.tmp" "$F"
  fi
  sleep 30
done
