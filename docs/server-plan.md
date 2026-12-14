# multiIO-Server: Plan

Stand 2026-12-14. Ergebnis der Abwägung mit drei unabhängigen Bewertungen (Architektur,
Datenformat/Schnittstellen, Sicherheit/Betrieb) und der Entscheidungen des Eigentümers.

## Ziel

Eine Serverkomponente, die
1. den Busverkehr mitschreibt (besseres Format als `homecontrol.log`),
2. zentrale Befehle nach Zeit und Bedingung sendet (z. B. Jalousien bei Dunkelheit),
3. die EEPROM-Konfiguration der Module liest, schreibt und verifiziert,

portabel auf Linux (hal9000, Orange Pi) und ESP32, mit möglichst wenig Abhängigkeiten.

## Entscheidungen

| Frage | Entscheidung |
|---|---|
| Rolle des ESP32 | ersetzt hal9000 **autark**: Bus, Zeitplan, Konfiguration, Wetterstation |
| Wetterdaten fehlen/veraltet | **Ersatzregel nach Zeit**: Sonnenuntergang + Puffer |
| Schnittstelle nach außen | **LAN mit Token** (TCP-Zeilenprotokoll), lokal zusätzlich Unix-Socket |
| Aufbewahrung Rohlog | **unbegrenzt** |
| Protokollstand | nur Firmware mit CRC; bis zum Umstieg bleibt `hcLogger` im Haus |

Daraus folgt: ein portabler **C99-Kern** (nur libc/libm) mit dünnen Plattformschichten für
POSIX und ESP-IDF. Python/Go auf Linux plus eigene ESP32-Firmware hätte Arbitrierung,
Konfigurationsablauf und Regeln doppelt; MicroPython ist für die 4–10-ms-Fenster am Bus
zu unruhig (GC); Rust bringt eine große Toolchain. Ein ESP32 als reine Byte-Brücke ins
WLAN scheidet aus: WLAN-Jitter verträgt sich nicht mit Carrier Sense und Echo-Prüfung.

## Architektur

```
            ┌──────────────────── Kern (C99, plattformfrei) ────────────────────┐
 UART  ───▶ │ Frameparser/CRC ─▶ Bus-Arbiter (Queue, CS, Echo, Retry, Transaktion) │
 Wetter ──▶ │ Eltako-Parser   ─▶ Regeln/Zeitplan (Sonne NOAA, Zufall, Fristen)    │
 Socket ──▶ │ Befehlsprotokoll ─▶ Konfig-Engine (sicherer 4-Schritt-Ablauf, Journal) │
            │ Log-Encoder, Modulüberwachung (lost/back), Zähler                  │
            └───────────────▲──────────────────────────────────▲─────────────────┘
                 Plattform: Zeit (monoton, UTC, Sync-Status), UART, Dateien/SD,
                 Sockets, persistenter Kleinspeicher (Journal, „heute erledigt“), Watchdog
```

- **Ein Besitzer des Busses.** Genau dieser Prozess öffnet den Port. Logger, Zeitplan und
  Konfiguration sind Teile davon; `config.py` und das CLI werden Clients des Sockets.
- **Ereignisgetrieben, ohne Threads im Kern:** Die Plattform liefert Bytes und Zeit hinein,
  der Kern gibt Aktionen zurück (senden, loggen, speichern). So läuft derselbe Kern unter
  `select()` auf Linux und in einer Task auf dem ESP32, und er lässt sich mit aufgezeichneten
  Byteströmen und simulierter Zeit testen.
- **Ausgangspunkt:** `tools/hcLogger/hcLogger.c` (Sendeweg mit Carrier Sense, Echo, Queue
  ist schon erprobt), umgebaut auf diese Struktur.

## Log

Eine Zeile pro Ereignis, Text, `key=value`, UTC mit Millisekunden, Rohbytes immer dabei:

```
2026-12-14T15:43:53.123Z rx 00170701 edge d=07 i=7 e=pos
2026-12-14T15:44:00.010Z rx 0030070f00000178 status d=07 in=000f out=0100 din=0004 dout=0000
2026-12-14T16:30:00.002Z tx 007f0212 cmd d=02 c=7f src=rule:dusk
2026-12-14T16:30:00.050Z rx 00300b1122334455 crcerr d=0b c=30   (CRC absichtlich falsch)
2026-12-14T16:31:10.000Z ev lost d=0b last=2026-12-14T16:30:40.120Z
```

- Status nur bei Änderung (mit geänderten Bits), dazu ein Schnappschuss aller Module beim
  Start und stündlich, `lost`/`back`, wenn ein Modul länger als 30 s keinen Status sendet.
- Keine Namen im Log; die Namentabelle wird aus den Kommentaren in `parameter.asm`
  erzeugt und nur bei der Anzeige verwendet.
- Unbegrenzte Aufbewahrung: Tagesdateien (`bus-2026-12-14.log`), ältere komprimiert. Auf
  dem ESP32 heißt das **SD-Karte** (kein Dauerlog im internen Flash), optional zusätzlich
  Syslog an einen Rechner im LAN.
- Vor Zeitsync (ESP32 nach Neustart): `t=unsync up=<ms>` statt Datum.
- Die heutigen Auswertungen (grep auf `homecontrol.log`) müssen angepasst werden; ein
  Übersetzer ins alte Format ist möglich, falls nötig.

## Befehle und Abfragen

Ein Zeilenprotokoll, lokal über Unix-Socket (Rechte über Gruppe), im LAN über TCP:

```
auth <token>
send 00 7f 02              → ok queued id=17 / ok sent id=17 / err sendfail id=17
status 07                  → ok d=07 in=000f out=0100 age=3.2s
ee read 07                 → ok <256 Byte hex>
ee write 07 <256 Byte hex> → nur im Wartungsmodus
maint on 600 / maint off   → Wartungsmodus mit Zeitlimit
sub log                    → Logzeilen live
```

- **Rechte je Quelle:** Regeln senden nur `7F/5F/6Y/4Y` und die Lampenbefehle; über das Netz
  sind `01` (alles aus), `02` (Reset) und `0E` gesperrt, `0E` nur im Wartungsmodus.
- **Token ohne TLS** ist im LAN mitlesbar. Bewusst gewählt; Ausgleich: nur im eigenen Netz
  lauschen, Befehls-Whitelist, Ratenlimit, jeder Netzbefehl im Log mit Quelle.

## Zeitplan und Regeln

Regeln als Daten in der Konfigurationsdatei (INI-artig, eigener Parser), keine Skriptsprache:

```
[rule dusk]
after   = sunset            ; berechnet (NOAA), Koordinaten auf 0,01° in der lokalen Config
when    = darkness < 15     ; Eltako-Wetterstation
max_age = 60s               ; Wetterdaten älter: Ersatzregel
fallback= sunset + 30m
send    = 00 7f 02, 00 7f 02
once    = daily
[rule lamp_on]
at = 21:38 ±60s
send = 00 90 03
```

- Ohne gültige Uhrzeit (kein NTP-Sync) keine zeitgesteuerte Aktion, aber Warnung.
- „Heute erledigt“ wird dauerhaft gespeichert, damit ein Neustart nichts doppelt auslöst.
- Ratenlimit je Regel und global; keine Regel reagiert auf Statusframes, die ein eigener
  Befehl ausgelöst hat.
- Die Türsperre wirkt nur gegen `7F` (Jalousie-Bit) und `6Y`; Regeln dürfen deshalb keine
  direkten Ausgangsbefehle (`05`, `9Y`) verwenden.

## Konfiguration der Module

- Ablauf wie `bench/config.py`: Tabelle aus (Byte 3 = 0), geänderte Blöcke schreiben und
  prüfen, Tabelle ein, alles zurücklesen.
- **Nur im Wartungsmodus:** Regeln pausiert, Queue leer, Zeitlimit. Jeder Block schaltet die
  Motorausgänge ab, eine Abendfahrt würde sonst abgebrochen.
