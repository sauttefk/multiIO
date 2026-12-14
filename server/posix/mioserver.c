/*
 * mioserver: multiIO bus logger and sender for Linux (POSIX).
 *
 *   mioserver [-f device] [-d logdir] [-q fifo] [-L lockdir] [-o]
 *
 * -f  serial device (default /dev/ttyHomecontrol). A file or FIFO is read as a
 *     recorded byte stream (tests); nothing is sent then.
 * -d  log directory (default /var/log/multiio): one file per UTC day,
 *     bus-YYYY-MM-DD.log, kept without limit.
 * -q  FIFO for frames to send, one per line in hex without crc ("00 7F 02").
 * -L  directory of the UUCP lock file (default /var/lock).
 * -o  also print every log line on stdout.
 *
 * Only this process uses the serial port (lock file): it owns the bus.
 */
#define _DEFAULT_SOURCE
#include "../core/mio.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <linux/serial.h>
#include <sys/ioctl.h>
#endif

static const char *logdir = "/var/log/multiio";
static int to_stdout, log_err;
static int tty_fd = -1, is_tty;
static char lockpath[512];
static volatile sig_atomic_t stop;
static mio_core core;

static uint32_t mono_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint32_t)((uint64_t)ts.tv_sec * 1000u + (uint64_t)ts.tv_nsec / 1000000u);
}

static void log_cb(void *ctx, const char *line)
{
    (void)ctx;
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    struct tm tm;
    gmtime_r(&ts.tv_sec, &tm);
    char stamp[96], path[600];
    if (tm.tm_year + 1900 >= 2025) {
        snprintf(stamp, sizeof stamp, "%04d-%02d-%02dT%02d:%02d:%02d.%03ldZ",
                 tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday, tm.tm_hour, tm.tm_min,
                 tm.tm_sec, (long)(ts.tv_nsec / 1000000));
        snprintf(path, sizeof path, "%s/bus-%04d-%02d-%02d.log", logdir,
                 tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday);
    } else {                                /* clock not set */
        snprintf(stamp, sizeof stamp, "unsync up=%lu", (unsigned long)mono_ms());
        snprintf(path, sizeof path, "%s/bus-unsync.log", logdir);
    }
    if (to_stdout) {
        printf("%s %s\n", stamp, line);
        fflush(stdout);
    }
    int fd = open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0640);
    int ok = 0;
    if (fd >= 0) {
        char out[MIO_LINE_MAX + 64];
        int n = snprintf(out, sizeof out, "%s %s\n", stamp, line);
        if (n > (int)sizeof out - 1)
            n = (int)sizeof out - 1;
        ok = write(fd, out, (size_t)n) == n;
        close(fd);
    }
    if (ok)
        log_err = 0;
    else if (!log_err) {                    /* report once, until a write works again */
        fprintf(stderr, "cannot write log %s: %s\n", path, strerror(errno));
        log_err = 1;
    }
}

static void write_cb(void *ctx, const uint8_t *buf, int n)
{
    (void)ctx;
    if (!is_tty)
        return;                             /* replay: nothing is sent */
    while (n > 0) {
        ssize_t r = write(tty_fd, buf, (size_t)n);
        if (r < 0) {
            if (errno == EINTR || errno == EAGAIN)
                continue;
            return;                         /* missing echo will report it */
        }
        buf += r;
        n -= (int)r;
    }
}

static void on_signal(int s) { (void)s; stop = 1; }

static int take_lock(const char *lockdir, const char *device)
{
    const char *base = strrchr(device, '/');
    base = base ? base + 1 : device;
    snprintf(lockpath, sizeof lockpath, "%s/LCK..%s", lockdir, base);
    int fd = open(lockpath, O_RDONLY);
    if (fd >= 0) {
        char b[32] = {0};
        ssize_t r = read(fd, b, sizeof b - 1);
        close(fd);
        long pid = r > 0 ? strtol(b, NULL, 10) : 0;
        if (pid > 0 && (kill((pid_t)pid, 0) == 0 || errno == EPERM)) {
            fprintf(stderr, "device %s in use by pid %ld (%s)\n", device, pid, lockpath);
            return -1;
        }
        unlink(lockpath);                   /* stale */
    }
    fd = open(lockpath, O_WRONLY | O_CREAT | O_EXCL, 0644);
    if (fd < 0) {
        fprintf(stderr, "cannot create lock %s: %s\n", lockpath, strerror(errno));
        return -1;
    }
    char b[16];
    int n = snprintf(b, sizeof b, "%10ld\n", (long)getpid());
    if (write(fd, b, (size_t)n) < 0) { /* checked by the next start */ }
    close(fd);
    return 0;
}

static int open_bus(const char *device)
{
    struct stat sb;
    if (stat(device, &sb) < 0)
        return -1;
    is_tty = S_ISCHR(sb.st_mode);
    if (!is_tty)                            /* recorded byte stream in a file */
        return open(device, O_RDONLY | O_CLOEXEC);
    int fd = open(device, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0)
        return -1;
    if (!isatty(fd)) {
        errno = ENOTTY;
        return -1;
    }
    struct termios t;
    if (tcgetattr(fd, &t) < 0)
        return -1;
    cfmakeraw(&t);
    cfsetispeed(&t, B38400);
    cfsetospeed(&t, B38400);
    t.c_cflag |= CLOCAL | CREAD;
    t.c_cflag &= ~(tcflag_t)(CSTOPB | PARENB | CRTSCTS);
    t.c_cc[VMIN] = 0;
    t.c_cc[VTIME] = 0;
    if (tcsetattr(fd, TCSANOW, &t) < 0)
        return -1;
#ifdef __linux__
    struct serial_struct ss;                /* FTDI: 1 ms instead of 16 ms latency */
    if (ioctl(fd, TIOCGSERIAL, &ss) == 0) {
        ss.flags |= ASYNC_LOW_LATENCY;
        if (ioctl(fd, TIOCSSERIAL, &ss) != 0)
            fprintf(stderr, "low latency mode not set: %s\n", strerror(errno));
    }
#endif
    tcflush(fd, TCIOFLUSH);
    return fd;
}

