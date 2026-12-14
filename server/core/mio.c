/*
 * multiIO bus core, see mio.h.
 *
 * Log lines (the platform prefixes the time):
 *   rx <hex> edge d=07 i=7 e=pos          input edge of module 07
 *   rx <hex> status d=07 in=000f out=0100 din=0004 dout=0000   (only on change)
 *   rx <hex> cmd c=7f d=02                any other command
 *   rx <hex> crcerr c=30 d=0b
 *   tx <hex> ok try=1 src=fifo            own frame, echo seen
 *   tx <hex> fail tries=5 src=fifo        no correct echo, dropped
 *   ev incomplete have=3 want=8 hex=00300b
 *   ev lost d=0b age=30.0s / ev back d=0b
 *   snap d=07 in=000f out=0100 age=4.2s   hourly, every known module
 *   ev senderr reason=... line="..."
 */
#include "mio.h"

#include <stdarg.h>
#include <stdio.h>
#include <string.h>

/* ---------- protocol ---------- */

uint8_t mio_crc8(const uint8_t *p, int n)
{
    uint8_t c = 0;
    while (n-- > 0) {
        c ^= *p++;
        for (int i = 0; i < 8; i++)
            c = (c & 1) ? (uint8_t)((c >> 1) ^ 0x8C) : (uint8_t)(c >> 1);
    }
    return c;
}

int mio_frame_len(uint8_t cmd)
{
    switch (cmd) {
    case 0x05: case 0x08: return 6;     /* write outputs / inputs answer: ID lo hi */
    case 0x09: case 0x0B: return 9;     /* write time / time answer: ID t0..t4 */
    case 0x0C:            return 5;     /* read config block: ID blk */
    case 0x0D: case 0x0E: return 21;    /* config block: ID blk d0..d15, crc = block crc */
    case 0x30:            return 8;     /* status: ID inLo inHi outLo outHi */
    default:              return 4;     /* 00 CMD ID crc */
    }
}

/* ---------- helpers ---------- */

static int32_t since(uint32_t now, uint32_t t) { return (int32_t)(now - t); }

static void logf_(mio_core *c, const char *fmt, ...)
{
    char line[MIO_LINE_MAX];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(line, sizeof line, fmt, ap);
    va_end(ap);
    c->p.log(c->p.ctx, line);
}

static void hex(char *out, size_t size, const uint8_t *f, int n)
{
    size_t pos = 0;
    out[0] = 0;
    for (int i = 0; i < n && pos + 3 <= size; i++)
        pos += (size_t)snprintf(out + pos, size - pos, "%02x", f[i]);
}

static uint32_t rnd(mio_core *c)
{
    c->rnd = c->rnd * 1103515245u + 12345u;
    return c->rnd >> 16;
}

static void fmt_age(char *out, size_t size, int32_t ms)
{
    snprintf(out, size, "%ld.%lds", (long)(ms / 1000), (long)((ms % 1000) / 100));
}

/* ---------- received frames ---------- */

static void on_status(mio_core *c, const uint8_t *f, const char *h, uint32_t now)
{
    mio_dev *d = &c->dev[f[2]];
    const uint8_t *s = f + 3;
    if (d->lost) {
        logf_(c, "ev back d=%02x", f[2]);
        d->lost = 0;
    }
    if (!d->seen) {
        logf_(c, "rx %s status d=%02x in=%02x%02x out=%02x%02x first=1",
              h, f[2], s[1], s[0], s[3], s[2]);
    } else if (memcmp(d->st, s, 4)) {
        logf_(c, "rx %s status d=%02x in=%02x%02x out=%02x%02x din=%02x%02x dout=%02x%02x",
              h, f[2], s[1], s[0], s[3], s[2],
              s[1] ^ d->st[1], s[0] ^ d->st[0], s[3] ^ d->st[3], s[2] ^ d->st[2]);
    }
    d->seen = 1;
    memcpy(d->st, s, 4);
    d->last_ms = now;
}

