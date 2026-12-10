#!/usr/bin/env python3
"""multiIO-Bus: mithoeren und einzelne Frames senden.  bus.py BAUD SEKUNDEN [hex-bytes ...]"""
import sys, time, serial
baud, secs = int(sys.argv[1]), float(sys.argv[2])
tx = bytes(int(x, 16) for x in sys.argv[3:])
s = serial.Serial("/dev/ttyUSB0", baud, bytesize=8, parity="N", stopbits=1, timeout=0.05)
s.reset_input_buffer()
t0 = time.time()
if tx:
    time.sleep(0.2)
    s.write(tx); s.flush()
    print("%7.3f TX %s" % (time.time() - t0, tx.hex(" ")))
n = 0
while time.time() - t0 < secs:
    d = s.read(64)
    if d:
        n += len(d)
        print("%7.3f RX %s" % (time.time() - t0, d.hex(" ")))
print("%d Byte empfangen bei %d Baud" % (n, baud))