static int open_fifo(const char *path)
{
    struct stat st;
    if (mkfifo(path, 0600) < 0 && errno != EEXIST)
        return -1;
    if (lstat(path, &st) < 0 || !S_ISFIFO(st.st_mode) || st.st_uid != geteuid()
        || (st.st_mode & 0077)) {
        fprintf(stderr, "%s: not a fifo of ours with mode 0600\n", path);
        return -1;
    }
    /* read and write: no end of file when writers close */
    return open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC);
}

int main(int argc, char **argv)
{
    const char *device = "/dev/ttyHomecontrol", *fifo = NULL, *lockdir = "/var/lock";
    int opt;
    while ((opt = getopt(argc, argv, "f:d:q:L:oV")) != -1) {
        switch (opt) {
        case 'f': device = optarg; break;
        case 'd': logdir = optarg; break;
        case 'q': fifo = optarg; break;
        case 'L': lockdir = optarg; break;
        case 'o': to_stdout = 1; break;
        case 'V': printf("mioserver %s\n", MIO_VERSION); return 0;
        default:
            fprintf(stderr, "usage: %s [-f device] [-d logdir] [-q fifo] [-L lockdir] [-o]\n",
                    argv[0]);
            return 1;
        }
    }
    if (mkdir(logdir, 0750) < 0 && errno != EEXIST) {
        fprintf(stderr, "cannot create %s: %s\n", logdir, strerror(errno));
        return 1;
    }
    if (take_lock(lockdir, device) < 0)
        return 2;
    tty_fd = open_bus(device);
    if (tty_fd < 0) {
        fprintf(stderr, "cannot open %s: %s\n", device, strerror(errno));
        unlink(lockpath);
        return 1;
    }
    int fifo_fd = -1;
    if (fifo && (fifo_fd = open_fifo(fifo)) < 0) {
        unlink(lockpath);
        return 1;
    }

    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_signal;
    sigaction(SIGTERM, &sa, NULL);
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGHUP, &sa, NULL);
    signal(SIGPIPE, SIG_IGN);

    mio_platform p = { NULL, write_cb, log_cb };
    mio_init(&core, &p, (uint32_t)getpid() ^ mono_ms(), mono_ms());

    char line[256];
    int line_len = 0, status = 0;
    while (!stop) {
        uint32_t now = mono_ms();
        mio_tick(&core, now);
        int32_t due = mio_next_due(&core, now);
        fd_set rd;
        FD_ZERO(&rd);
        FD_SET(tty_fd, &rd);
        int maxfd = tty_fd;
        if (fifo_fd >= 0) {
            FD_SET(fifo_fd, &rd);
            if (fifo_fd > maxfd) maxfd = fifo_fd;
        }
        struct timeval tv = { due / 1000, (due % 1000) * 1000 };
        int r = select(maxfd + 1, &rd, NULL, NULL, &tv);
        if (r < 0) {
            if (errno == EINTR) continue;
            perror("select");
            status = 1;
            break;
        }
        if (r == 0)
            continue;
        if (FD_ISSET(tty_fd, &rd)) {
            uint8_t b[64];
            ssize_t n = read(tty_fd, b, sizeof b);
            if (n == 0 && !is_tty)
                break;                      /* end of a recorded stream */
            if (n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR)) {
                /* readable but no data, or EIO: adapter unplugged */
                char msg[80];
                snprintf(msg, sizeof msg, "ev busgone err=%s", n == 0 ? "eof" : strerror(errno));
                for (char *q = msg; *q; q++)
                    if (*q == ' ' && q > msg + 11) *q = '_';
                core.p.log(core.p.ctx, msg);
                status = 1;
                break;
            }
            now = mono_ms();
            for (ssize_t i = 0; i < n; i++)
                mio_rx(&core, b[i], now);
        }
        if (fifo_fd >= 0 && FD_ISSET(fifo_fd, &rd)) {
            char b[256];
            ssize_t n;
            while ((n = read(fifo_fd, b, sizeof b)) > 0) {
                for (ssize_t i = 0; i < n; i++) {
                    if (b[i] == '\n') {
                        line[line_len] = 0;
                        mio_send_line(&core, line, "fifo");
                        line_len = 0;
                    } else if (line_len < (int)sizeof line - 1) {
                        line[line_len++] = b[i];
                    }
                }
            }
        }
    }
    /* recorded stream: let pending timeouts (incomplete frame) run out */
    if (!is_tty && !stop) {
        uint32_t end = mono_ms() + MIO_FRAME_GAP_MS + 1;
        mio_tick(&core, end);
    }
    core.p.log(core.p.ctx, "ev stop");
    unlink(lockpath);
    return status;
}
