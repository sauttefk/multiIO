#!/usr/bin/env python3
"""Bench-Test des Busprotokolls (Parser, Zeit, Timeouts, Konfiguration lesen/schreiben).

Gleicher Aufbau wie modetest.py: Modul A = 0x4f, Modul B = 0x4e, 38400 Baud,
Module frisch eingeschaltet. Die Erwartungen beschreiben das korrigierte
Verhalten; mit der Firmware vor den Korrekturen schlagen einzelne Tests fehl.

Aufruf:  protocoltest.py [--port /dev/ttyUSB0] [--quick]
"""
import argparse
import sys
import time

from modetest import Bus, check_host_temp, strip_status, strip_stream, fr, crc8
import threading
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


def listen(bus, seconds, keep_status=False):
    """Mithoeren; Statusframes landen mit Empfangszeit in bus.status, ausser keep_status."""
    end = time.time() + seconds
    rx, out, pend = b"", b"", b""
    while time.time() < end:
        d = bus.s.read(64)
        rx += d
        if not keep_status and d:
            o, pend = strip_stream(pend + d, bus.status)   # angefangenen Frame zurueckhalten
            out += o
    if keep_status:
        return rx
    return out + strip_status(pend, bus.status)


def raw(bus, data, seconds=0.3, tries=3, crc=True):
    """Frame senden (CRC angehaengt, ausser crc=False: Bytes wie gegeben), Echo abziehen,
    alles Weitere zurueckgeben (ohne Statusframes)."""
    data = fr(data) if crc else bytes(data)
    for i in range(tries):
        bus.quiet()
        bus.s.write(data)
        bus.s.flush()
        rx = listen(bus, seconds)
        if rx[:len(data)] == data:
            return rx[len(data):]
        if i == tries - 1:
            raise RuntimeError("Echo fehlt oder verfaelscht: %s" % rx.hex(" "))
        time.sleep(0.01 + 0.01 * i)


def h(v):
    """Ausgangswert fuer die Meldung; None (keine Antwort) als ----."""
    return "----" if v is None else "%04x" % v


def trace(bus, dev, seconds, step=0.02):
    """Ausgaenge ueber `seconds` abtasten; Folge der verschiedenen Werte."""
    seq, end = [], time.time() + seconds
    while time.time() < end:
        v = bus.outputs(dev)
        if v is not None and (not seq or seq[-1] != v):
            seq.append(v)
        time.sleep(step)
    return seq


def alive(bus, dev):
    return raw(bus, [0x00, 0x04, dev], 0.1) == fr([0x00, 0x03, dev])


