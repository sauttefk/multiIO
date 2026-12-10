#!/usr/bin/env python3
"""Bench-Test des Busprotokolls (Parser, Zeit, Timeouts, Konfiguration lesen/schreiben).

Gleicher Aufbau wie modetest.py: Modul A = 0x4f, Modul B = 0x4e, 38400 Baud,
Module frisch eingeschaltet. Die Erwartungen beschreiben das korrigierte
Verhalten; mit der Firmware vor den Korrekturen schlagen einzelne Tests fehl.

Aufruf:  protocoltest.py [--port /dev/ttyUSB0]
"""
import argparse
import sys
import time

from modetest import Bus, check_host_temp
import config

A, B = 0x4F, 0x4E


class Check:
    def __init__(self):
        self.n = 0
        self.fails = 0

    def __call__(self, label, ok, detail=""):
        check_host_temp()
        self.n += 1
        self.fails += not ok
        print("%-62s %s%s" % (label, "ok" if ok else "FEHLER", ("  " + detail) if detail else ""), flush=True)


def listen(bus, seconds):
    end = time.time() + seconds
    rx = b""
    while time.time() < end:
        rx += bus.s.read(64)
    return rx


def raw(bus, data, seconds=0.3):
    """Bytes senden, Echo abziehen, alles Weitere zurueckgeben."""
    data = bytes(data)
    bus.s.reset_input_buffer()
    bus.s.write(data)
    bus.s.flush()
    rx = listen(bus, seconds)
    if rx[:len(data)] != data:
        raise RuntimeError("Echo fehlt oder verfaelscht: %s" % rx.hex(" "))
    return rx[len(data):]


def alive(bus, dev):
    return raw(bus, [0x00, 0x04, dev], 0.1) == bytes([0x00, 0x03, dev])


