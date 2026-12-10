#!/bin/sh
# pk2cmd mit Temperaturpruefung: wartet, bis die CPU unter LIMIT_C liegt (Standard 70 C),
# und bricht nach MAX_WAIT Sekunden (Standard 600) ab. Aufruf wie pk2cmd: pk.sh -SBUR... -PPIC16F946 -X -I
LIMIT_C=${LIMIT_C:-70}
MAX_WAIT=${MAX_WAIT:-600}
PK2CMD=${PK2CMD:-/root/src/pk2cmd.2/pk2cmd/pk2cmd}
waited=0
while :; do
  t=$(( $(cat /sys/class/thermal/thermal_zone0/temp) / 1000 ))
  [ "$t" -lt "$LIMIT_C" ] && break
  if [ "$waited" -ge "$MAX_WAIT" ]; then
    echo "pk.sh: CPU ${t} C, nach ${waited} s immer noch >= ${LIMIT_C} C - Abbruch" >&2
    exit 3
  fi
  echo "pk.sh: CPU ${t} C >= ${LIMIT_C} C, warte ..." >&2
  sleep 10; waited=$((waited + 10))
done
sync
cd "$(dirname "$PK2CMD")" && exec "$PK2CMD" "$@"
