#!/usr/bin/env python3
"""Sendeweg des Loggers (-q FIFO) an einem Pseudo-Terminal prüfen.
Aufruf: test_send.py <hcLogger V1> <hcLogger mit PROTO_CRC>"""
import os, pty, select, subprocess, sys, tempfile, time, tty

def crc8(data):
    c = 0
    for b in data:
        c ^= b
        for _ in range(8):
            c = (c >> 1) ^ 0x8C if c & 1 else c >> 1
    return c

def session(binary, lines, echo, busy_ms=0, wait=1.5):
    """Startet den Logger, schreibt lines in die FIFO. echo: 'ok' spielt jedes
    gesendete Frame zurück, 'none' nichts, 'bad' ein verfälschtes Echo.
    busy_ms: so lange kommen vorher alle 5 ms Fremdbytes. Liefert
    (gesendete Byteblöcke mit Zeit, Logzeilen)."""
    d = tempfile.mkdtemp()
    m, s = pty.openpty()
    tty.setraw(m)
    fifo, log = os.path.join(d, "q"), os.path.join(d, "log")
    p = subprocess.Popen([binary, "-f", os.ttyname(s), "-l", log, "-q", fifo],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env={"TZ": "UTC"})
    for _ in range(100):
        if os.path.exists(fifo):
            break
        time.sleep(0.02)
    time.sleep(0.1)
    t0 = time.monotonic()
    if busy_ms:                                   # Bus schon belegt, bevor der Auftrag kommt
        os.write(m, b"\x55"); time.sleep(0.005)
    with open(fifo, "w") as f:
        for l in lines:
            f.write(l + "\n")
    sent, end = [], time.monotonic() + wait
    busy_end = t0 + busy_ms / 1000
    while time.monotonic() < end:
        if time.monotonic() < busy_end:
            os.write(m, b"\x55")                  # Fremdbyte, kein Startbyte
            timeout = 0.005
        else:
            timeout = 0.05
        r, _, _ = select.select([m], [], [], timeout)
        if r:
            time.sleep(0.003)
            data = os.read(m, 256)
            sent.append((time.monotonic() - t0, data))
            if echo == "ok":
                os.write(m, data)
            elif echo == "bad":
                os.write(m, data[:-1] + bytes([data[-1] ^ 1]))
    p.terminate(); p.wait(timeout=5)
    os.close(m); os.close(s)
    lines = [l.split(": ", 1)[1] for l in open(log).read().splitlines()] if os.path.exists(log) else []
    return sent, lines

def check(name, cond, info=""):
    print(f"{name:60s} {'ok' if cond else 'FEHLER'}  {info}")
    return cond

v1, vc = sys.argv[1], sys.argv[2]
ok = True
sent, log = session(v1, ["00 7F 02", "00 63 4f  # Kommentar"], "ok")
ok &= check("V1: zwei Frames gesendet, je einmal", [d for _, d in sent] == [b"\x00\x7f\x02", b"\x00\x63\x4f"], sent)
ok &= check("V1: Echos im Log", log == ["3 S7 D02 If", "3 S6 D4f I3"], log)

sent, log = session(vc, ["00 7F 02"], "ok")
ok &= check("CRC: CRC angehängt", [d for _, d in sent] == [bytes([0, 0x7f, 2, crc8([0x7f, 2])])], sent)

sent, log = session(v1, ["00 7F 02"], "none", wait=2.0)
ok &= check("V1: ohne Echo 5 Versuche", len(sent) == 5, len(sent))
ok &= check("V1: danach SENDFAIL im Log", log == ["SENDFAIL 00 7f 02"], log)

sent, log = session(v1, ["00 7F 02"], "bad", wait=2.0)
ok &= check("V1: falsches Echo zählt nicht", len(sent) == 5 and log[-1] == "SENDFAIL 00 7f 02", (len(sent), log[-1:]))

sent, log = session(v1, ["00 7F 02"], "ok", busy_ms=300)
ok &= check("V1: sendet erst nach Ruhe auf dem Bus", len(sent) == 1 and sent[0][0] >= 0.3, sent)

sent, log = session(v1, ["00 7F", "zz", "01 7F 02", "00 05 4f"], "ok", wait=0.8)
ok &= check("V1: ungültige Zeilen nicht gesendet", sent == [], sent)
ok &= check("V1: SENDERR je ungültiger Zeile", len(log) == 4 and all(l.startswith("SENDERR") for l in log), log)

print("ERGEBNIS: alle bestanden" if ok else "ERGEBNIS: FEHLER")
sys.exit(0 if ok else 1)