static void on_frame(mio_core *c, const uint8_t *f, int n, uint32_t now)
{
    char h[MIO_FRAME_MAX * 2 + 1];
    hex(h, sizeof h, f, n);

    /* our own frame back unchanged: sent */
    if (c->echo_wait && n == c->q[c->q_head].n && !memcmp(f, c->q[c->q_head].f, (size_t)n)) {
        logf_(c, "tx %s ok try=%d src=%s", h, c->q_tries, c->q[c->q_head].src);
        c->echo_wait = 0;
        c->q_tries = 0;
        c->q_head = (c->q_head + 1) % MIO_QLEN;
        c->q_count--;
        return;
    }

    uint8_t cmd = f[1], id = f[2];
    if (mio_crc8(f + 1, n - 1) != 0) {
        logf_(c, "rx %s crcerr c=%02x d=%02x", h, cmd, id);
        return;
    }
    char data[40];
    switch (cmd) {
    case 0x30:
        on_status(c, f, h, now);
        return;
    case 0x05:
        logf_(c, "rx %s out_write d=%02x v=%02x%02x", h, id, f[4], f[3]);
        return;
    case 0x08:
        logf_(c, "rx %s io d=%02x v=%02x%02x", h, id, f[4], f[3]);
        return;
    case 0x09: case 0x0B:
        hex(data, sizeof data, f + 3, 5);
        logf_(c, "rx %s %s d=%02x t=%s", h, cmd == 0x09 ? "time_set" : "time", id, data);
        return;
    case 0x0C:
        logf_(c, "rx %s ee_get d=%02x blk=%x", h, id, f[3]);
        return;
    case 0x0D: case 0x0E:
        hex(data, sizeof data, f + 4, 16);
        logf_(c, "rx %s %s d=%02x blk=%x data=%s", h, cmd == 0x0D ? "ee_blk" : "ee_set",
              id, f[3], data);
        return;
    }
    if ((cmd & 0xF0) == 0x10 || (cmd & 0xF0) == 0x20) {
        logf_(c, "rx %s edge d=%02x i=%x e=%s", h, id, cmd & 0x0F,
              (cmd & 0xF0) == 0x10 ? "pos" : "neg");
        return;
    }
    logf_(c, "rx %s cmd c=%02x d=%02x", h, cmd, id);
}

static void drop_incomplete(mio_core *c)
{
    char h[MIO_FRAME_MAX * 2 + 1];
    hex(h, sizeof h, c->buf, c->have);
    logf_(c, "ev incomplete have=%d want=%d hex=%s", c->have, c->want, h);
    c->have = c->want = 0;
}

void mio_rx(mio_core *c, uint8_t b, uint32_t now)
{
    if (c->want && since(now, c->last_rx_ms) >= MIO_FRAME_GAP_MS)
        drop_incomplete(c);
    c->last_rx_ms = now;

    if (!c->want) {                         /* waiting for the start byte */
        if (b == 0x00) {
            c->buf[0] = 0;
            c->have = 1;
            c->want = 2;                    /* at least the command byte */
        }
        return;                             /* other bytes between frames: dropped */
    }
    if (c->have == 1) {                     /* command byte; 00 00 CMD: skip */
        if (b == 0x00)
            return;
        c->buf[1] = b;
        c->have = 2;
        c->want = mio_frame_len(b);
        return;
    }
    c->buf[c->have++] = b;
    if (c->have == c->want) {
        int n = c->have;
        c->have = c->want = 0;
        on_frame(c, c->buf, n, now);
    }
}

/* ---------- sending ---------- */

int mio_send(mio_core *c, const uint8_t *f, int n, const char *src)
{
    if (n < 3 || f[0] != 0x00 || f[1] == 0x00) {
        logf_(c, "ev senderr reason=frame src=%s", src);
        return -1;
    }
    if (n + 1 != mio_frame_len(f[1])) {
        logf_(c, "ev senderr reason=len c=%02x have=%d want=%d src=%s",
              f[1], n, mio_frame_len(f[1]) - 1, src);
        return -1;
    }
    if (c->q_count == MIO_QLEN) {
        logf_(c, "ev senderr reason=queue_full src=%s", src);
        return -1;
    }
    mio_txq *t = &c->q[(c->q_head + c->q_count) % MIO_QLEN];
    memcpy(t->f, f, (size_t)n);
    t->f[n] = mio_crc8(f + 1, n - 1);
    t->n = (uint8_t)(n + 1);
    snprintf(t->src, sizeof t->src, "%s", src);
    c->q_count++;
    return 0;
}

int mio_send_line(mio_core *c, const char *s, const char *src)
{
    uint8_t f[MIO_FRAME_MAX];
    int n = 0;
    const char *p = s;
    for (;;) {
        while (*p == ' ' || *p == '\t' || *p == '\r')
            p++;
        if (!*p || *p == '#')
            break;
        int v = 0, digits = 0;
        while (digits < 3) {
            char ch = *p;
            int d = ch >= '0' && ch <= '9' ? ch - '0' :
                    ch >= 'a' && ch <= 'f' ? ch - 'a' + 10 :
                    ch >= 'A' && ch <= 'F' ? ch - 'A' + 10 : -1;
            if (d < 0)
                break;
            v = v * 16 + d;
            digits++;
            p++;
        }
        if (digits == 0 || digits > 2 || (*p && *p != ' ' && *p != '\t' && *p != '\r' && *p != '#')
            || n >= MIO_FRAME_MAX - 1) {
            char clean[61];
            int k = 0;
            for (const char *q = s; *q && k < 60; q++)
                clean[k++] = (*q >= 0x20 && *q < 0x7f && *q != '"') ? *q : '?';
            clean[k] = 0;
            logf_(c, "ev senderr reason=syntax line=\"%s\" src=%s", clean, src);
            return -1;
        }
        f[n++] = (uint8_t)v;
    }
    if (n == 0)
        return 0;                           /* empty line or comment */
    return mio_send(c, f, n, src);
}