def run(bus, c, quick=False):
    c("Ausgangslage: beide antworten, Ausgaenge 0",
      alive(bus, A) and alive(bus, B) and bus.outputs(A) == 0 and bus.outputs(B) == 0)

    # 1. Zeit setzen fuer B: die 5 Zeitbytes duerfen A nicht als Kommando erreichen.
    #    Die Bytes 00 94 4f bedeuten fuer A "Ausgang 4 setzen".
    r0 = raw(bus, [0x00, 0x0A, B], 0.15)
    t_before = int.from_bytes(r0[3:8], "little") if len(r0) == 9 else None
    raw(bus, [0x00, 0x09, B, 0x00, 0x94, A, 0x00, 0x00])
    a = bus.outputs(A)
    c("Zeit setzen fuer 0x4e laesst 0x4f unberuehrt", a == 0, "A=%s" % h(a))
    r = raw(bus, [0x00, 0x0A, B], 0.15)
    tb = int.from_bytes(r[3:8], "little") if len(r) == 9 else None
    ok = (r[:3] == bytes([0x00, 0x0B, B]) and r == fr(r[:8]) and tb is not None and t_before is not None
          and 0 <= tb - t_before < 2000)    # lief normal weiter, kein Sprung
    c("Zeit setzen wird ignoriert (laufende Zeiten bleiben gueltig)", ok, r.hex(" "))
    raw(bus, [0x00, 0x84, A], 0.05)     # aufraeumen, falls Ausgang 4 doch gesetzt wurde

    # 2. Ein einzelnes Fremdbyte ausserhalb eines Frames darf nicht das naechste Byte
    #    als ID des zuletzt gesehenen Kommandos auswerten.
    hits = 0
    for _ in range(5):
        raw(bus, [0x00, 0x04, 0x01], 0.1)  # Poll an nicht vorhandenes Geraet: rxByte1 = 04 bleibt stehen
        hits += raw(bus, [0xAA, A], 0.1, crc=False) != b""
    c("Fremdbyte + ID loest keinen Poll aus (5 Versuche)", hits == 0, "%d Antworten" % hits)

    # 3. Doppeltes Startbyte: 00 00 04 4f muss als Poll erkannt werden.
    r = raw(bus, [0x00, 0x00, 0x04, A], 0.1)
    c("doppeltes Startbyte wird toleriert", r == fr([0x00, 0x03, A]), r.hex(" "))

    # 4. Ein einzelner Antwortkopf ohne Nutzdaten (00 0D xx) darf die Module nur kurz
    #    (Timeout 50 ms) taub machen, nicht bis 18 weitere Bytes kommen.
    raw(bus, [0x00, 0x0D, 0x01], 0.1, crc=False)
    c("Antwortkopf ohne Nutzdaten: Module hoeren nach 100 ms wieder", alive(bus, A) and alive(bus, B))
    #    Ebenso ein abgebrochener Kopf (00 04 ohne ID).
    raw(bus, [0x00, 0x04], 0.1, crc=False)
    c("abgebrochener Kopf wird verworfen", alive(bus, A))

    #    Abgeschnittenes "Ausgaenge schreiben" (00 05 ID lo, hi fehlt) blockiert nichts.
    raw(bus, [0x00, 0x05, B, 0xFF], 0.15, crc=False)
    b = bus.outputs(B)
    c("abgeschnittenes 00 05: 0x4e antwortet, Ausgaenge unveraendert", b == 0, "B=%s" % b)
    #    Gruppenbefehle (0x50-0x5E/0x70-0x7E) sind nicht implementiert und duerfen
    #    nicht wie globale Befehle wirken: 00 72 08 waere sonst "alle Markisen auf".
    raw(bus, [0x00, 0x72, 0x08], 0.3)
    a = bus.outputs(A)
    c("Gruppenbefehl 00 72 08 wirkt nicht global", a == 0, "A=%s" % h(a))
    #    Blinker (0x4f Ausgang 2, Eintrag ...,0x04,0x04): Byte 5 ist die Aus-Zeit,
    #    keine zweite Geraete-ID. Flanke von Geraet 0x04 darf nichts starten.
    raw(bus, [0x00, 0x10, 0x04], 0.05)
    seen = []
    for _ in range(8):                      # ueber 1,2 s abtasten (an/aus je 0,5 s)
        seen.append(bus.outputs(A))
        time.sleep(0.15)
    raw(bus, [0x00, 0x20, 0x04], 0.05)
    raw(bus, [0x00, 0x01, A], 0.05)
    c("Flanke von Fremdgeraet 0x04 startet den Blinker nicht", all(x == 0 for x in seen),
      " ".join("%04x" % x if x is not None else "-" for x in seen))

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
    r = raw(bus, [0x00, 0x0E, B, blk] + list(probe), 0.4)
    c("aktive Tabelle: Schreiben von Block 15 abgelehnt", len(r) == 21 and r[4:20] == old, r.hex(" "))
    act = bytearray(img_b[:16]); act[4] ^= 0xFF
    r = raw(bus, [0x00, 0x0E, B, 0] + list(act), 0.4)
    c("aktive Tabelle: Block 0 mit Byte 3 != 0 abgelehnt", len(r) == 21 and r[4:20] == img_b[:16], r.hex(" "))
    off = bytearray(img_b[:16]); off[3] = 0
    config.write_block(bus, B, 0, off)
    c("Block 0 mit Byte 3 = 0 schaltet die Tabelle ab", config.read_block(bus, B, 0)[3] == 0)
    evil = bytes([0x00, 0x04, A, 0x00, 0x13, A, 0x00, 0x94, A, 0x00, 0x23, A, 0x00, 0x04, A, 0x55])
    r = raw(bus, [0x00, 0x0E, B, blk] + list(evil), 0.4)
    c("Schreibblock: Antwort ist der gespeicherte Block", len(r) == 21 and r[4:20] == evil, r.hex(" "))
    a = bus.outputs(A)
    c("Nutzdaten mit Kommandofolgen loesen bei 0x4f nichts aus", a == 0, "A=%s" % a)
    got = config.read_block(bus, B, blk)
    c("Block 15 zurueckgelesen gleich", got == evil)

    # 7. Falsche CRC: nichts schreiben, Antwort zeigt den alten Inhalt.
    other = bytes(range(16))
    r = raw(bus, list(fr([0x00, 0x0E, B, blk] + list(other))[:-1]) + [crc8(bytes([0x0E, B, blk]) + other) ^ 0xFF],
            0.4, crc=False)
    c("falsche CRC: Block bleibt unveraendert", len(r) == 21 and r[4:20] == evil, r.hex(" "))

    # 8. Abgebrochener Schreibframe: nichts schreiben, danach wieder ansprechbar.
    raw(bus, [0x00, 0x0E, B, blk] + list(other[:7]), 0.15, crc=False)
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

    # 11. Ungueltiger Modus (7) in der Tabelle darf das Modul nicht aufhaengen.
    off = bytearray(img_b[:16]); off[3] = 0
    config.write_block(bus, B, 0, off)
    bad = bytearray(img_b[:16]); bad[3] = 0x07          # erster Eintrag: Modus 7
    config.write_block(bus, B, 0, bad)
    raw(bus, [0x00, 0x13, 0x01], 0.2)                    # Flanke eines fremden Geraets
    c("Modus 7 in der Tabelle: 0x4e antwortet weiter", alive(bus, B))
    c("config.py lehnt ein Abbild mit Modus 7 ab", bool(config.check_table(bytes(bad) + img_b[16:])))
    config.write_image(bus, B, img_b, log=lambda s: None)
    c("Tabelle von 0x4e wiederhergestellt", config.read_all(bus, B) == img_b)

    # 12. Markise ueber Busbefehle (0x4f: Ausgang 14 = Motor, 15 = Richtung auf; T3 = 66 s).
    #     Frueher setzte der Befehl den Zustand nicht: Motor lief bis zum naechsten Tastendruck.
    raw(bus, [0x00, 0x5F, 0x08], 0.3)
    a = bus.outputs(A)
    c("global Markise zu: Motor an, Richtung zu", a == 0x4000, "A=%s" % h(a))
    raw(bus, [0x00, 0x7F, 0x08], 0.02)
    seq = trace(bus, A, 0.6)
    c("Markise auf waehrend zu: Stopp, Pause, Richtung auf, Motor",
      seq == [0x0000, 0x8000, 0xC000], " ".join(h(v) for v in seq))
    t_start = time.time() - 0.35          # Motorstart ca. 0,35 s vor diesem Punkt
    time.sleep(30)
    raw(bus, [0x00, 0x6F, A], 0.3)        # 0x6Y: "auf" fuer Ausgang 15 (gleiche Richtung)
    a = bus.outputs(A)
    c("Einzelbefehl auf, gleiche Richtung: laeuft weiter", a == 0xC000, "A=%s" % h(a))
    if not quick:
        time.sleep(max(0, t_start + 68 - time.time()))
        a = bus.outputs(A)
        c("kein Retrigger: nach T3 (66 s ab Start) Motor aus", a == 0x0000, "A=%s" % h(a))
    raw(bus, [0x00, 0x01, A], 0.1)        # aufraeumen

    #     Jalousie per Busbefehl (Ausgang 8 = Motor, 9 = Richtung ab): ab, dann auf.
    raw(bus, [0x00, 0x7F, 0x02], 0.02)
    seq = trace(bus, A, 0.4)
    c("global Jalousie ab: erst Richtung, dann Motor", seq == [0x0200, 0x0300], " ".join(h(v) for v in seq))
    raw(bus, [0x00, 0x5F, 0x02], 0.02)
    seq = trace(bus, A, 0.6)
    c("global Jalousie auf waehrend ab: Motor aus, Pause, Richtung auf, Motor",
      seq == [0x0200, 0x0000, 0x0100], " ".join(h(v) for v in seq))
    raw(bus, [0x00, 0x01, A], 0.1)
    time.sleep(0.3)
    #     Taste "ab" gehalten, zentral "auf", dann Taste los: der vorgemerkte Befehl
    #     darf durch das Loslassen in der Schutzpause nicht verloren gehen.
    raw(bus, [0x00, 0x18, A], 0.3)        # Eingang 8 (ab) gedrueckt
    raw(bus, [0x00, 0x5F, 0x02], 0.03)    # global Jalousie auf
    raw(bus, [0x00, 0x28, A], 0.02)        # Eingang 8 losgelassen (in der Schutzpause)
    seq = trace(bus, A, 0.7)
    c("Loslassen in der Schutzpause behaelt zentralen Befehl", seq[-1:] == [0x0100],
      " ".join(h(v) for v in seq))
    raw(bus, [0x00, 0x01, 0xFF], 0.1)     # alle aus (auch 0x4e)
    if not quick:
        raw(bus, [0x00, 0x7F, 0x02], 0.4)  # Jalousie ab, voller Lauf (T3 = 66 s)
        t_start = time.time() - 0.3
        time.sleep(30)
        raw(bus, [0x00, 0x7F, 0x02], 0.1)  # gleiche Richtung erneut
        time.sleep(max(0, t_start + 68 - time.time()))
        a = bus.outputs(A)
        c("Jalousie kein Retrigger: nach T3 (66 s ab Start) aus", a == 0x0000, "A=%s" % h(a))
        raw(bus, [0x00, 0x01, A], 0.1)

    # 13a. Reset und Tabellenschreiben: Lichter bleiben, Motoren gehen aus.
    #      0x4f: Eingang 3 -> Toggle Ausgang 5 (Licht); Jalousie Ausgang 8/9.
    raw(bus, [0x00, 0x13, A], 0.05); raw(bus, [0x00, 0x23, A], 0.05)
    raw(bus, [0x00, 0x7F, 0x02], 0.4)     # Jalousie ab: 0x0300
    a = bus.outputs(A)
    c("vor Reset: Licht an, Jalousie faehrt", a == 0x0320, "A=%s" % h(a))
    raw(bus, [0x00, 0x02, A], 0.8)
    a = bus.outputs(A)
    c("nach Reset: Licht wieder an, Motor und Richtung aus", a == 0x0020, "A=%s" % h(a))
    blk0 = config.read_block(bus, A, 0)
    c("gespeicherte Ausgaenge ohne Motorbits", blk0[1:3] == bytes([0x20, 0x00]), blk0[1:3].hex())
    raw(bus, [0x00, 0x7F, 0x02], 0.4)
    img = config.read_all(bus, A)
    mod = bytearray(img); mod[0xF0] ^= 0x01          # Block 15 aendern (ausserhalb der Tabelle)
    config.write_image(bus, A, bytes(mod), log=lambda s: None)
    a = bus.outputs(A)
    c("nach Tabellenschreiben: Licht an, Motor und Richtung aus", a == 0x0020, "A=%s" % h(a))
    config.write_image(bus, A, img, log=lambda s: None)
    raw(bus, [0x00, 0x01, 0xFF], 0.1)
    raw(bus, [0x00, 0x02, A], 0.8)                    # gespeicherte Ausgaenge wieder 0
    c("0x4f wiederhergestellt", config.read_all(bus, A)[3:] == img[3:])

    # 13b. Reset mit eingeschalteten Zeit-Lichtern: volle Zeit ab Reset.
    #      0x4f Eingang 1: Timer Ausgang 1 (20,5 s) + Toggle mit Zeit Ausgang 3 (16,4 s).
    if not quick:
        raw(bus, [0x00, 0x11, A], 0.05); raw(bus, [0x00, 0x21, A], 0.05)
        time.sleep(12)
        raw(bus, [0x00, 0x02, A], 0.5)
        t_reset = time.time()
        a = bus.outputs(A)
        c("Reset nach 12 s: Zeit-Lichter wieder an", a == 0x000A, "A=%s" % h(a))
        time.sleep(max(0, t_reset + 10 - time.time())); a = bus.outputs(A)
        c("10 s nach Reset: beide noch an (alte Zeit waere abgelaufen)", a == 0x000A, "A=%s" % h(a))
        time.sleep(max(0, t_reset + 18.5 - time.time())); a = bus.outputs(A)
        c("18,5 s nach Reset: Toggle mit Zeit (16,4 s) aus", a == 0x0002, "A=%s" % h(a))
        time.sleep(max(0, t_reset + 22.5 - time.time())); a = bus.outputs(A)
        c("22,5 s nach Reset: Timer (20,5 s) aus", a == 0x0000, "A=%s" % h(a))
        raw(bus, [0x00, 0x01, 0xFF], 0.1)
        raw(bus, [0x00, 0x02, A], 0.8)    # gespeicherte Ausgaenge wieder 0

    # 14. Statusframes 00 30 ID inLo inHi outLo outHi crc: bei Aenderung sofort, sonst alle 10 s.
    bus.status.clear()
    raw(bus, [0x00, 0x11, A], 0.3)          # Eingang 1: Zeit-Lichter 0x000A an
    st = [s for s in bus.status if s[1] == A]
    c("Status sofort nach Aenderung (Ausgaenge 000a)", any(s[3] == 0x000A for s in st),
      " ".join("%04x" % s[3] for s in st))
    raw(bus, [0x00, 0x01, 0xFF], 0.3)       # alles aus
    st = [s for s in bus.status if s[1] == A]
    c("Status sofort nach Ausschalten (Ausgaenge 0000)", bool(st) and st[-1][3] == 0, 
      " ".join("%04x" % s[3] for s in st))
    if not quick:
        bus.status.clear()
        listen(bus, 22)
        for dev in (A, B):
            ts = [s[0] for s in bus.status if s[1] == dev]
            d = [b - a for a, b in zip(ts, ts[1:])]
            c("0x%02x: Status alle 10 s (22 s mitgehoert)" % dev,
              len(ts) >= 2 and all(9.4 < x < 10.6 for x in d),
              " ".join("%.2f" % x for x in d) or "%d Frames" % len(ts))
        ta = [s[0] for s in bus.status if s[1] == A]
        tb = [s[0] for s in bus.status if s[1] == B]
        gap = min((abs(a - b) for a in ta for b in tb), default=None)
        c("Status von 0x4f und 0x4e zeitversetzt", gap is not None and gap > 0.05,
          "kleinster Abstand %s s" % ("%.3f" % gap if gap is not None else "-"))

        # Carrier Sense: solange der Bus belegt ist (11 s Dauerstrom 0xFF), sendet kein Modul;
        # danach holen beide den faelligen Status nach.
        bus.quiet()
        jam = bytes([0xFF]) * int(38400 / 10 * 11)
        bus.status.clear()
        wr = threading.Thread(target=lambda: (bus.s.write(jam), bus.s.flush()))
        wr.start()                          # schreiben blockiert: parallel lesen
        rx = b""
        end = time.time() + 12.5
        while time.time() < end and len(rx) < len(jam):
            rx += bus.s.read(4096)
        wr.join()
        t_end = time.time()
        rx, extra = rx[:len(jam)], rx[len(jam):]   # danach Gelesenes gehoert zum Nachher
        bad = [i for i, x in enumerate(rx) if x != 0xFF]
        info = "%d von %d Byte, %d abweichend" % (len(rx), len(jam), len(bad))
        if bad:                             # Diagnose: wo und was kam dazwischen
            i = bad[0]
            info += "; ab Byte %d (%.2f s): %s" % (i, i * 10 / 38400, rx[max(0, i - 2):i + 10].hex(" "))
        c("Bus belegt: kein Modul sendet dazwischen (Echo unveraendert)", rx == jam, info)
        after = extra + listen(bus, 0.5, keep_status=True)
        strip_status(after, bus.status)
        late = sorted(set(s[1] for s in bus.status))
        c("nach Belegung: beide senden ihren Status nach", late == sorted((A, B)),
          " ".join("%02x@%.0fms" % (s[1], (s[0] - t_end) * 1000) for s in bus.status))

    # 15. Tuersperre (0x4f: Jalousie 8/9, Tuer = Eingang 7 von 0x4d, nur vom Host gespielt;
    #     wie im Haus: Eingang aktiv = Tuer zu, also negative Flanke = Tuer auf).
    D, MOT = 0x4D, 0x0300
    def door_reset():
        raw(bus, [0x00, 0x02, A], 0.8)    # Jalousie anhalten; Tuerzustand gilt dann als zu
    def blind():
        return (bus.outputs(A) or 0) & MOT
    door_reset()
    raw(bus, [0x00, 0x27, D], 0.1)        # Flanke: Tuer auf
    raw(bus, [0x00, 0x7F, 0x02], 0.5)
    c("Tuer offen (Flanke): global ab ignoriert", blind() == 0, h(blind()))
    raw(bus, [0x00, 0x68, A], 0.5)
    c("Tuer offen: einzeln ab (00 68 4f) ignoriert", blind() == 0, h(blind()))
    raw(bus, [0x00, 0x18, A], 0.5)        # Taster ab (Eingang 8 von 0x4f)
    a = blind()
    raw(bus, [0x00, 0x28, A], 0.1)
    c("Tuer offen: Taster faehrt trotzdem", a == MOT, h(a))
    door_reset()
    raw(bus, [0x00, 0x27, D], 0.1)
    raw(bus, [0x00, 0x5F, 0x02], 0.5)
    a = blind()
    c("Tuer offen: global auf faehrt", a == 0x0100, h(a))
    #     Zentraltaster (Eintrag mit Byte 5 = 0xc1: Eingang c auf / d ab von 0x4d)
    door_reset()
    raw(bus, [0x00, 0x27, D], 0.1)
    raw(bus, [0x00, 0x1D, D], 0.5)        # Zentraltaster ab gedrueckt
    a = blind()
    raw(bus, [0x00, 0x2D, D], 0.1)
    c("Tuer offen: Zentraltaster ab ignoriert", a == 0, h(a))
    raw(bus, [0x00, 0x1D, 0x4C], 0.5)     # zweiter Zentraltaster (0x4c) ab
    a = blind()
    raw(bus, [0x00, 0x2D, 0x4C], 0.1)
    c("Tuer offen: zweiter Zentraltaster ab ignoriert", a == 0, h(a))
    door_reset()
    raw(bus, [0x00, 0x21, 0x4C], 0.1)     # Eingang 1 von 0x4c passt auf High-Nibble/Byte 6 des
    raw(bus, [0x00, 0x7F, 0x02], 0.5)     # Sperreintrags: darf nicht als Tuerflanke zaehlen
    a = blind()
    c("Flanke des zweiten Zentraltaster-Moduls ist keine Tuerflanke", a == MOT, h(a))
    door_reset()
    raw(bus, [0x00, 0x27, D], 0.1)        # Tuer wieder auf
    raw(bus, [0x00, 0x1C, D], 0.5)        # Zentraltaster auf gedrueckt
    a = blind()
    raw(bus, [0x00, 0x2C, D], 0.1)
    c("Tuer offen: Zentraltaster auf faehrt", a == 0x0100, h(a))
    door_reset()
    raw(bus, [0x00, 0x1D, D], 0.5)        # Tuer zu (nach Reset): Zentraltaster ab
    a = blind()
    raw(bus, [0x00, 0x2D, D], 0.1)
    c("Tuer zu: Zentraltaster ab faehrt", a == MOT, h(a))
    door_reset()
    raw(bus, [0x00, 0x27, D], 0.1)
    raw(bus, [0x00, 0x17, D], 0.1)        # Flanke: Tuer zu
    raw(bus, [0x00, 0x7F, 0x02], 0.5)
    a = blind()
    c("Tuer zu (Flanke): global ab faehrt", a == MOT, h(a))
    door_reset()
    raw(bus, [0x00, 0x30, D, 0x00, 0x00, 0x00, 0x00], 0.1)   # Status: Eingang 7 inaktiv = auf
    raw(bus, [0x00, 0x7F, 0x02], 0.5)
    c("Tuer offen (Statusframe): global ab ignoriert", blind() == 0, h(blind()))
    raw(bus, [0x00, 0x30, D, 0x80, 0x00, 0x00, 0x00], 0.1)   # Status: Eingang 7 aktiv = zu
    raw(bus, [0x00, 0x7F, 0x02], 0.5)
    a = blind()
    c("Tuer zu (Statusframe): global ab faehrt", a == MOT, h(a))
    door_reset()
    raw(bus, [0x00, 0x01, 0xFF], 0.1)
    raw(bus, [0x00, 0x02, A], 0.8)        # gespeicherte Ausgaenge wieder 0

    # 16. CRC: ein Frame mit falscher oder fehlender CRC bewirkt nichts; der naechste
    #     gueltige Frame wird trotzdem angenommen.
    def bad(data):
        f = fr(data)
        return list(f[:-1]) + [f[-1] ^ 0x5A]
    raw(bus, bad([0x00, 0x7F, 0x02]), 0.5, crc=False)
    c("CRC falsch: global ab bewirkt nichts", blind() == 0, h(blind()))
    raw(bus, [0x00, 0x7F, 0x02, 0x00, 0x7F, 0x02], 0.5, crc=False)   # wie cron heute
    c("altes Format 00 7F 02 00 7F 02 bewirkt nichts", blind() == 0, h(blind()))
    raw(bus, bad([0x00, 0x18, A]), 0.5, crc=False)                     # Taster ab, CRC falsch
    a = blind()
    raw(bus, [0x00, 0x28, A], 0.1)
    c("CRC falsch: Flanke bewirkt nichts", a == 0, h(a))
    raw(bus, bad([0x00, 0x05, A, 0xFF, 0x00]), 0.3, crc=False)
    a = bus.outputs(A)
    c("CRC falsch: Ausgaenge schreiben bewirkt nichts", a == 0, "A=%s" % h(a))
    raw(bus, bad([0x00, 0x30, D, 0x00, 0x00, 0x00, 0x00]), 0.1, crc=False)   # "Tuer auf", CRC falsch
    raw(bus, [0x00, 0x7F, 0x02], 0.5)
    a = blind()
    c("CRC falsch: Statusframe aendert Tuerzustand nicht (ab faehrt)", a == MOT, h(a))
    door_reset()
    r = raw(bus, bad([0x00, 0x04, A]) + list(fr([0x00, 0x04, A])), 0.15, crc=False)
    c("gueltiger Frame direkt nach falschem wird angenommen", r == fr([0x00, 0x03, A]), r.hex(" "))
    r = raw(bus, [0x00, 0x04, A], 0.15, crc=False)
    c("Frame ohne CRC (Timeout): keine Antwort", r == b"", r.hex(" "))
    c("danach antworten beide", alive(bus, A) and alive(bus, B))
    #     Gegenprobe mit gueltiger CRC: Ausgaenge schreiben wirkt, Leseantworten tragen CRC.
    raw(bus, [0x00, 0x05, A, 0x20, 0x00], 0.1)
    a = bus.outputs(A)
    c("CRC richtig: Ausgaenge schreiben wirkt (0020)", a == 0x0020, "A=%s" % h(a))
    ok = True
    info = []
    for cmd, exp in ((0x06, None), (0xA5, b"\xff\xff"), (0xA4, b"\x00\x00"), (0xB0, None)):
        r = raw(bus, [0x00, cmd, A], 0.15)
        good = len(r) == 6 and r == fr(r[:5]) and r[:3] == bytes([0x00, 0x08, A])
        if exp is not None:
            good = good and r[3:5] == exp
        ok &= good
        info.append(r.hex(" "))
    c("Antworten auf 06, A5, A4, B0 mit gueltiger CRC", ok, " | ".join(info))
    raw(bus, [0x00, 0x01, 0xFF], 0.1)
    raw(bus, [0x00, 0x02, A], 0.8)

    # 13. Reset per Bus (00 02 ID) startet ueber den Reset-Vektor neu.
    raw(bus, [0x00, 0x02, B], 0.5)
    c("Reset von 0x4e: antwortet danach wieder", alive(bus, B))
    return img_b, img_a


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", default="/dev/ttyUSB0")
    ap.add_argument("--quick", action="store_true", help="ohne 66-s-Wartezeit bei der Markise")
    ap.add_argument("--dump", help="EEPROM-Abbilder (0x4e, 0x4f) als Hexstring in diese Datei schreiben")
    args = ap.parse_args()
    temp = check_host_temp(70)
    if temp is not None:
        print("Host-CPU %.0f C" % temp)
    bus, c = Bus(args.port), Check()
    try:
        r, r2 = run(bus, c, args.quick)
        if args.dump:
            with open(args.dump, "w") as fh:
                fh.write(r.hex() + "\n" + r2.hex() + "\n")
    finally:
        print("ERGEBNIS: %d Pruefungen, %s" % (c.n, "alle bestanden" if not c.fails else "%d fehlgeschlagen" % c.fails))
    sys.exit(1 if c.fails else 0)


if __name__ == "__main__":
    main()
