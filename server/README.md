# mioserver – Phase 1: Kern und Linux-Logger

Plan: `../docs/server-plan.md`. Phase 1 ersetzt `tools/hcLogger` im gleichen Umfang
(mitschreiben, Frames aus einer FIFO senden) mit neuem Logformat. Nur für die Firmware mit
CRC in jedem Frame.

## Aufbau

- `core/mio.[ch]` – portabler Kern, C99, nur libc, keine Allokation, keine Threads, keine
  eigene Uhr. Die Plattform gibt Bytes und monotone Zeit hinein (`mio_rx`, `mio_tick`,
  `mio_next_due`) und bekommt Sendebytes und Logzeilen über zwei Callbacks zurück.
  Speicher: ein `mio_core` von etwa 8 KB, statisch.
- `posix/mioserver.c` – Linux/POSIX: termios 38400 8N1, FTDI-Low-Latency (1 ms statt
  16 ms), `select()`, UUCP-Lock, Tagesdateien, FIFO.
- `tests/test_core.c` – Kern mit simulierter Zeit (mit Address-/UB-Sanitizer).
- `tests/test_pty.py` – Ende zu Ende über ein Pseudo-Terminal und eine Aufzeichnung.

```sh
make            # build/mioserver, build/test_core
make test
```

## Aufruf

```sh
mioserver -f /dev/ttyHomecontrol -d /var/log/multiio -q /run/mioserver.fifo
echo "00 7F 02" > /run/mioserver.fifo      # CRC hängt der Server an
```

`-f` mit einer Datei liest einen aufgezeichneten Bytestrom (Tests). `-o` gibt die Zeilen
zusätzlich auf stdout aus. `-L` setzt das Verzeichnis der Lockdatei (Standard `/var/lock`).
Die FIFO muss dem Dienstbenutzer gehören und Modus 0600 haben, sonst bricht der Start ab.

## Senden

Wie `hcLogger -q`: ein Frame nach dem anderen, erst nach 20 ms Ruhe, nie zwischen 50 und
60 ms Ruhe (dort verwerfen die Module unvollständige Frames bzw. hören auf, Nutzdaten zu
überspringen). Das Frame muss binnen 150 ms unverändert als Echo zurückkommen, sonst nach
10–50 ms Zufallspause erneut, höchstens 5-mal. Warteschlange 128 Frames.

## Logformat

`bus-YYYY-MM-DD.log` je UTC-Tag, ohne Löschfrist. Eine Zeile pro Ereignis, UTC mit ms,
Rohbytes immer dabei, danach `key=value`:

```
2026-12-14T15:43:53.123Z rx 00170701 edge d=07 i=7 e=pos
2026-12-14T15:44:00.010Z rx 0030070f00000178 status d=07 in=000f out=0100 first=1
2026-12-14T15:44:12.480Z rx 0030070b00000176 status d=07 in=000b out=0100 din=0004 dout=0000
2026-12-14T16:30:00.002Z tx 007f0212 ok try=1 src=fifo
2026-12-14T16:30:00.050Z rx 00300b0102030468 crcerr c=30 d=0b
2026-12-14T16:31:10.000Z ev lost d=0b age=30.0s
2026-12-14T16:31:15.000Z ev back d=0b
2026-12-14T17:00:00.000Z snap d=07 in=000b out=0100 age=4.2s
```

| Ereignis | Bedeutung |
|---|---|
| `rx … edge d= i= e=pos/neg` | Flanke an Eingang `i` von Modul `d` |
| `rx … status …` | nur bei Änderung (`din`/`dout` = geänderte Bits) oder erstmals (`first=1`) |
| `rx … out_write / io / time_set / time / ee_get / ee_blk / ee_set` | Frames mit Nutzdaten |
| `rx … cmd c= d=` | alle übrigen Kommandos (z. B. `7f`, `6Y`) |
| `rx … crcerr` | CRC falsch, nicht ausgewertet |
| `tx … ok try=n src=` / `tx … fail tries=5` | eigenes Frame mit Echo bestätigt / aufgegeben |
| `ev lost` / `ev back` | Modul 30 s ohne Status / wieder da |
| `snap` | stündlich alle bekannten Module |
| `ev incomplete`, `ev senderr`, `ev start`, `ev stop` | Diagnose |

Ohne gestellte Uhr (Jahr < 2025) steht `unsync up=<ms>` statt der Zeit, Datei
`bus-unsync.log`. Namen stehen bewusst nicht im Log.

## Stand

- 2026-12-14 geprüft, nur auf macOS: Kerntests mit simulierter Zeit (ASan/UBSan, auch
  Zählerüberlauf nach 49,7 Tagen), Ende-zu-Ende über ein Pseudo-Terminal (Senden, Echo,
  Wiederholung, Lock, abgezogener Adapter, Aufzeichnung). Ohne Warnungen mit clang 21 und
  GCC 16; der Kern baut freistehend mit `arm-none-eabi-gcc` (3,8 KB Code).
- **Nicht geprüft:** Übersetzung unter Linux (der `__linux__`-Teil mit Low-Latency-Modus
  wurde nie kompiliert), echtes FTDI-Echo, Zeitverhalten gegenüber den Modulen. Bench und
  hal9000 waren aus dem Netz des Entwicklungsrechners nicht erreichbar.
- Nicht im Haus eingesetzt: Dort läuft noch Firmware ohne CRC und `hcLogger`.

## Hinweise für den Betrieb

- Nach dem Start wird wie nach Busverkehr erst 20 ms Ruhe abgewartet.
- Adapter weg (EOF/EIO): Zeile `ev busgone`, Ende mit Status 1; systemd startet neu.
- Logverzeichnis nicht beschreibbar: einmalige Meldung auf stderr, bis es wieder geht.
- `/var/lock` braucht meist root oder die Gruppe `lock`; für einen Dienstbenutzer ohne
  root `-L /run/mioserver` (z. B. `RuntimeDirectory=` in der systemd-Unit) verwenden.
