#!/usr/bin/env python3
"""Bench-Test der Aktionstabellen 0x4f/0x4e über den RS485-Bus.

Aufbau: zwei multiIO-Module am Bus, Modul A mit Tabelle 0x4f, Modul B mit 0x4e,
beide 38400 Baud. Der Host sendet Flanken-Nachrichten (00 1Y 4f / 00 2Y 4f) im
Namen von 0x4f, als wären die Eingänge von Modul A betätigt worden, und liest
danach die Ausgangsregister beider Module (00 07 ID -> 00 08 ID lo hi).

Geprüft wird nur die Registerebene: Die Ausgangstreiber und der Eingangspfad
(Optokoppler, eigene Flanken-Nachricht, Echo) werden nicht berührt.

Erwartungswerte sind aus src/functions.asm und der Tabelle in src/parameter.asm
abgeleitet. Zeitbasis: 1-ms-Tick, Verzögerung = Wert << (Vorteiler + 4).
Die Module müssen frisch eingeschaltet sein (alle Ausgänge 0).

Aufruf:  modetest.py [--port /dev/ttyUSB0] [--quick]
  --quick  überspringt die Langzeitprüfung (T3 = 66 s bei Jalousie/Fenster/Markise)
"""
import argparse
import sys
import time

import serial

DEV_A, DEV_B = 0x4F, 0x4E
THERMAL = "/sys/class/thermal/thermal_zone0/temp"
TEMP_ABORT_C = 80       # Test abbrechen, wenn der Host während des Laufs so heiß wird


def host_temp():
    """CPU-Temperatur des Hosts in Grad C, oder None außerhalb von Linux."""
    try:
        with open(THERMAL) as fh:
            return int(fh.read()) / 1000.0
    except OSError:
        return None


def check_host_temp(limit=TEMP_ABORT_C):
    t = host_temp()
    if t is not None and t >= limit:
        raise SystemExit("Abbruch: Host-CPU %.0f C >= %d C" % (t, limit))
    return t


STATUS_IDS = (DEV_A, DEV_B)   # Module, deren Statusframes (00 30 ID in in out out crc) gefiltert werden
STATUS_LEN = 8


def crc8(data, c=0):
    """CRC8 Dallas/Maxim (Polynom 0x31, reflektiert), Startwert 0."""
    for b in data:
        c ^= b
        for _ in range(8):
            c = (c >> 1) ^ 0x8C if c & 1 else c >> 1
    return c


def fr(data):
    """Frame mit CRC: 00 CMD ... crc, crc über alle Bytes ab CMD (führende 00 nicht)."""
    data = bytes(data)
    i = 0
    while i < len(data) and data[i] == 0:
        i += 1
    return data + bytes([crc8(data[i:])])


# Frames mit Nutzdaten: Länge mit CRC. Innerhalb eines gültigen solchen Frames wird nicht
# nach Statusframes gesucht (EEPROM-Daten oder Echos können 00 30 ID enthalten).
PAYLOAD_LEN = {0x05: 6, 0x08: 6, 0x09: 9, 0x0B: 9, 0x0C: 5, 0x0D: 21, 0x0E: 21}


def _frame_ok(f):
    """Gültiger Frame: CRC über CMD..Ende ergibt 0 (bei 0D/0E ist die Blockcrc die Frame-CRC)."""
    return crc8(f[1:]) == 0


def _scan(buf, sink, final):
    """Statusframes der Bench-Module an Frame-Grenzen entfernen. Ein Statusframe zählt
    nur mit gültiger CRC. Gültige Frames mit Nutzdaten werden ganz übernommen; alles
    andere (Fremdbytes, absichtlich kaputte oder CRC-lose Testframes) byteweise.
    Liefert (Bytes ohne Statusframes, Rest); der Rest ist ein am Ende angefangener
    Frame, über den erst weitere Bytes entscheiden (nur bei final=False)."""
    out, i, n = bytearray(), 0, len(buf)
    while i < n:
        if buf[i] != 0:
            out.append(buf[i]); i += 1
            continue
        if i + 1 >= n:                      # 00 am Ende: Frameanfang?
            if final:
                out.append(0); i += 1
                continue
            return bytes(out), bytes(buf[i:])
        cmd = buf[i + 1]
        if cmd == 0x30 and (i + 2 >= n or buf[i + 2] in STATUS_IDS):
            if i + STATUS_LEN > n:
                if final:
                    out.append(0); i += 1
                    continue
                return bytes(out), bytes(buf[i:])
            f = buf[i:i + STATUS_LEN]
            if _frame_ok(f):
                if sink is not None:
                    sink.append((time.time(), f[2], f[3] | f[4] << 8, f[5] | f[6] << 8))
                i += STATUS_LEN
                continue
        elif cmd in PAYLOAD_LEN:
            L = PAYLOAD_LEN[cmd]
            if i + L > n and not final:
                return bytes(out), bytes(buf[i:])
            if i + L <= n and _frame_ok(buf[i:i + L]):
                out += buf[i:i + L]; i += L
                continue
        out.append(0); i += 1
    return bytes(out), b""


