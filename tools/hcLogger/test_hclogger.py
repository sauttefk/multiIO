#!/usr/bin/env python3
"""Test fuer hcLogger: Bytestrom mit Pausen ueber eine FIFO einspeisen, Log pruefen.
Aufruf: test_hclogger.py BINARY_V1 BINARY_V2 [BINARY_CRC]   (gebaut mit -DLOCKPATH=\"<tmpdir>\")"""
import os, subprocess, sys, tempfile, time

def run(binary, chunks):
    d = tempfile.mkdtemp()
    fifo, log = os.path.join(d, "bus"), os.path.join(d, "log")
    os.mkfifo(fifo)
    p = subprocess.Popen([binary, "-f", fifo, "-l", log], stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, env={"TZ": "UTC"})
    with open(fifo, "wb", buffering=0) as f:
        for c in chunks:
            if isinstance(c, float):
                time.sleep(c)
            else:
                f.write(bytes(c))
    p.wait(timeout=5)
    return [l.split(": ", 1)[1] for l in open(log).read().splitlines()]

def check(name, got, exp):
    ok = got == exp
    print("%-58s %s" % (name, "ok" if ok else "FEHLER\n  ist:  %s\n  soll: %s" % (got, exp)))
    return ok

v1, v2 = sys.argv[1], sys.argv[2]
ok = True
edge = [0x00, 0x13, 0x4f]
# 1. Laenge haengt vom eigenen Kommandobyte ab, nicht vom vorigen Frame
ok &= check("V1: 05-Frame nach Flanke, Flanke danach", run(v1, [edge, [0, 5, 0x4f, 0x13, 0x00], [0, 0x24, 0x4f]]),
            ["3 CMDPEDGE D4f I3", "5 S0 D4f I5", "3 CMDNEDGE D4f I4"])
# 2. doppeltes Startbyte, Fremdbytes zwischen Frames
ok &= check("V1: 00 00 Kommando, Fremdbytes ignoriert", run(v1, [[0xaa, 0, 0, 0x13, 0x4e, 0x55], edge]),
            ["3 CMDPEDGE D4e I3", "3 CMDPEDGE D4f I3"])
# 3. abgebrochener Frame wird nach 50 ms Stille verworfen
ok &= check("V1: abgebrochenes 00 05 verschluckt Folgeframe nicht", run(v1, [[0, 5, 0x4f], 0.15, edge]),
            ["3 CMDPEDGE D4f I3"])
# 4. alter Konfigurationsdump 258 Byte, danach normal weiter
ok &= check("V1: Konfigurationsdump 258 Byte", run(v1, [[0, 0x0d, 0x4f] + [0x00, 0x13] * 127 + [7], edge]),
            ["258 S0 D4f Id", "3 CMDPEDGE D4f I3"])
# 5. Zeitframes 8 Byte
ok &= check("V1: Zeitantwort 8 Byte", run(v1, [[0, 0x0b, 0x4f, 0, 0x13, 0x4f, 0, 0], edge]),
            ["8 S0 D4f Ib", "3 CMDPEDGE D4f I3"])
# 6. Kommando 0xFY (unbekannt) bleibt 3 Byte
ok &= check("V1: Kommando FF", run(v1, [[0, 0xff, 0x02], edge]), ["3 Sf D02 If", "3 CMDPEDGE D4f I3"])
# V2
st = lambda i, o: [0, 0x30, 0x4f, i & 255, i >> 8, o & 255, o >> 8]
ok &= check("V2: Status nur bei Aenderung, Nutzdaten 00 nicht als Frame",
            run(v2, [st(0, 0), st(0, 0), edge, st(0, 0x20), st(0, 0x20), st(0, 0)]),
            ["7 STATUS D4f in=0000 out=0000", "3 CMDPEDGE D4f I3",
             "7 STATUS D4f in=0000 out=0020", "7 STATUS D4f in=0000 out=0000"])
ok &= check("V2: Konfigurationsblock 21 Byte",
            run(v2, [[0, 0x0d, 0x4f, 1] + [0, 0x13, 0x4f] * 5 + [0, 0x55], edge]),
            ["21 S0 D4f Id", "3 CMDPEDGE D4f I3"])
ok &= check("V2: Blocklesen 00 0C ID blk",
            run(v2, [[0, 0x0c, 0x4f, 0], edge]), ["4 S0 D4f Ic", "3 CMDPEDGE D4f I3"])
if len(sys.argv) > 3:
    v3 = sys.argv[3]
    def crc8(d):
        c = 0
        for b in d:
            c ^= b
            for _ in range(8):
                c = (c >> 1) ^ 0x8C if c & 1 else c >> 1
        return c
    fr = lambda d: d + [crc8(d[1:])]
    e = fr([0x00, 0x13, 0x4f])
    ok &= check("CRC: Flanke 4 Byte, Status 8 Byte, CRC-Byte 00 kein Frame",
                run(v3, [e, fr(st(0, 0x20)), fr([0, 0x12, 0x21])] + [e]),   # CRC von 12 21 ist 00
                ["4 CMDPEDGE D4f I3", "8 STATUS D4f in=0000 out=0020", "4 CMDPEDGE D21 I2",
                 "4 CMDPEDGE D4f I3"])
    ok &= check("CRC: falsche CRC wird CRCERR, Folgeframe normal",
                run(v3, [e[:3] + [e[3] ^ 1], e]), ["4 CRCERR D4f C13", "4 CMDPEDGE D4f I3"])
    blk = [0, 0x0d, 0x4f, 1] + [0, 0x13, 0x4f] * 5 + [0]
    ok &= check("CRC: Konfigurationsblock bleibt 21 Byte",
                run(v3, [fr(blk), e]), ["21 S0 D4f Id", "4 CMDPEDGE D4f I3"])
    ok &= check("CRC: altes Format 00 7F 02 00 7F 02 -> CRCERR",
                run(v3, [[0, 0x7f, 0x02, 0, 0x7f, 0x02], 0.15, e]),
                ["4 CRCERR D02 C7f", "4 CMDPEDGE D4f I3"])
print("ERGEBNIS:", "alle bestanden" if ok else "FEHLER")
sys.exit(0 if ok else 1)
