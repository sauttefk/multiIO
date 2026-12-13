# Bench-Test (HIL) für multiIO

Werkzeuge für den Testaufbau mit zwei multiIO-Modulen an einem Linux-Host
(erprobt auf Orange Pi Zero mit Armbian, Dezember 2026).

## Aufbau

| Teil | Anschluss | Rolle |
|---|---|---|
| Modul A | PICkit 3 (Scripting-Firmware 2.32.04) | Tabelle `0x4f`: alle Funktionsmodi auf eigenen Eingängen |
| Modul B | PICkit 2 (Firmware 2.32.00) | Tabelle `0x4e`: Toggle Ausgang 15−n bei Eingang n von `0x4f` |
| RS485-Adapter | FTDI „USB TO RS-422/485“, `/dev/ttyUSB0` | Bus, 38400 8N1, liefert das eigene Echo zurück |

Die 5-V-Versorgung beider Module ist im Aufbau verbunden: Schaltet ein PICkit
VDD ein, laufen beide Module. Immer nur ein PICkit einschalten. Der Host
braucht ein ausreichend starkes Netzteil; mit einem schwachen ist er beim
Auslesen hart ausgefallen.

## Werkzeuge

- `pk2cmd` 1.27.03 aus <https://github.com/jaka-fi/pk2cmd> (`make linux`).
  Die PICkit-3-Scripting-Firmware lässt sich damit nicht aufspielen; dafür
  PICkitminus unter Windows verwenden.
- `gpasm` (gputils 1.5.2), `python3-serial`, `python3-usb`.
- `pk2cmd` auf dem Mac (Apple Silicon, nativ), installiert in `~/.local/bin` zusammen mit
  `PK2DeviceFile.dat` 2.64.36 (vom Bench; `pk2cmd` sucht sie im PATH):
  ```sh
  git clone https://github.com/jaka-fi/pk2cmd && cd pk2cmd/pk2cmd   # braucht brew libusb
  sed -i '' 's/^#ifndef __APPLE__$/#if !defined(__APPLE__) || !defined(MACOSX_HID)/' pk2usb.h
  make TARGET=freebsd LIBUSB=/opt/homebrew CC=c++ DBG="-O2 -w"
  ```
  Die Änderung in `pk2usb.h` ist nötig, weil der Header auf macOS sonst den alten
  IOKit-Weg statt libusb annimmt. Mit angeschlossenem PICkit noch nicht getestet;
  macOS belegt HID-Geräte selbst, eventuell ist `sudo` nötig.

## Programmieren und auslesen

Versorgt das PICkit das Modul selbst, braucht es „VPP zuerst“ (`-X`, MCLR ist aus).
Fremdversorgt geht es mit `-W` (2026-12-13 geprüft): PICkit 3 versorgt beide Module
(`-X -T -R`), PICkit 2 liest mit `-W` die ID `1460`, schreibt 0x4e (`-M`), verifiziert
(`-Y`), danach antworten beide am Bus. Die frühere Notiz „mit `-W` liest es `0000`“ war
falsch oder betraf einen Aufbau ohne Versorgung.

**Nicht** den PICkit 2 beide Module versorgen lassen (`-T`): Der Orange Pi ist dabei
dreimal hart neu gestartet (zuletzt im alten `run-relay.sh`, das 0x4e mit dem PICkit 2 und
dessen Versorgung flashte; früher ging das), vermutlich Einbruch der USB-Versorgung.
`host/run-relay.sh` flasht 0x4e deshalb mit `-W`, während der PICkit 3 versorgt. Beim ersten Mal war
danach die Unit-ID des PICkit 2 verfälscht (`pic?it2sautter`, dann leer); zurückgesetzt mit
`pk2cmd -Npickit2sautter` (der PICkit 2 meldet sich erst einige Sekunden danach wieder). Die Versorgung übernimmt immer der PICkit 3.

```sh
pk2cmd -SBUR142163742 -PPIC16F946 -X -I                       # ID lesen (1460)
pk2cmd -SBUR142163742 -PPIC16F946 -X -GFabzug.hex             # alles auslesen
pk2cmd -SBUR142163742 -PPIC16F946 -X -Fbuild/multiIO.hex -M   # löschen, schreiben, prüfen
pk2cmd -SBUR142163742 -PPIC16F946 -X -I -T -R                 # Versorgung an, Modul läuft
pk2cmd -SBUR142163742 -PPIC16F946 -X -I                       # Versorgung aus
```

