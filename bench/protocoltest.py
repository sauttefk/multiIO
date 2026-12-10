#!/usr/bin/env python3
"""Bench-Test des Busprotokolls (Parser, Zeit, Konfigurations-Dump).

Gleicher Aufbau wie modetest.py: Modul A = 0x4f, Modul B = 0x4e, 38400 Baud,
Module frisch eingeschaltet. Die Erwartungen beschreiben das korrigierte
Verhalten; mit der Firmware vor den Korrekturen schlagen einzelne Tests fehl.

Aufruf:  protocoltest.py [--port /dev/ttyUSB0]
"""
import argparse
import sys
import time

from modetest import Bus, check_host_temp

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

    # 4. Konfigurations-Dump von B: 3 + 255 Byte; A und B werten ihn nicht als Kommandos aus.
    r = raw(bus, [0x00, 0x0C, B], 1.0)   # Dump dauert ca. 0,5 s (1 Byte je Hauptschleife)
    c("Dump von 0x4e vollstaendig (258 Byte)", len(r) == 258 and r[:3] == bytes([0x00, 0x0D, B]), "%d Byte" % len(r))
    c("danach antworten beide", alive(bus, A) and alive(bus, B))
    a, b = bus.outputs(A), bus.outputs(B)
    c("danach Ausgaenge unveraendert", a == 0 and b == 0, "A=%s B=%s" % (a, b))
    r2 = raw(bus, [0x00, 0x0C, A], 1.0)
    c("Dump von 0x4f vollstaendig (258 Byte)", len(r2) == 258 and r2[:3] == bytes([0x00, 0x0D, A]), "%d Byte" % len(r2))
    c("danach antworten beide", alive(bus, A) and alive(bus, B))
    a, b = bus.outputs(A), bus.outputs(B)
    c("danach Ausgaenge unveraendert", a == 0 and b == 0, "A=%s B=%s" % (a, b))
    return r, r2


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", default="/dev/ttyUSB0")
    ap.add_argument("--dump", help="Dumps als Hexstring in diese Datei schreiben")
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
