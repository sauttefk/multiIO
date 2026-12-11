#!/bin/sh
# Prueft auf Modul A (0x4f, PICkit 3): im EEPROM gespeicherte Motorausgaenge werden
# beim Einschalten nie wiederhergestellt, Lichter schon.
#   Aufruf: savedout-test.sh TEST.hex NORMAL.hex
#   TEST.hex:   gebaut mit gpasm ... -D device=0x4f -D savedOutputs=0x0320
#               (0x0020 Licht, 0x0300 Jalousie Motor + Richtung)
#   NORMAL.hex: die normale Firmware, wird am Ende wieder aufgespielt
# Erwartet: nach dem Einschalten Ausgaenge 0x0020.
set -u
TEST=$1; NORMAL=$2
cd /root/src/pk3fw || exit 1
A="./pk.sh -SBUR142163742 -PPIC16F946 -X"
rc=0
timeout 60 $A -I >/dev/null 2>&1
timeout 180 $A -F"$TEST" -M 2>&1 | tr '\r' '\n' | grep -E "Succeeded|rror"
timeout 60 $A -I >/dev/null 2>&1; sleep 2
timeout 60 $A -I -T -R >/dev/null 2>&1; sleep 1
python3 - <<'EOF' || rc=1
import sys
from modetest import Bus
b = Bus("/dev/ttyUSB0")
a = b.outputs(0x4f)
ok = a == 0x0020
print("%-62s %s  A=%04x" % ("gespeichert 0320: nach Einschalten nur Licht an", "ok" if ok else "FEHLER", a))
b.xfer([0, 1, 0xff])          # alles aus
sys.exit(0 if ok else 1)
EOF
timeout 60 $A -I >/dev/null 2>&1
timeout 180 $A -F"$NORMAL" -M 2>&1 | tr '\r' '\n' | grep -E "Succeeded|rror"
timeout 60 $A -I -T -R >/dev/null 2>&1
echo "ENDE rc=$rc"
exit $rc