static int may_send(const mio_core *c, uint32_t now)
{
    if (!c->q_count || c->echo_wait || c->want)
        return 0;
    if (c->backoff && since(now, c->backoff_until) < 0)
        return 0;
    int32_t quiet = since(now, c->last_rx_ms);
    return quiet >= MIO_CS_MS && (quiet < MIO_SKIP_LO_MS || quiet >= MIO_SKIP_HI_MS);
}

/* 32-bit ms wrap after 49.7 days: keep every stored time within 2^31 ms of now */
#define MIO_OLD_MS 1000000000
static void keep_recent(uint32_t *t, uint32_t now)
{
    if (since(now, *t) > MIO_OLD_MS || since(now, *t) < -MIO_OLD_MS)
        *t = now - MIO_OLD_MS;
}

void mio_tick(mio_core *c, uint32_t now)
{
    if (c->want && since(now, c->last_rx_ms) >= MIO_FRAME_GAP_MS)
        drop_incomplete(c);
    keep_recent(&c->last_rx_ms, now);
    for (int i = 0; i < 256; i++)
        if (c->dev[i].seen)
            keep_recent(&c->dev[i].last_ms, now);
    /* deadlines lie at most 150 ms ahead: far ahead means long past */
    if (c->backoff && (since(now, c->backoff_until) >= 0 || since(now, c->backoff_until) < -MIO_OLD_MS))
        c->backoff = 0;

    if (c->echo_wait && (since(now, c->echo_deadline) >= 0 || since(now, c->echo_deadline) < -MIO_OLD_MS)) {   /* no correct echo */
        c->echo_wait = 0;
        if (c->q_tries >= MIO_SEND_TRIES) {
            char h[MIO_FRAME_MAX * 2 + 1];
            mio_txq *t = &c->q[c->q_head];
            hex(h, sizeof h, t->f, t->n);
            logf_(c, "tx %s fail tries=%d src=%s", h, c->q_tries, t->src);
            c->q_tries = 0;
            c->q_head = (c->q_head + 1) % MIO_QLEN;
            c->q_count--;
        } else {
            c->backoff_until = now + 10 + rnd(c) % 40;
            c->backoff = 1;
        }
    }
    if (may_send(c, now)) {
        mio_txq *t = &c->q[c->q_head];
        c->p.write(c->p.ctx, t->f, t->n);
        c->q_tries++;
        c->echo_wait = 1;
        c->echo_deadline = now + MIO_ECHO_MS;
    }

    for (int i = 0; i < 256; i++) {
        mio_dev *d = &c->dev[i];
        if (d->seen && !d->lost && since(now, d->last_ms) >= MIO_LOST_MS) {
            char age[16];
            fmt_age(age, sizeof age, since(now, d->last_ms));
            logf_(c, "ev lost d=%02x age=%s", i, age);
            d->lost = 1;
        }
    }
    if (since(now, c->snap_ms) >= MIO_SNAP_MS) {
        c->snap_ms = now;
        for (int i = 0; i < 256; i++) {
            mio_dev *d = &c->dev[i];
            if (!d->seen)
                continue;
            char age[16];
            fmt_age(age, sizeof age, since(now, d->last_ms));
            logf_(c, "snap d=%02x in=%02x%02x out=%02x%02x age=%s",
                  i, d->st[1], d->st[0], d->st[3], d->st[2], age);
        }
    }
}

int32_t mio_next_due(const mio_core *c, uint32_t now)
{
    int32_t due = 1000;                     /* lost/snapshot checks */
    if (c->want) {
        int32_t t = MIO_FRAME_GAP_MS - since(now, c->last_rx_ms);
        if (t < due) due = t;
    }
    if (c->echo_wait) {
        int32_t t = since(c->echo_deadline, now);
        if (t < due) due = t;
    } else if (c->q_count && !c->want) {    /* while receiving: frame gap above */
        int32_t t = c->backoff ? since(c->backoff_until, now) : 0;
        int32_t quiet = since(now, c->last_rx_ms);
        int32_t cs = quiet < MIO_CS_MS ? MIO_CS_MS - quiet :
                     quiet < MIO_SKIP_LO_MS ? 0 :
                     quiet < MIO_SKIP_HI_MS ? MIO_SKIP_HI_MS - quiet : 0;
        if (cs > t) t = cs;
        if (t < due) due = t;
    }
    return due < 0 ? 0 : due;
}

void mio_init(mio_core *c, const mio_platform *p, uint32_t seed, uint32_t now)
{
    memset(c, 0, sizeof *c);
    c->p = *p;
    c->rnd = seed ? seed : 1;
    c->snap_ms = now;
    c->last_rx_ms = now;                    /* start counts as bus activity: the first */
                                            /* frame also waits for carrier sense */
    logf_(c, "ev start ver=%s", MIO_VERSION);
}
