#!/usr/bin/env python3
"""Spannungsmessung des PICkit 3 (Scripting-Firmware) abfragen: READ_VOLTAGES 0xA3, nur lesend."""
import usb.core, usb.util
d = usb.core.find(idVendor=0x04D8, idProduct=0x900A)
assert d is not None, "kein PICkit 3"
try:
    if d.is_kernel_driver_active(0): d.detach_kernel_driver(0)
except Exception: pass
usb.util.claim_interface(d, 0)
try:
    for cmd, name in ((0xA3, "READ_VOLTAGES"), (0xA2, "READ_STATUS")):
        d.write(0x01, bytes([cmd] + [0xAD] * 63), 3000)
        r = bytes(d.read(0x81, 64, 3000))
        print(name, r[:8].hex(" "))
finally:
    usb.util.release_interface(d, 0)