- **Journal:** Modul, Schritt, Hash des Abbilds, dauerhaft gespeichert. Nach einem Abbruch
  (Neustart, Strom) steht beim Start fest, welches Modul eine leere Tabelle hat; der Server
  meldet das und setzt fort oder schreibt die Sicherung zurück.
- **Sicherungen:** vor jedem Schreiben das EEPROM des Moduls lesen und mit Zeit ablegen;
  beim ersten Start einmal alle 16. Vergleich ohne Bytes 0..2.
- Auf dem ESP32 nur Abbilder schreiben, die vollständig und geprüft lokal vorliegen.

## Betrieb und Sicherheit

- Linux: eigener Benutzer in `dialout`, systemd mit Härtung und `WatchdogSec`, kein root.
- ESP32: Task-Watchdog nur bei echtem Fortschritt; OTA nur signiert (Secure Boot v2) und mit
  Rollback, standardmäßig aus. Verlorener Schlüssel = Gerät nur noch per Kabel flashbar.
- Warnungen bei: SENDFAIL, gehäuftem CRCERR, Modul `lost`, leerer Tabelle, veralteten
  Wetterdaten, fehlendem Zeitsync, ausgelassener Regel.
- Datenschutz: Anwesenheitsmuster sind personenbezogen; für die private Nutzung greift die
  Haushaltsausnahme (Art. 2 Abs. 2 lit. c DSGVO), sie betrifft aber Mitbewohnende und Gäste.
  Unbegrenzte Aufbewahrung ist entschieden; Ausgleich: keine Cloud, Zugriff beschränkt.
  CRA nur bei Inverkehrbringen relevant; ISO 27001/NIS2/DORA nicht anwendbar.

## Phasen

1. **Kern + Linux-Logger** (ersetzt hcLogger im gleichen Funktionsumfang plus neues Format).
   Tests: aufgezeichnete Byteströme, pty-Tests wie `test_send.py`, Bench mit 2 Modulen.
   FTDI-Latenz messen (Low-Latency-Modus wie in `modetest.py`).
2. **Socket-Protokoll + CLI + Konfig-Engine** (`config.py` wird Client). Bench: Abbruch beim
   Schreiben (Strom ziehen, Prozess beenden), Wiederaufnahme aus dem Journal.
3. **Regeln + Sonnenstand + Eltako-Parser** im Schattenmodus parallel zu `homecontrol.pl`
   („würde senden“), dann Umschalten; hcLogger und Perl-Skript bleiben als Rückfall.
4. **ESP32-Plattformschicht**: UART mit RS485-Richtungsumschaltung, zweiter UART für die
   Wetterstation, SD, SNTP, TCP, Watchdog. Erst am Bench, dann im Haus.

Nicht am Bench prüfbar: Buslast mit 16 Modulen, Leitung im Haus, echte Motoren, Verhalten
der Wetterstation, WLAN im Haus, Langzeitbetrieb.

## Offen

1. **Eltako-Multisensor:** Protokoll und Anschluss (Baudrate, Telegramm). Quelle: Daemon in
   `/root/eltakoMS` auf hal9000 (noch nicht gelesen).
2. **ESP32-Hardware:** Board, RS485-Treiber mit automatischer Richtung oder DE-Pin, SD-Karte.
   **Versorgung:** Die 5 V des Busses liefert ein einzelnes Modul (MC34063, knapp bemessen);
   ein ESP32 mit WLAN zieht Spitzen von etwa 300–500 mA und braucht vermutlich eine eigene
   Versorgung (am Modul nachmessen).
3. **Warnkanal:** E-Mail (hal9000 hat schon einen SMTP-Zugang), Syslog, anderes?
4. **Auswertungen auf dem alten Log:** welche Skripte und Muster es gibt.
5. Lampenbefehle `00 90 03`/`00 80 03`: welche Funktion (Anwesenheitssimulation?) und ob
   sie bleiben sollen.
