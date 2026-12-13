#!/bin/sh
# Beide Bench-Module flashen und Protokoll- und Modustest laufen lassen.
# Der PICkit 2 versorgt nie: Versorgt er beide Module, startet der Orange Pi hart neu
# (2026-12-13, dreimal; danach war jedes Mal die Unit-ID des PICkit 2 verfälscht).
# Deshalb versorgt der PICkit 3 beide, der PICkit 2 schreibt mit -W (Fremdversorgung).
cd /root/src/pk3fw
A="./pk.sh -SBUR142163742 -PPIC16F946"; B="./pk.sh -Spickit2sautter -PPIC16F946"
g() { tr "\r" "\n" | grep -E "Succeeded|rror|ailed|not found"; }
timeout 60 $A -X -I >/dev/null 2>&1; sleep 2
timeout 60 $A -X -I -T -R >/dev/null 2>&1; sleep 1          # PICkit 3 versorgt beide
timeout 180 $B -W -M -F/root/fw/dev4e-relay.hex 2>&1 | g
timeout 120 $B -W -Y -F/root/fw/dev4e-relay.hex 2>&1 | g
timeout 180 $A -X -M -F/root/fw/dev4f-relay.hex 2>&1 | g    # PICkit 3 versorgt selbst
sync
timeout 60 $A -X -I >/dev/null 2>&1; sleep 2; timeout 60 $A -X -I -T -R >/dev/null 2>&1; sleep 1
python3 protocoltest.py; sync
timeout 60 $A -X -I >/dev/null 2>&1; sleep 2; timeout 60 $A -X -I -T -R >/dev/null 2>&1; sleep 1
python3 modetest.py; sync
timeout 60 $A -X -I 2>&1 | grep Operation
echo ENDE
