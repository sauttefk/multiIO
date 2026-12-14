/* Tests of the portable core with simulated time and a fake platform. */
#include "../core/mio.h"

#include <stdio.h>
#include <string.h>

static char logbuf[64][MIO_LINE_MAX];
static int nlog;
static uint8_t sent[16][MIO_FRAME_MAX];
static int sentn[16], nsent;
static int failures;

static void log_cb(void *ctx, const char *line)
{
    (void)ctx;
    if (nlog < 64)
        snprintf(logbuf[nlog++], MIO_LINE_MAX, "%s", line);
}

static void write_cb(void *ctx, const uint8_t *b, int n)
{
    (void)ctx;
    if (nsent < 16) {
        memcpy(sent[nsent], b, (size_t)n);
        sentn[nsent++] = n;
    }
}

static mio_core c;
static uint32_t now;

static void reset_at(uint32_t t)
{
    mio_platform p = { NULL, write_cb, log_cb };
    nlog = nsent = 0;
    now = t;
    mio_init(&c, &p, 42, now);
    nlog = 0;                               /* drop "ev start" */
}

static void reset(void) { reset_at(1000); }

static void feed(const uint8_t *b, int n)
{
    for (int i = 0; i < n; i++)
        mio_rx(&c, b[i], now);
}

/* frame with crc appended */
static int fr(uint8_t *out, const uint8_t *in, int n)
{
    memcpy(out, in, (size_t)n);
    out[n] = mio_crc8(in + 1, n - 1);
    return n + 1;
}

static void run(uint32_t ms)                /* advance time, tick every ms */
{
    for (uint32_t i = 0; i < ms; i++) {
        now++;
        mio_tick(&c, now);
    }
}

static void check(const char *name, int ok, const char *info)
{
    printf("%-62s %s  %s\n", name, ok ? "ok" : "FEHLER", info ? info : "");
    if (!ok)
        failures++;
}

static int has(const char *s)
{
    for (int i = 0; i < nlog; i++)
        if (strstr(logbuf[i], s))
            return 1;
    return 0;
}

static const char *last(void) { return nlog ? logbuf[nlog - 1] : "(kein Log)"; }

