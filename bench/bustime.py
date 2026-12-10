#!/usr/bin/env python3
"""Misst ueber das eigene Echo, wie lange der Adapter fuer N Bytes wirklich braucht."""
import sys, time, serial
baud = int(sys.argv[1]); frames = int(sys.argv[2])
tx = bytes([0x00, 0x04, 0x01]) * frames          # Poll an nicht vorhandenes Geraet 0x01
s = serial.Serial("/dev/ttyUSB0", baud, timeout=0.02)
s.reset_input_buffer(); time.sleep(0.2)
t0 = time.time(); s.write(tx)
got = b""; tlast = t0
while time.time() - t0 < 3 and len(got) < len(tx) + 64:
    d = s.read(256)
    if d: got += d; tlast = time.time()
    elif len(got) >= len(tx) and time.time() - tlast > 0.3: break
print("%6d Baud: %d Byte gesendet, %d empfangen, letzte nach %.0f ms (Soll %.0f ms), Echo identisch: %s" % (
    baud, len(tx), len(got), (tlast - t0) * 1000, len(tx) * 10000.0 / baud, got[:len(tx)] == tx))
