/*
 * multiIO bus core: portable C99, no allocation, no threads, no clock of its own.
 *
 * The platform feeds received bytes and the monotonic time in (mio_rx, mio_tick)
 * and gets everything out through two callbacks: bytes to send on the bus and log
 * lines (without timestamp; the platform adds it). The same core runs under
 * select() on Linux and in a task on the ESP32, and it can be tested with
 * recorded byte streams and simulated time.
 *
 * Protocol: firmware with a CRC in every frame (see README.md of the repository):
 *   00 CMD ID [data] crc,  CRC8 Dallas/Maxim over CMD..last data byte.
 */
#ifndef MIO_H
#define MIO_H

#include <stdint.h>

#define MIO_VERSION "0.1.0"

/* bus timing (ms) */
#define MIO_FRAME_GAP_MS   50   /* silence that drops an incomplete frame */
#define MIO_CS_MS          20   /* silence before we send (carrier sense) */
#define MIO_SKIP_LO_MS     50   /* no frame start between these: receivers drop */
#define MIO_SKIP_HI_MS     60   /*   incomplete frames / stop skipping payloads */
#define MIO_ECHO_MS       150   /* own frame must come back within (USB latency) */
#define MIO_SEND_TRIES      5
#define MIO_LOST_MS     30000   /* no status of a module that long: lost */
#define MIO_SNAP_MS   3600000   /* snapshot of all modules */

#define MIO_QLEN          128   /* send queue (frames) */
#define MIO_FRAME_MAX      21
#define MIO_LINE_MAX      200   /* log line without timestamp */

typedef struct {
    void *ctx;
    /* send bytes on the bus; the echo comes back through mio_rx */
    void (*write)(void *ctx, const uint8_t *buf, int n);
    /* one log line, without timestamp and newline */
    void (*log)(void *ctx, const char *line);
} mio_platform;

typedef struct {
    uint8_t  seen, lost;
    uint8_t  st[4];          /* inLo inHi outLo outHi of the last status */
    uint32_t last_ms;        /* time of the last status */
} mio_dev;

typedef struct {
    uint8_t  f[MIO_FRAME_MAX];
    uint8_t  n;
    char     src[12];
} mio_txq;

typedef struct {
    mio_platform p;
    uint32_t rnd;

    /* receiver */
    uint8_t  buf[MIO_FRAME_MAX];
    int      have, want;     /* want 0: waiting for a start byte */
    uint32_t last_rx_ms;
    int      rx_any;

    /* sender */
    mio_txq  q[MIO_QLEN];
    int      q_head, q_count, q_tries;
    int      echo_wait;
    uint32_t echo_deadline, backoff_until;

    /* modules */
    mio_dev  dev[256];
    uint32_t snap_ms;
    int      started;
} mio_core;

void mio_init(mio_core *c, const mio_platform *p, uint32_t seed, uint32_t now_ms);
void mio_rx(mio_core *c, uint8_t b, uint32_t now_ms);
void mio_tick(mio_core *c, uint32_t now_ms);
/* ms until mio_tick is needed again (0..1000) */
int32_t mio_next_due(const mio_core *c, uint32_t now_ms);

/* queue a frame given without crc ("00 7F 02"); the crc is appended.
 * Returns 0, or -1 (the reason is logged as "ev senderr"). */
int mio_send(mio_core *c, const uint8_t *f, int n, const char *src);
int mio_send_line(mio_core *c, const char *line, const char *src);

/* protocol helpers */
uint8_t mio_crc8(const uint8_t *p, int n);
int     mio_frame_len(uint8_t cmd);       /* with crc */

#endif
