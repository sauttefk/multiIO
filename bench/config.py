#!/usr/bin/env python3
"""Konfigurations-EEPROM eines multiIO-Moduls ueber RS485 lesen und schreiben.

Protokoll (Firmware ab Branch config-bus):
  lesen     00 0C ID blk                 -> 00 0D ID blk d0..d15 crc
  schreiben 00 0E ID blk d0..d15 crc     -> 00 0D ID blk d0..d15 crc  (Block, wie gespeichert)
  blk = 0..15 (EEPROM-Adresse blk*16), crc = CRC8 Dallas/Maxim ueber ID, blk, d0..d15.
  Die Bytes 0..2 (Geraete-ID, gesicherte Ausgaenge) schreibt die Firmware nie.
  Bei aktiver Tabelle (Byte 3 != 0) nimmt die Firmware nur Block 0 mit Byte 3 = 0 an.
  Nach jedem angenommenen Schreibblock schaltet das Modul die Motor- und Richtungs-
  ausgaenge von Jalousie, Markise und Fenster aus (alte und neue Tabelle).

Schreibreihenfolge von `write`, damit ein Abbruch keine halbe Tabelle aktiv laesst:
  1. Block 0 mit Byte 3 = 0 schreiben: Tabelle leer, das Modul fuehrt keine Aktionen aus.
  2. Die uebrigen geaenderten Bloecke schreiben, jeden pruefen.
  3. Block 0 mit dem echten Byte 3 schreiben: neue Tabelle aktiv.
  4. Alles zuruecklesen und vergleichen.
Bricht die Uebertragung ab, bleibt die Tabelle leer (Modul tut nichts), nie gemischt.

Voraussetzung: Alle Module am Bus haben diese Firmware. Aeltere Firmware ueberspringt
die Nutzdaten nicht und kann Bytefolgen darin als Kommandos ausfuehren.

Aufruf:
  config.py read  ID [-o datei.bin]          ganzes EEPROM lesen (hexdump oder Datei)
  config.py write ID datei.hex|datei.bin     EEPROM-Abbild schreiben (Hex aus gpasm),
                                             --force schreibt trotz Tabellenwarnung
  config.py diff  ID datei.hex|datei.bin     nur vergleichen
  ID hexadezimal, z. B. 4f
"""
import argparse
import sys
import time

from modetest import Bus, check_host_temp

CGET, CGACK, CSET = 0x0C, 0x0D, 0x0E
ACTIONBASE = 3          # erstes Byte der Aktionstabelle; 0 = Tabelle leer
PROTECTED = 3           # Bytes 0..2 schreibt die Firmware nicht


def crc8(data, c=0):
    for b in data:
        c ^= b
        for _ in range(8):
            c = (c >> 1) ^ 0x8C if c & 1 else c >> 1
    return c


class ConfigError(Exception):
    pass


class ImageRejected(ConfigError):
    """Abbild vor dem Schreiben abgelehnt; am Modul wurde nichts veraendert."""


def _answer(dev, blk, r):
    if len(r) != 21 or r[:4] != bytes([0x00, CGACK, dev, blk]):
        raise ConfigError("Block %d: Antwort unvollstaendig oder falsch: %s" % (blk, r.hex(" ")))
    data, crc = r[4:20], r[20]
    if crc8(bytes([dev, blk]) + data) != crc:
        raise ConfigError("Block %d: CRC der Antwort falsch" % blk)
    return data


def read_block(bus, dev, blk, tries=3):
    for i in range(tries):
        try:
            return _answer(dev, blk, bus.xfer([0x00, CGET, dev, blk], 21, 0.3))
        except (ConfigError, RuntimeError) as e:   # RuntimeError: Echo gestoert (Kollision)
            if i == tries - 1:
                raise ConfigError(str(e))
            time.sleep(0.05)