def strip_status(rx, sink=None):
    """Statusframes der Bench-Module aus einem vollständig gelesenen Bytestrom entfernen."""
    return _scan(rx, sink, True)[0]


def strip_stream(buf, sink=None):
    """Wie strip_status, aber für einen laufenden Strom: (Bytes ohne Statusframes,
    Rest). Der Rest ist ein am Ende angefangener Frame, der noch fehlt."""
    return _scan(buf, sink, False)


def status_pending(rx):
    """True, wenn rx mit einem angefangenen Statusframe (mindestens 00 30 ID) endet.
    Kürzere Reste (00, 00 30) zählen nicht: Antworten enden oft auf 00."""
    rest = _scan(rx, None, False)[1]
    return len(rest) >= 3 and rest[1] == 0x30 and rest[2] in STATUS_IDS


class Bus:
    def __init__(self, port):
        self.s = serial.Serial(port, 38400, timeout=0.01)
        try:
            self.s.set_low_latency_mode(True)   # FTDI: 1 ms statt 16 ms USB-Latenz
        except (AttributeError, ValueError, OSError):
            pass
        self.status = []        # (Zeit, ID, Eingänge, Ausgänge) mitgelesener Statusframes

    def quiet(self, gap=0.015, maxwait=0.3):
        """Carrier Sense des Hosts: warten, bis `gap` s nichts empfangen wurde."""
        self.s.timeout = gap
        rx, end = b"", time.time() + maxwait
        while time.time() < end:
            d = self.s.read(64)
            if not d:
                break
            rx += d
        self.s.timeout = 0.01
        strip_status(rx, self.status)

    def xfer(self, frame, answer=0, timeout=0.15, tries=3, crc=True):
        """Frame senden (mit angehängter CRC, außer crc=False), eigenes Echo prüfen,
        bis zu `answer` Antwortbytes lesen (Antwort-CRC eingeschlossen).
        Statusframes werden herausgefiltert; bei gestörtem Echo (Kollision) neu senden."""
        frame = fr(frame) if crc else bytes(frame)
        for i in range(tries):
            self.quiet()
            self.s.write(frame)
            self.s.flush()
            want = len(frame) + answer
            rx, end = b"", time.time() + timeout
            while time.time() < end:
                rx += self.s.read(64)
                body = strip_status(rx)
                if len(body) >= want and not status_pending(rx):
                    break
            body = strip_status(rx, self.status)
            if body[:len(frame)] == frame:
                return body[len(frame):want]
            if i == tries - 1:
                raise RuntimeError("Echo fehlt oder verfälscht: %s" % rx.hex(" "))
            print("  (Wiederholung von %s, Echo: %s)" % (frame.hex(" "), rx[:12].hex(" ")))
            time.sleep(0.01 + 0.01 * i)

    def outputs(self, dev):
        r = self.xfer([0x00, 0x07, dev], answer=6)
        if len(r) == 6 and r == fr(r[:5]) and r[:3] == bytes([0x00, 0x08, dev]):
            return r[3] | (r[4] << 8)
        return None

    def edge(self, pos, inp):
        self.xfer([0x00, (0x10 if pos else 0x20) | inp, DEV_A])


class Test:
    def __init__(self, bus):
        self.bus = bus
        self.t0 = time.time()
        self.b_model = 0          # Modul B: Toggle Ausgang 15-n bei pos. Flanke an Eingang n
        self.fails = 0
        self.steps = 0

    def press(self, inp):
        self.bus.edge(True, inp)
        self.b_model ^= 1 << (15 - inp)

    def release(self, inp):
        self.bus.edge(False, inp)

    def tap(self, inp):
        self.press(inp)
        self.release(inp)

    def at(self, t_ref, seconds):
        time.sleep(max(0.0, t_ref + seconds - time.time()))

    def check(self, label, exp_a, exp_b=None):
        check_host_temp()
        exp_b = self.b_model if exp_b is None else exp_b
        a, b = self.bus.outputs(DEV_A), self.bus.outputs(DEV_B)
        ok = a == exp_a and b == exp_b
        self.steps += 1
        self.fails += not ok
        f = lambda v: "----" if v is None else "%04x" % v
        print("%6.1fs %-46s A=%s (soll %04x)  B=%s (soll %04x)  %s" % (
            time.time() - self.t0, label, f(a), exp_a, f(b), exp_b, "ok" if ok else "ABWEICHUNG"),
            flush=True)
        return ok


