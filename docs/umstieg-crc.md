# Umstieg im Haus auf die CRC-Firmware

Alle Module des Busses, der Logger und `homecontrol.pl` sprechen danach das Format mit
CRC. Alte und neue Firmware verstehen sich nicht: alles in **einer Sitzung**.

## Ausgangslage (Schaltplan `pcb/multiout4.pdf`, Angaben vom 2026-12-13)

- Ein Bus, 16 Module `0x01`–`0x10`.
- Die 5-V-Logik aller Module hängt über den Busstecker X6 (Pins 5/6, Jumper JP1) an einem
  Modul, das die 5 V erzeugt. Die Busversorgung lässt sich zentral abschalten.
- ICSP-Stecker SV1 ist im eingebauten Zustand erreichbar; Belegung 1 VPP, 2 VCC, 3 GND,
  4 PGD, 5 PGC wie am PICkit.
- Konfigurationswort `0x13C4`: MCLR aus, interner Oszillator. Programmieren geht nur mit
  „VPP zuerst“ (`-X`), und dafür muss der PICkit die 5 V des Moduls selbst schalten (`-T`).
  Fremdversorgt (`-W`) liest er die ID `0000` (Bench). Ausleseschutz aus: die alte
  Firmware lässt sich vorher sichern.
- Deshalb: **Busversorgung aus und X6 am gerade geflashten Modul abziehen.** Steckt X6, würde
  der PICkit über den Bus alle 16 Module speisen; das schafft er nicht.

## Vorher (ohne Eile, alte Firmware läuft weiter)

- [ ] Logger mit Sendeweg (`-q`) und `homecontrol-fifo.patch` eingespielt und einige Tage
      ohne `SENDFAIL` gelaufen (siehe `tools/hcLogger/README.md`).
- [ ] `pk2cmd` am Mac mit einem PICkit getestet (`pk2cmd -PPIC16F946 -X -T -I` am Bench-Modul).
- [ ] Am Bench geprüft, dass `-GF` Programm, EEPROM und Konfiguration sichert und sich die
      Sicherung mit `-M -F … -Y` zurückschreiben lässt.
- [ ] `make all-devices` auf dem Stand, der ins Haus geht; Commit notieren: `________`.
- [ ] `shasum hexfiles/*.hex > hexfiles/SHA1SUMS` und die Dateien auf den Mac kopieren.
- [ ] Logger mit CRC auf hal9000 vorbereitet, nicht installiert:
      `gcc -O2 -Wall -DHAVE_TERMIOS -DPROTO_CRC -o hcLogger.crc hcLogger.c`.
- [ ] Zeitpunkt tagsüber, nicht um 16:30, 21:38 oder 00:19 (Cron).

## Umstieg

1. [ ] `systemctl stop hcLogger` auf hal9000 (kein Sendeversuch während der Arbeit).
2. [ ] Busversorgung zentral abschalten.
3. [ ] Je Modul (Reihenfolge egal):
       - X6 abziehen, PICkit an SV1;
       - alte Firmware sichern: `pk2cmd -PPIC16F946 -X -T -GF alt-0xYY.hex`
         (Programm, EEPROM, Konfiguration);
       - neue schreiben und prüfen: `pk2cmd -PPIC16F946 -X -T -M -F multiIO.device0xYY.hex -Y`;
       - PICkit ab, X6 wieder stecken, abhaken.

| ID   | gesichert | geschrieben + geprüft | X6 wieder gesteckt |
|------|-----------|-----------------------|--------------------|
| 0x01 | [ ] | [ ] | [ ] |
| 0x02 | [ ] | [ ] | [ ] |
| 0x03 | [ ] | [ ] | [ ] |
| 0x04 | [ ] | [ ] | [ ] |
| 0x05 | [ ] | [ ] | [ ] |
| 0x06 | [ ] | [ ] | [ ] |
| 0x07 | [ ] | [ ] | [ ] |
| 0x08 | [ ] | [ ] | [ ] |
| 0x09 | [ ] | [ ] | [ ] |
| 0x0a | [ ] | [ ] | [ ] |
| 0x0b | [ ] | [ ] | [ ] |
| 0x0c | [ ] | [ ] | [ ] |
| 0x0d | [ ] | [ ] | [ ] |
| 0x0e | [ ] | [ ] | [ ] |
| 0x0f | [ ] | [ ] | [ ] |
| 0x10 | [ ] | [ ] | [ ] |

4. [ ] Busversorgung einschalten.
5. [ ] Logger mit CRC einsetzen: `cp hcLogger.crc /usr/local/sbin/hcLogger`,
       `systemctl start hcLogger`.

## Prüfen

- [ ] Innerhalb von 20 s je Modul eine Zeile `STATUS Dxx` im Log, für alle 16.
- [ ] Keine `CRCERR`-Zeilen (einzelne bei Störungen sind möglich, gehäuft nicht).
- [ ] Je Raum einen Taster: Licht schaltet, Flanke im Log.
- [ ] `/root/homecontrol.pl 3`, dann `2`: Lampe an und aus, kein `SENDFAIL`.
- [ ] Türsperre: Tür Essen West offen, `homecontrol.pl 11` würde J Essen NW nicht senken
      (nur prüfen, wenn es passt: Modus 11 fährt alle Jalousien ab).

## Zurück

1. Busversorgung aus; je Modul X6 ab und `pk2cmd -PPIC16F946 -X -T -M -F alt-0xYY.hex -Y`.
2. Den vor dem Umstieg installierten Logger V1 mit `-q` (ohne CRC) zurück nach
   `/usr/local/sbin/hcLogger`, Dienst neu starten.
3. `homecontrol.pl` mit FIFO kann bleiben: der Logger V1 mit `-q` sendet ohne CRC.