def write_block(bus, dev, blk, data, tries=3):
    """Block schreiben; liefert den gespeicherten Block. Fehler, wenn er abweicht."""
    data = bytes(data)
    assert len(data) == 16
    frame = bytes([0x00, CSET, dev, blk]) + data + bytes([crc8(bytes([dev, blk]) + data)])
    lo = PROTECTED if blk == 0 else 0
    for i in range(tries):
        try:
            got = _answer(dev, blk, bus.xfer(frame, 21, 0.5))
            if got[lo:] != data[lo:]:
                raise ConfigError("Block %d: gespeichert %s, erwartet %s" % (blk, got.hex(), data.hex()))
            return got
        except (ConfigError, RuntimeError) as e:   # RuntimeError: Echo gestoert (Kollision)
            if i == tries - 1:
                raise ConfigError(str(e))
            time.sleep(0.05)


def read_all(bus, dev):
    return b"".join(read_block(bus, dev, b) for b in range(16))


def load_image(path):
    """256-Byte-EEPROM-Abbild aus einer gpasm-Hexdatei (0x2100..) oder einer Binaerdatei."""
    if not path.lower().endswith(".hex"):
        img = open(path, "rb").read()
        if len(img) != 256:
            raise SystemExit("%s: %d Byte, erwartet 256" % (path, len(img)))
        return img
    img = bytearray([0xFF] * 256)
    base = 0
    for line in open(path):
        line = line.strip()
        if not line.startswith(":"):
            continue
        n, addr, typ = int(line[1:3], 16), int(line[3:7], 16), int(line[7:9], 16)
        data = bytes.fromhex(line[9:9 + 2 * n])
        if typ == 4:
            base = int.from_bytes(data, "big") << 16
        elif typ == 0:
            for i, b in enumerate(data):
                a = base + addr + i
                if 0x4200 <= a < 0x4400 and a % 2 == 0:   # EEPROM: Wortadresse 0x2100, Low-Byte
                    img[(a - 0x4200) // 2] = b
    return bytes(img)


# Eintragslaengen je Modus wie numParameter in src/dispatch.asm; 0 = ungueltig
LEN_NOPRESC = [0, 4, 2, 2, 4, 4, 4, 0, 5, 6, 0, 0, 0, 6, 6, 6]
LEN_PRESC = [0, 4, 2, 2, 5, 5, 5, 0, 5, 6, 0, 0, 0, 6, 6, 6]


def check_table(img):
    """Aktionstabelle ab Byte 3 durchlaufen; Liste der Probleme (leer = in Ordnung)."""
    p, problems = ACTIONBASE, []
    while True:
        if p >= len(img):
            problems.append("Tabelle ohne Endekennung (Modusbyte 0)")
            break
        m = img[p]
        if m == 0:
            break
        n = (LEN_PRESC if m & 0xF0 else LEN_NOPRESC)[m & 0x0F]
        if n == 0:
            problems.append("Adresse %d: Modusbyte %02x ist ungueltig (Firmware wertet ab hier nichts aus)" % (p, m))
            break
        p += n
    return problems


MOTOR_MODES = {0x0D: "Markise", 0x0E: "Jalousie", 0x0F: "Fenster"}


def table_warnings(img):
    """Hinweise, die das Schreiben nicht verhindern: Einträge desselben Motorausgangs mit
    unterschiedlichen Zeiten. Die Firmware führt einen Zustand je Motorausgang; die Zeit
    setzt der Eintrag, der den Zustandswechsel gerade ausführt, also nicht unbedingt der
    Eintrag des gedrückten Tasters."""
    p, times = ACTIONBASE, {}
    while p < len(img) and img[p]:
        m = img[p]
        n = (LEN_PRESC if m & 0xF0 else LEN_NOPRESC)[m & 0x0F]
        if n == 0 or p + n > len(img):
            break
        if (m & 0x0F) in MOTOR_MODES:
            key = (m & 0x0F, img[p + 1] & 0x0F)
            times.setdefault(key, []).append((p, m >> 4, img[p + 4]))
        p += n
    out = []
    for (mode, outp), entries in sorted(times.items()):
        if len({(pr, d) for _, pr, d in entries}) > 1:
            out.append("%s an Ausgang %d: Einträge mit unterschiedlichen Zeiten (%s)" % (
                MOTOR_MODES[mode], outp,
                ", ".join("Adr. %d: Vorteiler %x, Wert %02x" % e for e in entries)))
    return out


def changed_blocks(cur, new):
    out = []
    for b in range(16):
        lo = PROTECTED if b == 0 else 0
        if cur[b * 16 + lo:b * 16 + 16] != new[b * 16 + lo:b * 16 + 16]:
            out.append(b)
    return out


def write_image(bus, dev, new, log=print, force=False):
    problems = check_table(new)
    if problems and not force:
        raise ImageRejected("Abbild abgelehnt: " + "; ".join(problems))
    for w in table_warnings(new):
        log("Hinweis: " + w)
    cur = read_all(bus, dev)
    todo = changed_blocks(cur, new)
    if not todo:
        log("keine Aenderung")
        return cur
    log("zu schreiben: Bloecke %s" % todo)
    blk0 = bytearray(cur[:16])
    blk0[PROTECTED:] = new[PROTECTED:16]
    others = [b for b in todo if b != 0]
    # Tabelle immer zuerst abschalten: Die Firmware nimmt bei aktiver Tabelle nur Block 0
    # mit Byte 3 = 0 an und schreibt aufsteigend, Byte 3 = 0 landet also zuerst.
    off = bytearray(blk0)
    off[ACTIONBASE] = 0
    write_block(bus, dev, 0, off)
    log("Tabelle deaktiviert")
    for b in others:
        write_block(bus, dev, b, new[b * 16:b * 16 + 16])
        log("Block %2d geschrieben" % b)
    write_block(bus, dev, 0, blk0)
    log("Block  0 geschrieben, Tabelle %s" % ("aktiv" if blk0[ACTIONBASE] else "leer"))
    final = read_all(bus, dev)
    left = changed_blocks(final, new)
    if left:
        raise ConfigError("nach dem Schreiben weichen Bloecke %s ab" % left)
    log("zurueckgelesen: identisch")
    return final


def hexdump(img):
    for a in range(0, len(img), 16):
        print("%02x: %s" % (a, img[a:a + 16].hex(" ")))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("cmd", choices=["read", "write", "diff"])
    ap.add_argument("id", type=lambda s: int(s, 16))
    ap.add_argument("image", nargs="?")
    ap.add_argument("-o", "--out")
    ap.add_argument("--port", default="/dev/ttyUSB0")
    ap.add_argument("--force", action="store_true", help="auch ein Abbild schreiben, das die Tabellenpruefung beanstandet")
    args = ap.parse_args()
    check_host_temp(70)
    bus = Bus(args.port)
    try:
        if args.cmd == "read":
            img = read_all(bus, args.id)
            if args.out:
                open(args.out, "wb").write(img)
            else:
                hexdump(img)
        else:
            if not args.image:
                raise SystemExit("Abbild fehlt")
            new = load_image(args.image)
            for prob in check_table(new):
                print("Warnung: %s" % prob)
            if args.cmd == "diff":
                for w in table_warnings(new):
                    print("Hinweis: %s" % w)
                d = changed_blocks(read_all(bus, args.id), new)
                print("abweichende Bloecke: %s" % (d or "keine"))
                sys.exit(1 if d else 0)
            write_image(bus, args.id, new, force=args.force)
    except ConfigError as e:
        msg = "Fehler: %s" % e
        if args.cmd == "write" and not isinstance(e, ImageRejected):
            msg += ("\nDie Tabelle kann jetzt deaktiviert sein (Byte 3 = 0, Modul inaktiv)."
                    "\nDenselben write-Aufruf wiederholen, er setzt fort.")
        raise SystemExit(msg)


if __name__ == "__main__":
    main()