Für Modul B `-Spickit2sautter` statt `-SBUR142163742`.

## Skripte

- `modetest.py` – sendet Flanken im Namen von `0x4f` und prüft die
  Ausgangsregister beider Module gegen die Erwartung aus `src/functions.asm`.
  Deckt Passthrough, Toggle (mit und ohne Zeit), Toggle dual, Zweistufig,
  Timer, Blinker, Jalousie, Fenster und Markise ab; dauert rund 2,5 min
  (`--quick`: ohne die 66-s-Langzeitprüfung). Module vorher frisch einschalten.
  Geprüft wird nur die Registerebene, nicht die Ausgangstreiber und nicht der
  Eingangspfad über die Optokoppler.
- `bus.py BAUD SEKUNDEN [hex …]` – mithören bzw. Bytes unverändert senden; die CRC
  muss mit angegeben werden, z. B. `bus.py 38400 1 00 04 4f 3c` (Poll an 0x4f).
  Ohne sie ignoriert die Firmware mit CRC den Frame.
- `bustime.py BAUD N` – sendet N Polls ohne CRC an ein nicht vorhandenes Gerät; misst
  nur die Sendedauer über das Echo, die Module werten die Frames nicht aus.
- `pk3volt.py` – liest Spannungen und Status des PICkit 3 (Scripting-Firmware).
- `test_strip.py` – prüft ohne Hardware den Statusfilter: Statusframes nur an
  Frame-Grenzen und mit gültiger CRC entfernen, nie aus Blockdaten oder Echos.

## Konfiguration über den Bus (`config.py`)

```sh
python3 config.py read 4f                         # EEPROM von 0x4f als Hexdump
python3 config.py read 4f -o 4f.bin               # als 256-Byte-Datei
python3 config.py diff 4f build/multiIO.device0x4f.hex
python3 config.py write 4f build/multiIO.device0x4f.hex
```

`write` liest erst alles, schreibt nur geänderte Blöcke und deaktiviert die
Tabelle (Byte 3 = 0), bis der letzte Block sitzt; zum Schluss wird alles
zurückgelesen. Die Geräte-ID (Byte 0) lässt sich so nicht ändern. Während des
Schreibens schaltet das Modul die Motor- und Richtungsausgänge (Jalousie,
Markise, Fenster) aus; Lichter bleiben.

Vor dem Schreiben wird die Tabelle geprüft. Eine ungültige Tabelle (unbekanntes
Modusbyte, keine Endekennung) wird abgelehnt, außer mit `--force`. Nur ein Hinweis
ohne Ablehnung kommt, wenn Einträge desselben Motorausgangs unterschiedliche
Zeiten haben: Die Firmware führt einen Zustand je Motor, und die Fahrzeit setzt
der Eintrag, der den Zustandswechsel ausführt, nicht unbedingt der des gedrückten
Tasters.

## Host-Temperatur (`host/`)

Der Orange Pi ist zweimal ausgefallen, während ein PICkit die Module
versorgte (Ursache Hitze oder Versorgung, nicht geklärt). Deshalb:

- Höchsttakt in `/etc/default/cpufrequtils` auf `MAX_SPEED=816000` begrenzt.
- `host/pk.sh` – Aufruf wie `pk2cmd`, wartet aber, bis die CPU unter
  `LIMIT_C` (Standard 70 °C) liegt, und bricht nach `MAX_WAIT` s ab (Exit 3).
- `modetest.py`/`protocoltest.py` starten nur unter 70 °C und brechen bei 80 °C ab.
- `host/templog.sh` + `host/templog.service` – protokolliert alle 30 s
  Temperatur, Takt und Last nach `/var/lib/templog/templog.csv` (SD-Karte,
  übersteht einen Absturz). Installation:

  ```sh
  install -m 755 host/templog.sh /usr/local/sbin/templog.sh
  install -m 644 host/templog.service /etc/systemd/system/templog.service
  systemctl daemon-reload && systemctl enable --now templog.service
  ```

## Abzüge (`dumps/`)

Zustand der beiden Module vor dem ersten Schreibzugriff (2026-12-10):

- `bench1-0x4e-115200-2026-12-10.hex` – Modul A: Gerät `0x4e`, Programmstand
  vor Commit 2aaaf32 („new inverted blink mode“), 115200 Baud.
- `bench2-0x4e-38400-2026-12-10.hex` – Modul B: wortgleich mit dem Build von
  Commit 708897f für `0x4e`.