def run(bus, c):
    c("Ausgangslage: beide antworten, Ausgaenge 0",
      alive(bus, A) and alive(bus, B) and bus.outputs(A) == 0 and bus.outputs(B) == 0)

    # 1. Zeit setzen fuer B: die 5 Zeitbytes duerfen A nicht als Kommando erreichen.
    #    Die Bytes 00 94 4f bedeuten fuer A "Ausgang 4 setzen".
    raw(bus, [0x00, 0x09, B, 0x00, 0x94, A, 0x00, 0x00])
    a = bus.outputs(A)
    c("Zeit setzen fuer 0x4e laesst 0x4f unberuehrt", a == 0, "A=%s" % (a if a is None else "%04x" % a))
    r = raw(bus, [0x00, 0x0A, B], 0.15)
    ok = len(r) == 8 and r[:3] == bytes([0x00, 0x0B, B]) and r[5:8] == bytes([A, 0x00, 0x00])
    c("0x4e hat die gesetzte Zeit uebernommen", ok, r.hex(" "))
    raw(bus, [0x00, 0x84, A], 0.05)     # aufraeumen, falls Ausgang 4 doch gesetzt wurde

    # 2. Ein einzelnes Fremdbyte ausserhalb eines Frames darf nicht das naechste Byte
    #    als ID des zuletzt gesehenen Kommandos auswerten.
    hits = 0
    for _ in range(5):
        raw(bus, [0x00, 0x04, 0x01], 0.1)  # Poll an nicht vorhandenes Geraet: rxByte1 = 04 bleibt stehen
        hits += raw(bus, [0xAA, A], 0.1) != b""
    c("Fremdbyte + ID loest keinen Poll aus (5 Versuche)", hits == 0, "%d Antworten" % hits)

    # 3. Doppeltes Startbyte: 00 00 04 4f muss als Poll erkannt werden.
    r = raw(bus, [0x00, 0x00, 0x04, A], 0.1)
    c("doppeltes Startbyte wird toleriert", r == bytes([0x00, 0x03, A]), r.hex(" "))

    # 4. Ein einzelner Antwortkopf ohne Nutzdaten (00 0D xx) darf die Module nur kurz
    #    (Timeout 50 ms) taub machen, nicht bis 18 weitere Bytes kommen.
    raw(bus, [0x00, 0x0D, 0x01], 0.1)
    c("Antwortkopf ohne Nutzdaten: Module hoeren nach 100 ms wieder", alive(bus, A) and alive(bus, B))
    #    Ebenso ein abgebrochener Kopf (00 04 ohne ID).
    raw(bus, [0x00, 0x04], 0.1)
    c("abgebrochener Kopf wird verworfen", alive(bus, A))

    # 5. Konfiguration blockweise lesen: CRC stimmt, Bytes 0..2 = ID und Ausgaenge.
    img_b = config.read_all(bus, B)
    img_a = config.read_all(bus, A)
    c("0x4e komplett gelesen (16 Bloecke mit CRC)", img_b[0] == B)
    c("0x4f komplett gelesen (16 Bloecke mit CRC)", img_a[0] == A)
    c("danach antworten beide, Ausgaenge 0", alive(bus, A) and alive(bus, B)
      and bus.outputs(A) == 0 and bus.outputs(B) == 0)

    # 6. Schreiben in einen freien Block (15) von B, mit Nutzdaten, die Kommandos enthalten:
    #    00 04 4f (Poll A), 00 13 4f (Flanke Eingang 3 von A -> A schaltet Ausgang 5),
    #    00 94 4f (A Ausgang 4 setzen). A darf nichts davon ausfuehren.
    blk = 15
    old = img_b[blk * 16:blk * 16 + 16]
    probe = bytes([0x5A] * 16)
    r = raw(bus, [0x00, 0x0E, B, blk] + list(probe) + [config.crc8(bytes([B, blk]) + probe)], 0.4)
    c("aktive Tabelle: Schreiben von Block 15 abgelehnt", len(r) == 21 and r[4:20] == old, r.hex(" "))
    act = bytearray(img_b[:16]); act[4] ^= 0xFF
    r = raw(bus, [0x00, 0x0E, B, 0] + list(act) + [config.crc8(bytes([B, 0]) + act)], 0.4)
    c("aktive Tabelle: Block 0 mit Byte 3 != 0 abgelehnt", len(r) == 21 and r[4:20] == img_b[:16], r.hex(" "))
    off = bytearray(img_b[:16]); off[3] = 0
    config.write_block(bus, B, 0, off)
    c("Block 0 mit Byte 3 = 0 schaltet die Tabelle ab", config.read_block(bus, B, 0)[3] == 0)
    evil = bytes([0x00, 0x04, A, 0x00, 0x13, A, 0x00, 0x94, A, 0x00, 0x23, A, 0x00, 0x04, A, 0x55])
    r = raw(bus, [0x00, 0x0E, B, blk] + list(evil) + [config.crc8(bytes([B, blk]) + evil)], 0.4)
    c("Schreibblock: Antwort ist der gespeicherte Block", len(r) == 21 and r[4:20] == evil, r.hex(" "))
    a = bus.outputs(A)
    c("Nutzdaten mit Kommandofolgen loesen bei 0x4f nichts aus", a == 0, "A=%s" % a)
    got = config.read_block(bus, B, blk)
    c("Block 15 zurueckgelesen gleich", got == evil)

    # 7. Falsche CRC: nichts schreiben, Antwort zeigt den alten Inhalt.
    other = bytes(range(16))
    r = raw(bus, [0x00, 0x0E, B, blk] + list(other) + [config.crc8(bytes([B, blk]) + other) ^ 0xFF], 0.4)
    c("falsche CRC: Block bleibt unveraendert", len(r) == 21 and r[4:20] == evil, r.hex(" "))

    # 8. Abgebrochener Schreibframe: nichts schreiben, danach wieder ansprechbar.
    raw(bus, [0x00, 0x0E, B, blk] + list(other[:7]), 0.15)
    c("abgebrochener Schreibframe: beide antworten", alive(bus, A) and alive(bus, B))
    c("abgebrochener Schreibframe: Block unveraendert", config.read_block(bus, B, blk) == evil)

    # 9. Block 0: Bytes 0..2 (ID, Ausgaenge) sind geschuetzt.
    blk0 = bytearray(off)
    blk0[0], blk0[1], blk0[2] = 0x01, 0xFF, 0xFF
    got = config.write_block(bus, B, 0, blk0)
    c("Geraete-ID und gesicherte Ausgaenge nicht ueberschreibbar", got[:3] == img_b[:3], got[:3].hex())
    c("0x4e antwortet weiter unter 0x4e", alive(bus, B))

    # 10. Ganzes Abbild ueber config.write_image zuruecksetzen.
    config.write_image(bus, B, img_b, log=lambda s: None)
    c("Ausgangszustand von 0x4e wiederhergestellt", config.read_all(bus, B) == img_b)
    a, b = bus.outputs(A), bus.outputs(B)
    c("danach Ausgaenge 0", a == 0 and b == 0, "A=%s B=%s" % (a, b))
    return img_b, img_a


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", default="/dev/ttyUSB0")
    ap.add_argument("--dump", help="EEPROM-Abbilder (0x4e, 0x4f) als Hexstring in diese Datei schreiben")
    args = ap.parse_args()
    temp = check_host_temp(70)
    if temp is not None:
        print("Host-CPU %.0f C" % temp)
    bus, c = Bus(args.port), Check()
    try:
        r, r2 = run(bus, c)
        if args.dump:
            with open(args.dump, "w") as fh:
                fh.write(r.hex() + "\n" + r2.hex() + "\n")
    finally:
        print("ERGEBNIS: %d Pruefungen, %s" % (c.n, "alle bestanden" if not c.fails else "%d fehlgeschlagen" % c.fails))
    sys.exit(1 if c.fails else 0)


if __name__ == "__main__":
    main()
