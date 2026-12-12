# hcLogger – Busmitschnitt auf hal9000

Kopie von `/root/eltakoMS/hcLogger.c` auf hal9000 (läuft als `/usr/local/sbin/hcLogger`,
Dienst `hcLogger`, liest `/dev/ttyHomecontrol` und schreibt `/var/log/homecontrol.log`).
Der Logger liest nur; er sendet nie.

## Varianten

| Bauen | Für |
|---|---|
| `gcc -O2 -Wall -DHAVE_TERMIOS -o hcLogger hcLogger.c` | Firmware, die jetzt im Haus läuft |
| `gcc -O2 -Wall -DHAVE_TERMIOS -DPROTO_V2 -o hcLogger hcLogger.c` | Firmware `multimaster`/`terrassentuer` (Konfigurationsblöcke, Statusframes) |
| `gcc -O2 -Wall -DHAVE_TERMIOS -DPROTO_CRC -o hcLogger hcLogger.c` | Firmware mit CRC in jedem Frame (Branch `crc`) |

Behobene Fehler gegenüber dem Stand von 2018:
- Die Framelänge wurde aus dem Kommandobyte des *vorigen* Frames bestimmt (das aktuelle
  war noch nicht gelesen). Jetzt erst Kommandobyte lesen, dann Länge.
- Ein abgebrochener Frame blockierte, bis genug Bytes kamen, und verschluckte so
  Folgeframes. Jetzt wird er nach 50 ms Stille verworfen.
- Konfigurationsdump der alten Firmware ist 258 Byte (`00 0D ID` + EEPROM 1..255),
  nicht 259; Zeitframes `09`/`0B` (8 Byte) waren unbekannt.
- Doppeltes `fclose` bei Lesefehler, `read()`-Fehler (-1) nicht erkannt,
  ungeprüftes `strcpy` der Argumente.

Mit `-DPROTO_V2` zusätzlich: `0C` 4 Byte, `0D`/`0E` 21 Byte, Statusframe `00 30 ID` +
4 Byte. Status wird nur protokolliert, wenn er sich je Gerät ändert:
`STATUS D4f in=0000 out=000a`. Das Logformat aller anderen Zeilen ist unverändert.

Mit `-DPROTO_CRC` (schließt V2 ein): jede Länge plus 1 CRC-Byte, außer `0D`/`0E` (21 Byte,
ihr letztes Byte ist die Frame-CRC). Die Längenangabe im Log steigt entsprechend
(`4 CMDPEDGE …` statt `3 CMDPEDGE …`). Frames mit falscher CRC erscheinen als
`4 CRCERR D4f C13` (Gerät, Kommando) und werden nicht ausgewertet.

## Test

```sh
mkdir -p /tmp/hclock
gcc -O2 -DHAVE_TERMIOS -DLOCKPATH=\"/tmp/hclock\" -o /tmp/hc1 hcLogger.c
gcc -O2 -DHAVE_TERMIOS -DLOCKPATH=\"/tmp/hclock\" -DPROTO_V2 -o /tmp/hc2 hcLogger.c
gcc -O2 -DHAVE_TERMIOS -DLOCKPATH=\"/tmp/hclock\" -DPROTO_CRC -o /tmp/hc3 hcLogger.c
python3 test_hclogger.py /tmp/hc1 /tmp/hc2 /tmp/hc3
```

`-f` mit einer Datei oder FIFO statt eines tty spielt einen Bytestrom ab (für Tests).

## Einspielen auf hal9000

Stand: V1 (ohne `-DPROTO_V2`) seit 2026-12-12 00:24 installiert, gebaut in
`/root/eltakoMS/hcLogger-2026-12-12/`; das Programm von 2018 liegt als
`/usr/local/sbin/hcLogger.2018-06-19`. Zurück: `systemctl stop hcLogger`, diese Datei
nach `/usr/local/sbin/hcLogger` kopieren, `systemctl start hcLogger`.

Für die neue Firmware mit `-DPROTO_V2` bauen, gleichzeitig mit dem Flashen der Module.

```sh
cd /root/eltakoMS && cp hcLogger.c hcLogger.c.$(date +%F)   # Sicherung
# neue hcLogger.c, config.h hierher kopieren, dann:
gcc -O2 -Wall -DHAVE_TERMIOS -o hcLogger hcLogger.c
cp /usr/local/sbin/hcLogger /usr/local/sbin/hcLogger.$(date +%F)
systemctl stop hcLogger && cp hcLogger /usr/local/sbin/ && systemctl start hcLogger
```
