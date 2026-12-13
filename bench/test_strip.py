#!/usr/bin/env python3
"""Statusfilter des Bench-Codes (strip_status, strip_stream, status_pending) ohne Hardware
prüfen: Statusframes nur an Frame-Grenzen und mit gültiger CRC entfernen."""
import sys, types
try:
    import serial                                    # nur für den Bus nötig, nicht hier
except ImportError:
    sys.modules["serial"] = types.ModuleType("serial")
from modetest import fr, strip_status, strip_stream, status_pending

ok = True
def check(name, cond, info=""):
    global ok
    print(f"{name:66s} {'ok' if cond else 'FEHLER'}  {info}")
    ok &= bool(cond)

st = fr([0x00, 0x30, 0x4f, 0x01, 0x00, 0x20, 0x00])          # echter Status von 0x4f
fake = bytes([0x00, 0x30, 0x4f, 0x01, 0x02, 0x03, 0x04, 0x05])  # aus dem Review
blk = fr([0x00, 0x0D, 0x4f, 0x02] + list(fake) + [0x11] * 8)    # Konfigurationsantwort, 21 Byte
wr = fr([0x00, 0x0E, 0x4f, 0x03] + [0x22] * 4 + list(fake) + [0x33] * 4)   # Schreib-Echo
check("Testdaten: Blockantwort hat 21 Byte", len(blk) == 21 and len(wr) == 21)

check("Blockantwort mit 00 30 4f … in den Daten bleibt unverändert", strip_status(blk) == blk,
      "%d Byte" % len(strip_status(blk)))
check("Schreib-Echo 0E mit 00 30 4f … bleibt unverändert", strip_status(wr) == wr)
sink = []
check("echter Status vor, zwischen, nach Frames wird entfernt",
      strip_status(st + wr + st + blk + st, sink) == wr + blk and len(sink) == 3, len(sink))
bad = st[:-1] + bytes([st[-1] ^ 1])
check("Status mit falscher CRC bleibt stehen", strip_status(bad) == bad)
old = bytes([0, 0x7F, 0x02, 0, 0x7F, 0x02])                     # Testframes ohne CRC
check("nach CRC-losen Testframes wird Status entfernt", strip_status(old + st) == old)
trunc = bytes([0x00, 0x05, 0x4f])                               # abgebrochenes 05
check("Status direkt nach abgebrochenem 05-Frame wird entfernt", strip_status(trunc + st) == trunc)
jam = b"\xff" * 30
check("Dauerstrom FF bleibt, Status danach wird entfernt", strip_status(jam + st) == jam)

stream = st + wr + bytes([0x00, 0x03, 0x4f]) + st + blk + st + old
want = strip_status(stream)
bad_splits = []
for k in range(1, len(stream)):
    for chunks in ([stream[:k], stream[k:]], [stream[:k], stream[k:k + 3], stream[k + 3:]]):
        out, pend, sink = b"", b"", []
        for c in chunks:
            o, pend = strip_stream(pend + c, sink)
            out += o
        out += strip_status(pend, sink)
        if out != want or len(sink) != 3:
            bad_splits.append(k)
check("Strom in beliebigen Stücken = ganzer Strom (%d Trennstellen)" % (len(stream) - 1),
      not bad_splits, bad_splits[:5])

check("status_pending: angefangener Status am Ende", status_pending(blk + st[:4]))
check("status_pending: 00 bzw. 00 30 am Ende zählt nicht",
      not status_pending(blk + b"\x00") and not status_pending(blk + b"\x00\x30"))
check("status_pending: 00 30 4f in Blockdaten zählt nicht", not status_pending(blk[:12]))

print("ERGEBNIS: alle bestanden" if ok else "ERGEBNIS: FEHLER")
sys.exit(0 if ok else 1)
