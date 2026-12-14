#!/usr/bin/env python3
"""mioserver end to end: Pseudo-Terminal als Bus (mit und ohne Echo) und eine
aufgezeichnete Datei als Bytestrom. Aufruf: test_pty.py <mioserver>"""
import glob, os, pty, select, subprocess, sys, tempfile, time, tty

def crc8(data):
    c = 0
    for b in data:
        c ^= b
        for _ in range(8):
            c = (c >> 1) ^ 0x8C if c & 1 else c >> 1
    return c

def fr(*b):
    return bytes(b) + bytes([crc8(b[1:])])

def logs(d):
    lines = []
    for p in sorted(glob.glob(os.path.join(d, "bus-*.log"))):
        lines += [l.split(" ", 1)[1] for l in open(p).read().splitlines()]
    return lines

def session(binary, lines=(), echo=True, inject=b"", wait=1.0):
    d = tempfile.mkdtemp()
    m, s = pty.openpty()
    tty.setraw(m)
    tty.setraw(s)
    fifo = os.path.join(d, "q")
    p = subprocess.Popen([binary, "-f", os.ttyname(s), "-d", d, "-q", fifo, "-L", d],
                         stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    for _ in range(100):
        if os.path.exists(fifo):
            break
        time.sleep(0.02)
    time.sleep(0.1)
    if inject:
        os.write(m, inject)
        time.sleep(0.1)
    with open(fifo, "w") as f:
        for l in lines:
            f.write(l + "\n")
    sent, end = [], time.monotonic() + wait
    while time.monotonic() < end:
        r, _, _ = select.select([m], [], [], 0.05)
        if r:
            time.sleep(0.003)
            data = os.read(m, 256)
            sent.append(data)
            if echo:
                os.write(m, data)
    p.terminate()
    err = p.communicate(timeout=5)[1].decode()
    os.close(m); os.close(s)
    return sent, logs(d), err, d

ok = True
def check(name, cond, info=""):
    global ok
    print(f"{name:62s} {'ok' if cond else 'FEHLER'}  {info}")
    ok &= bool(cond)

b = sys.argv[1]

sent, log, err, d = session(b, ["00 7F 02", "00 63 4f  # Kommentar"])
check("zwei Frames gesendet, CRC angehängt",
      sent == [fr(0, 0x7f, 2), fr(0, 0x63, 0x4f)], [x.hex() for x in sent])
check("Log: tx ok für beide", sum("ok try=1 src=fifo" in l for l in log) == 2, log)
check("Log: Start und Stopp", log[0].startswith("ev start") and log[-1] == "ev stop", log[:1] + log[-1:])
check("Logdatei je UTC-Tag, Zeitstempel UTC mit ms",
      all(os.path.basename(p).startswith("bus-20") for p in glob.glob(d + "/bus-*.log")) and
      open(glob.glob(d + "/bus-*.log")[0]).readline()[23:24] == "Z", glob.glob(d + "/bus-*"))
check("Lockdatei nach Ende entfernt", not glob.glob(d + "/LCK..*"), glob.glob(d + "/LCK..*"))

sent, log, err, d = session(b, ["00 7F 02"], echo=False, wait=2.0)
check("ohne Echo: 5 Versuche, dann fail", len(sent) == 5 and any("fail tries=5" in l for l in log),
      (len(sent), log[-2:]))

st = fr(0, 0x30, 0x07, 0x0f, 0, 0, 1)
sent, log, err, d = session(b, [], inject=fr(0, 0x17, 0x07) + st + st, wait=0.3)
check("Flanke und Status vom Bus geloggt, gleicher Status einmal",
      "rx 00170701 edge d=07 i=7 e=pos" in log and sum("status d=07" in l for l in log) == 1, log)

sent, log, err, d = session(b, ["00 7F", "zz", "00 05 4f"], wait=0.5)
check("ungültige Zeilen: nichts gesendet, senderr", sent == [] and
      sum("ev senderr" in l for l in log) == 3, log)

# aufgezeichneter Strom aus einer Datei
d = tempfile.mkdtemp()
rec = os.path.join(d, "rec.bin")
open(rec, "wb").write(b"\xff" + fr(0, 0x13, 0x4e) + fr(0, 0x30, 0x0b, 1, 2, 3, 4)[:-1] + b"\x00" +
                      fr(0, 0x24, 0x4f))
r = subprocess.run([b, "-f", rec, "-d", d, "-L", d], capture_output=True, timeout=10)
log = logs(d)
check("Datei: Frames, CRC-Fehler, Ende ohne Hängen", r.returncode == 0 and
      any("edge d=4e i=3 e=pos" in l for l in log) and any("crcerr c=30 d=0b" in l for l in log)
      and any("edge d=4f i=4 e=neg" in l for l in log), log)

# zweite Instanz auf demselben Gerät wird abgewiesen
d = tempfile.mkdtemp()
m, s = pty.openpty()
p = subprocess.Popen([b, "-f", os.ttyname(s), "-d", d, "-L", d], stderr=subprocess.DEVNULL)
time.sleep(0.3)
r = subprocess.run([b, "-f", os.ttyname(s), "-d", d, "-L", d], capture_output=True, timeout=5)
p.terminate(); p.wait(timeout=5); os.close(m); os.close(s)
check("zweite Instanz am selben Gerät abgewiesen", r.returncode == 2 and b"in use" in r.stderr,
      r.stderr.decode().strip())

# Adapter abgezogen: Master schließen, Server muss sich mit Fehler beenden
d = tempfile.mkdtemp()
m, s = pty.openpty()
p = subprocess.Popen([b, "-f", os.ttyname(s), "-d", d, "-L", d], stderr=subprocess.DEVNULL)
time.sleep(0.3)
os.close(s); os.close(m)
try:
    rc = p.wait(timeout=5)
except subprocess.TimeoutExpired:
    p.kill(); rc = None
log = logs(d)
check("Adapter weg: ev busgone, Ende mit Fehler", rc == 1 and any("ev busgone" in l for l in log),
      (rc, log[-2:]))

print("ERGEBNIS: alle bestanden" if ok else "ERGEBNIS: FEHLER")
sys.exit(0 if ok else 1)