int main(void)
{
    uint8_t f[32];
    int n;

    reset();
    n = fr(f, (const uint8_t[]){0x00, 0x17, 0x07}, 3);
    feed(f, n);
    check("Flanke: edge d=07 i=7 e=pos", nlog == 1 && strstr(last(), "rx 00170701 edge d=07 i=7 e=pos"), last());

    reset();
    n = fr(f, (const uint8_t[]){0x00, 0x30, 0x07, 0x0f, 0x00, 0x00, 0x01}, 7);
    feed(f, n);
    check("erster Status mit first=1", strstr(last(), "status d=07 in=000f out=0100 first=1") != NULL, last());
    feed(f, n);
    check("gleicher Status: keine Zeile", nlog == 1, last());
    n = fr(f, (const uint8_t[]){0x00, 0x30, 0x07, 0x0b, 0x00, 0x00, 0x01}, 7);
    feed(f, n);
    check("geänderter Status mit din", nlog == 2 && strstr(last(), "in=000b out=0100 din=0004 dout=0000"), last());

    reset();
    n = fr(f, (const uint8_t[]){0x00, 0x30, 0x0b, 1, 2, 3, 4}, 7);
    f[n - 1] ^= 1;
    feed(f, n);
    check("falsche CRC: crcerr", strstr(last(), "crcerr c=30 d=0b") != NULL, last());

    reset();
    n = fr(f, (const uint8_t[]){0x00, 0x0D, 0x4f, 0x02, 0x00, 0x30, 0x4f, 1, 2, 3, 4, 5,
                                 9, 9, 9, 9, 9, 9, 9, 9}, 20);
    feed(f, n);
    check("Blockantwort 21 Byte mit 00 30 4f in den Daten", nlog == 1 &&
          strstr(last(), "ee_blk d=4f blk=2 data=00304f01020304050909090909090909"), last());

    reset();
    feed((const uint8_t[]){0xaa, 0x00, 0x00}, 3);
    n = fr(f, (const uint8_t[]){0x00, 0x13, 0x4e}, 3);
    feed(f + 1, n - 1);
    check("Fremdbyte und 00 00 CMD: Frame erkannt", nlog == 1 && strstr(last(), "edge d=4e i=3 e=pos"), last());

    reset();
    feed((const uint8_t[]){0x00, 0x30, 0x0b}, 3);
    run(MIO_FRAME_GAP_MS);
    check("abgebrochener Frame nach Pause verworfen", strstr(last(), "ev incomplete have=3 want=8 hex=00300b") != NULL, last());
    n = fr(f, (const uint8_t[]){0x00, 0x13, 0x4e}, 3);
    feed(f, n);
    check("danach nächster Frame erkannt", strstr(last(), "edge d=4e") != NULL, last());

    /* sending */
    reset();
    check("Zeile ohne CRC angenommen", mio_send_line(&c, "00 7F 02", "fifo") == 0, last());
    run(MIO_CS_MS - 1);
    check("nach Start: erst nach 20 ms Ruhe senden", nsent == 0, "");
    run(1);
    check("ruhiger Bus: nach 20 ms gesendet, CRC angehängt",
          nsent == 1 && sentn[0] == 4 && !memcmp(sent[0], "\x00\x7f\x02\x12", 4), "");
    feed(sent[0], sentn[0]);                /* echo */
    check("Echo: tx ok try=1", strstr(last(), "tx 007f0212 ok try=1 src=fifo") != NULL, last());

    reset();
    mio_send_line(&c, "00 7f 02", "fifo");
    run(MIO_CS_MS + MIO_ECHO_MS * MIO_SEND_TRIES + 60 * MIO_SEND_TRIES);
    check("ohne Echo: 5 Versuche, dann fail", nsent == MIO_SEND_TRIES && has("tx 007f0212 fail tries=5"), last());

    reset();
    mio_send_line(&c, "00 7f 02", "fifo");
    run(MIO_CS_MS);
    uint8_t bad[4];
    memcpy(bad, sent[0], 4);
    bad[3] ^= 1;
    feed(bad, 4);
    check("falsches Echo zählt nicht", !has("tx 007f0212 ok"), last());

    reset();                                /* carrier sense */
    n = fr(f, (const uint8_t[]){0x00, 0x13, 0x4e}, 3);
    feed(f, n);
    mio_send_line(&c, "00 7f 02", "fifo");
    run(MIO_CS_MS - 2);
    check("innerhalb 20 ms nach Busverkehr nicht gesendet", nsent == 0, "");
    run(3);
    check("nach 20 ms Ruhe gesendet", nsent == 1, "");

    reset();                                /* never into 50..60 ms of silence */
    feed(f, n);
    run(MIO_SKIP_LO_MS + 1);
    mio_send_line(&c, "00 7f 02", "fifo");
    run(5);
    check("Auftrag bei 51 ms Ruhe: wartet bis 60 ms", nsent == 0, "");
    run(MIO_SKIP_HI_MS - MIO_SKIP_LO_MS);
    check("bei 60 ms gesendet", nsent == 1, "");

    reset();
    check("falsche Länge abgelehnt", mio_send_line(&c, "00 05 4f", "fifo") < 0 && has("reason=len"), last());
    check("Syntaxfehler abgelehnt", mio_send_line(&c, "zz", "fifo") < 0 && has("reason=syntax"), last());
    check("kein 00 am Anfang abgelehnt", mio_send_line(&c, "01 7f 02", "fifo") < 0 && has("reason=frame"), last());
    check("Kommentarzeile ignoriert", mio_send_line(&c, "# nur Kommentar", "fifo") == 0 && nsent == 0, "");

    /* lost / back / snapshot */
    reset();
    n = fr(f, (const uint8_t[]){0x00, 0x30, 0x07, 0, 0, 0, 0}, 7);
    feed(f, n);
    run(MIO_LOST_MS - 1);
    check("vor 30 s kein lost", !has("ev lost"), last());
    run(2);
    check("nach 30 s ev lost", has("ev lost d=07 age=30.0s"), last());
    feed(f, n);
    check("nächster Status: ev back", has("ev back d=07"), last());

    reset();
    n = fr(f, (const uint8_t[]){0x00, 0x30, 0x07, 0x0f, 0, 0x20, 0}, 7);
    feed(f, n);
    now += MIO_SNAP_MS;
    mio_tick(&c, now);
    check("stündlicher Schnappschuss", has("snap d=07 in=000f out=0020"), last());

    /* 32-bit ms counter: start late, wrap during send, long idle after backoff */
    reset_at(0x80000000u);
    mio_send_line(&c, "00 7f 02", "fifo");
    run(MIO_CS_MS);
    check("Start bei now=2^31: gesendet", nsent == 1, "");

    reset_at(0xFFFFFFF0u);
    mio_send_line(&c, "00 7f 02", "fifo");
    run(MIO_CS_MS);
    feed(sent[0], sentn[0]);
    check("Senden und Echo über den Überlauf", nsent == 1 && has("tx 007f0212 ok try=1"), last());

    reset();
    mio_send_line(&c, "00 7f 02", "fifo");
    run(MIO_CS_MS + MIO_ECHO_MS + 1);       /* first try without echo: backoff set */
    check("Backoff aktiv, noch nicht wiederholt", nsent == 1 && c.backoff, "");
    now += 0x90000000u;                     /* 2^31+ ms later, no tick in between */
    mio_tick(&c, now);
    check("nach Backoff und 2^31 ms Stille: Wiederholung gesendet", nsent == 2, "");
    feed(sent[1], sentn[1]);
    n = fr(f, (const uint8_t[]){0x00, 0x30, 0x07, 0, 0, 0, 0}, 7);
    feed(f, n);
    for (int k = 0; k < 6; k++) {
        now += 0x20000000u;
        mio_tick(&c, now);
    }
    nlog = 0;
    feed(f, n);
    check("Modul nach 2^31 ms: lost blieb, back kommt", has("ev back d=07"), last());

    printf("ERGEBNIS: %s\n", failures ? "FEHLER" : "alle bestanden");
    return failures ? 1 : 0;
}
