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
python3 test_send.py /tmp/hc1 /tmp/hc3      # Sendeweg -q an einem Pseudo-Terminal
```

`-f` mit einer Datei oder FIFO statt eines tty spielt einen Bytestrom ab (für Tests).

## Senden über den Logger (`-q FIFO`)

Mit `-q /run/hcLogger.fifo` legt der Logger eine FIFO an und ist der einzige Prozess, der
auf die Schnittstelle schreibt. Andere Programme schreiben je Frame eine Zeile hex ohne
CRC hinein, z. B. `echo "00 7F 02" > /run/hcLogger.fifo`.

- Gesendet wird ein Frame nach dem anderen, erst nach 20 ms Ruhe auf dem Bus.
- Mit `-DPROTO_CRC` hängt der Logger die CRC an; die Absender bleiben beim Umstieg gleich.
- Das Frame muss binnen 150 ms unverändert als Echo zurückkommen (der FTDI-Adapter im Haus
  liefert das Echo: die Abendbefehle `00 7F 02` stehen im Log). Sonst sendet er nach 10–50 ms
  Zufallspause erneut, höchstens 5-mal, dann `SENDFAIL <bytes>` im Log.
- Falsche Zeilen (kein Hex, kein `00` am Anfang, Länge passt nicht zum Kommando) werden nicht
  gesendet und als `SENDERR …` protokolliert. Warteschlange: 128 Frames.
- Mit `-q` schaltet der Logger RTS/CTS ab (wie bisher `homecontrol.pl` mit `handshake none`).

`homecontrol-fifo.patch` stellt `/root/homecontrol.pl` darauf um (das Skript selbst liegt
bewusst nicht im Repo):
- Frames gehen über die FIFO statt über `Device::SerialPort`; läuft der Logger nicht mit
  `-q`, bricht das Skript mit Fehlermeldung ab, statt still nichts zu senden.
- Das Warten auf Dunkelheit (16:30-Lauf) endet nach 6 Stunden. Vorher lief das Skript
  endlos, wenn die Wetterstation nie „dunkel“ meldet, und jeden Tag kam ein Prozess hinzu.

Einspielen (nicht ausgeführt, nur mit Freigabe), geht mit der jetzigen Firmware:
1. Logger mit `-q` bauen und installieren wie unten; in `/etc/init.d/hcLogger` die Startzeile
   ergänzen: `--exec $DAEMON -b -m -- -q /run/hcLogger.fifo`.
2. `cp /root/homecontrol.pl /root/homecontrol.pl.$(date +%F)`,
   `patch /root/homecontrol.pl < homecontrol-fifo.patch`.
3. Prüfen: `/root/homecontrol.pl 3`, dann `/root/homecontrol.pl 2` (`00 90 03` / `00 80 03`,
   Lampe an und aus) und im Log die Echos ohne `SENDFAIL` sehen.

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