def run(t, quick):
    t.check("Start (frisch eingeschaltet)", 0x0000, 0x0000)

    print("-- Passthrough: Eingang 0 -> Ausgang 0")
    t.press(0); t.check("Eingang 0 gedrückt", 0x0001)
    t.release(0); t.check("Eingang 0 losgelassen", 0x0000)

    print("-- Toggle: Eingang 3 -> Ausgang 5")
    t.press(3); t.check("Eingang 3 gedrückt", 0x0020)
    t.release(3); t.check("Eingang 3 losgelassen", 0x0020)
    t.tap(3); t.check("Eingang 3 erneut", 0x0000)

    print("-- Blinker: Eingang 2 -> Ausgang 2 (je 0,512 s an/aus); Toggle Eingang 2 -> Ausgang 4")
    t.press(2); tp = time.time(); t.check("Eingang 2 gedrückt", 0x0014)
    for k in range(1, 7):           # Mitte jeder Halbperiode
        t.at(tp, (k + 0.5) * 0.512)
        t.check("%.2f s gehalten (%s)" % ((k + 0.5) * 0.512, "aus" if k % 2 else "an"), 0x0010 if k % 2 else 0x0014)
    t.release(2); t.check("Eingang 2 losgelassen: Blinker aus", 0x0010)
    t.tap(2); t.check("Eingang 2 erneut: Ausgang 4 aus", 0x0000)

    print("-- Timer: Eingang 1 -> Ausgang 1 (20,5 s); Toggle mit Zeit Eingang 1 -> Ausgang 3 (16,4 s)")
    t.tap(1); tp = time.time(); t.check("Eingang 1 getippt", 0x000A)
    t.at(tp, 14.0); t.check("nach 14 s", 0x000A)
    t.at(tp, 18.5); t.check("nach 18,5 s: Ausgang 3 aus", 0x0002)
    t.at(tp, 22.5); t.check("nach 22,5 s: Ausgang 1 aus", 0x0000)

    print("-- Toggle dual: Eingang 4 -> Ausgänge 4+5 (ohne Zeit)")
    t.tap(4); t.check("Eingang 4 getippt", 0x0030)
    t.tap(4); t.check("Eingang 4 erneut", 0x0000)

    print("-- Toggle dual mit Zeit: Eingang 5 -> Ausgänge 4+5 (8,2 s)")
    t.tap(5); tp = time.time(); t.check("Eingang 5 getippt", 0x0030)
    t.at(tp, 6.5); t.check("nach 6,5 s", 0x0030)
    t.at(tp, 10.0); t.check("nach 10 s: beide aus", 0x0000)

    print("-- Zweistufig: Eingang 6 -> Ausgang 6, gehalten > 0,5 s auch Ausgang 7")
    t.tap(6); t.check("Eingang 6 kurz getippt", 0x0040)
    t.tap(6); t.check("Eingang 6 erneut: aus", 0x0000)
    t.press(6); tp = time.time(); t.at(tp, 1.5); t.check("Eingang 6 1,5 s gehalten", 0x00C0)
    t.release(6); t.check("losgelassen", 0x00C0)
    t.tap(6); t.check("Eingang 6 erneut: beide aus", 0x0000)

    print("-- Toggle mit Zeit: Eingang 13 -> Ausgang 12 (8,2 s), Eingang 12 -> Ausgang 12 (16,4 s)")
    t.tap(13); tp = time.time(); t.check("Eingang 13 getippt", 0x1000)
    t.at(tp, 6.5); t.check("nach 6,5 s", 0x1000)
    t.at(tp, 10.0); t.check("nach 10 s: aus", 0x0000)
    t.tap(12); t.check("Eingang 12 getippt", 0x1000)
    t.tap(12); t.check("Eingang 12 erneut: aus", 0x0000)

    # Jalousie, Fenster: Tippen = fahren solange gedrückt; > 2 s halten = 0,5 s Pause,
    # dann selbsthaltend für T3 = 66 s. Markise: jeder Druck startet bzw. stoppt (T3 = 66 s).
    # Relais-Reihenfolge Jalousie/Markise: Start = Richtung, ~96 ms, Motor;
    # Stopp = Motor aus, 160 ms Schutzpause, dann Richtung aus.
    print("-- Jalousie: Ausgang 8 = Motor, Ausgang 9 = Richtung; Eingang 9 = auf, Eingang 8 = ab")
    t.press(9); tp = time.time(); t.at(tp, 0.2); t.check("Eingang 9 gedrückt: auf", 0x0100)
    t.release(9); t.check("losgelassen: Stopp", 0x0000)
    time.sleep(0.3)
    t.press(8); tp = time.time(); t.check("Eingang 8 gedrückt: erst Richtung", 0x0200)
    t.at(tp, 0.2); t.check("nach 0,2 s: Motor ab", 0x0300)
    t.at(tp, 2.4); t.check("2,4 s gehalten: Pause", 0x0200)
    t.at(tp, 3.1); t.check("3,1 s gehalten: selbsthaltend", 0x0300)
    t.release(8); t.check("losgelassen: fährt weiter", 0x0300)
    t.tap(8); tp = time.time(); t.check("Eingang 8 erneut: Motor aus, Richtung noch", 0x0200)
    t.at(tp, 0.3); t.check("nach Schutzpause: Richtung aus", 0x0000)
    time.sleep(0.3)

    print("-- Fenster: Ausgang 10 = auf, Ausgang 11 = zu; Eingang 11 = auf, Eingang 10 = zu")
    t.press(11); t.check("Eingang 11 gedrückt: auf", 0x0400)
    t.release(11); t.check("losgelassen: Stopp", 0x0000)
    time.sleep(0.7)
    t.press(10); tp = time.time(); t.check("Eingang 10 gedrückt: zu", 0x0800)
    t.at(tp, 2.3); t.check("2,3 s gehalten: Pause", 0x0000)
    t.at(tp, 3.0); t.check("3,0 s gehalten: selbsthaltend", 0x0800)
    t.release(10); t.check("losgelassen: fährt weiter", 0x0800)
    t.tap(10); t.check("Eingang 10 erneut: Stopp", 0x0000)
    time.sleep(0.7)

    print("-- Markise: Ausgang 14 = Motor, Ausgang 15 = Richtung; Eingang 15 = zu, Eingang 14 = auf")
    t.tap(15); tp = time.time(); t.at(tp, 0.2); t.check("Eingang 15 getippt: zu, selbsthaltend", 0x4000)
    t.tap(15); t.check("Eingang 15 erneut: Stopp", 0x0000)
    time.sleep(0.3)
    t.tap(14); tp = time.time(); t.check("Eingang 14 getippt: erst Richtung auf", 0x8000)
    t.at(tp, 0.2); t.check("nach 0,2 s: Motor auf", 0xC000)
    t.tap(14); tp = time.time(); t.check("Eingang 14 erneut: Motor aus, Richtung noch", 0x8000)
    t.at(tp, 0.3); t.check("nach Schutzpause: Richtung aus", 0x0000)
    time.sleep(0.7)

    if quick:
        return
    print("-- Langzeit: Jalousie ab, Fenster zu, Markise auf gleichzeitig; Abschaltung nach T3 = 66 s")
    t.press(8); t.press(10); t.tap(14); tp = time.time()
    t.at(tp, 3.0); t.release(8); t.release(10)
    t.check("alle drei laufen", 0xCB00)
    t.at(tp, 62.0); t.check("nach 62 s: laufen noch", 0xCB00)
    t.at(tp, 72.0); t.check("nach 72 s: alle aus", 0x0000)   # Richtung 160 ms nach Motor aus


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", default="/dev/ttyUSB0")
    ap.add_argument("--quick", action="store_true")
    args = ap.parse_args()
    temp = check_host_temp(70)
    if temp is not None:
        print("Host-CPU %.0f C" % temp)
    t = Test(Bus(args.port))
    try:
        run(t, args.quick)
    finally:
        temp = host_temp()
        if temp is not None:
            print("Host-CPU %.0f C" % temp)
        print("ERGEBNIS: %d Schritte, %s" % (t.steps, "alle wie erwartet" if not t.fails else "%d Abweichung(en)" % t.fails))
    sys.exit(1 if t.fails else 0)


if __name__ == "__main__":
    main()
