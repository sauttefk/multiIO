/*
   Harald Milz (hm@seneca.muc.de)

   (c) 1996 Harald Milz

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2, or (at your option)
   any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License
   along with this program; if not, write to the Free Software
   Foundation, Inc., 675 Mass Ave, Cambridge, MA 02139, USA.

*/

#include <unistd.h>
#include <stdio.h>
#include <fcntl.h>
#include <string.h>
#include <sys/types.h>
#include <sys/time.h>
#include <syslog.h>
#include <signal.h>
#include <stdlib.h>
#include <time.h>
#include <errno.h>
#include <stdarg.h>
#include <sys/stat.h>
#include "config.h"
#include "version.h"

/*
 * select which terminal handling to use (currently only SysV variants)
 */
#if defined(HAVE_TERMIOS)
#include <termios.h>
#define TTY_GETATTR(_FD_, _ARG_) tcgetattr((_FD_), (_ARG_))
#define TTY_SETATTR(_FD_, _ARG_) tcsetattr((_FD_), TCSANOW, (_ARG_))
#endif

#if defined(HAVE_TERMIO)
#include <termio.h>
#include <sys/ioctl.h>
#define TTY_GETATTR(_FD_, _ARG_) ioctl((_FD_), TCGETA, (_ARG_))
#define TTY_SETATTR(_FD_, _ARG_) ioctl((_FD_), TCSETAW, (_ARG_))
#endif

#ifndef TTY_GETATTR
MUST DEFINE ONE OF "HAVE_TERMIOS" or "HAVE_TERMIO"
#endif

#define LINELEN 260
//#define DEFTTY  "/dev/ttyUSB1"
#define DEFTTY  "/dev/ttyHomecontrol"
#define DEFBPS  B38400
#define DEFLOG  "/var/log/homecontrol.log"

/*
 * multiIO bus frames: 00 CMD ID [data]. The length depends on the command.
 *
 * Default: protocol of the firmware currently in the house.
 * -DPROTO_V2: firmware with config blocks (CMDCGACK/CMDCSET 21 bytes) and
 *             status frames 00 30 ID inLo inHi outLo outHi (sent every 10 s
 *             and on change; logged only when they differ from the last one
 *             of that device).
 * -DPROTO_CRC: firmware with a crc byte at the end of every frame (CRC8
 *             Dallas/Maxim over CMD..last byte; implies PROTO_V2). For 0D/0E
 *             the block crc is that crc, so they stay 21 bytes. Frames with
 *             a wrong crc are logged as CRCERR and not evaluated.
 */
#ifdef PROTO_CRC
#ifndef PROTO_V2
#define PROTO_V2
#endif
#endif
#define FRAME_GAP_MS 50     // a silence this long drops an incomplete frame

static int frame_len_base (unsigned char cmd);

static int frame_len (unsigned char cmd) {
#ifdef PROTO_CRC
  if (cmd != 0x0D && cmd != 0x0E) {
    return frame_len_base (cmd) + 1;
  }
#endif
  return frame_len_base (cmd);
}

#ifdef PROTO_CRC
static unsigned char crc8 (const unsigned char *p, int n) {
  unsigned char c = 0;
  int i;
  while (n-- > 0) {
    c ^= *p++;
    for (i = 0; i < 8; i++) {
      c = (c & 1) ? (c >> 1) ^ 0x8C : c >> 1;
    }
  }
  return c;
}
#endif

static int frame_len_base (unsigned char cmd) {
  switch (cmd) {
    case 0x05:              // write outputs:      00 05 ID lo hi
    case 0x08:              // read inputs answer: 00 08 ID lo hi
      return 5;
    case 0x09:              // write time:         00 09 ID t0..t4
    case 0x0B:              // read time answer:   00 0B ID t0..t4
      return 8;
#ifdef PROTO_V2
    case 0x0C:              // read config block:  00 0C ID blk
      return 4;
    case 0x0D:              // config block answer 00 0D ID blk d0..d15 crc
    case 0x0E:              // write config block  00 0E ID blk d0..d15 crc
      return 21;
    case 0x30:              // status:             00 30 ID inLo inHi outLo outHi
      return 7;
#else
    case 0x0D:              // config dump: 00 0D ID + eeprom bytes 1..255
      return 258;
#endif
    default:
      return 3;
  }
}

void usage (char *prog) {
  printf ("usage: %s [ -V ] [ -s ] [ -l <logfile> ] [ -f <device> ] [ -q <fifo> ]\n", prog);
  printf ("\tdefault device: "DEFTTY"\n");
  printf ("\t-f <device>\tread from <device> (a plain file is replayed, for tests)\n");
  printf ("\t-l <logfile>\tuse specified <logfile>\n");
  printf ("\t-s\tuse syslog instead of logfile\n");
  printf ("\t-q <fifo>\tsend frames written to <fifo> (one per line, hex, without crc)\n");
  printf ("\t-V\tprint version and exit\n");
}


/* must be global variables */
char lock[80] = LOCKPATH;
int fd;
int use_syslog = 0; /* default: use logfile */

void closefiles () {
  signal (SIGTERM, SIG_IGN);
  signal (SIGHUP, SIG_IGN);
  signal (SIGINT, SIG_IGN);
  signal (SIGQUIT, SIG_IGN);
  if (use_syslog) {
    syslog (LOG_INFO, "caught signal, exiting");
    closelog();
  } else {
    close (fd);
  }
  unlink (lock);
  exit (0);
}

void copyright (char *prog) {
  printf ("%s ver %s\n", prog, VERSION);
  printf ("Copyright (c) 1996 Harald Milz (hm@seneca.muc.de)\n");
  exit (0);
}

static void fail (const char *msg) {
  fprintf (stderr, "%s\n", msg);
  if (use_syslog) {
    syslog (LOG_ERR, "%s", msg);
  }
  unlink (lock);
  exit (2);
}

static long long now_ms (void);
static long long last_rx_ms;

/*
 * Read one byte. Returns 1, or 0 if nothing came within timeout_ms
 * (timeout_ms < 0: wait forever). At the end of a replayed file, or on a
 * read error, the program ends.
 */
static int read_byte (unsigned char *b, int timeout_ms) {
  fd_set fds;
  struct timeval tv;
  int r;

  for (;;) {
    FD_ZERO (&fds);
    FD_SET (fd, &fds);
    tv.tv_sec = timeout_ms / 1000;
    tv.tv_usec = (timeout_ms % 1000) * 1000;
    r = select (fd + 1, &fds, NULL, NULL, timeout_ms < 0 ? NULL : &tv);
    if (r < 0) {
      if (errno == EINTR) continue;
      fail ("select failed");
    }
    if (r == 0) return 0;
    r = read (fd, b, 1);
    if (r == 1) {
      last_rx_ms = now_ms ();
      return 1;
    }
    if (r < 0 && (errno == EINTR || errno == EAGAIN)) continue;
    if (r == 0) {
      fprintf (stderr, "end of input\n");
      unlink (lock);
      exit (0);
    }
    fail ("unable to read from tty");
  }
}

static void log_line (const char *logf, const char *line) {
  FILE *logfile;

  if (use_syslog) {
    syslog (LOG_INFO, "%s", line);
    return;
  }
  printf ("%s\n", line);
  if ((logfile = fopen (logf, "a")) != NULL) {
    fprintf (logfile, "%s\n", line);
    fclose (logfile);
  }
}

/*
 * Sending (option -q FIFO). Other programs write one frame per line into the
 * FIFO: hex bytes without crc, e.g. "00 7F 02". The logger owns the bus: it
 * sends one frame at a time after the bus has been silent for CS_MS (and
 * appends the crc with PROTO_CRC). The frame must come back unchanged as its
 * own echo within ECHO_MS, otherwise it is sent again after a random backoff,
 * at most SEND_TRIES times; then it is dropped and logged as SENDFAIL. The
 * echo itself is logged like any other frame.
 */
#define QLEN 128
#define QFRAME 32
#define CS_MS 20            // below the modules' frame timeout (50 ms)
#define ECHO_MS 150         // includes USB latency of the adapter
#define SEND_TRIES 5

static const char *log_path;
static int fifo_fd = -1;
static unsigned char q_buf[QLEN][QFRAME];
static int q_len[QLEN];
static int q_head, q_count, q_tries;
static long long echo_deadline;     // ms; 0: no echo awaited
static long long backoff_until;
static char fifo_line[256];
static int fifo_line_len;

static long long now_ms (void) {
  struct timespec ts;
  clock_gettime (CLOCK_MONOTONIC, &ts);
  return (long long) ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void log_event (const char *fmt, ...) {
  char datestr[80], msg[400], line[500];
  time_t ltime = time (NULL);
  va_list ap;

  strftime (datestr, sizeof (datestr), "%F %H:%M:%S", localtime (&ltime));
  va_start (ap, fmt);
  vsnprintf (msg, sizeof (msg), fmt, ap);
  va_end (ap);
  snprintf (line, sizeof (line), "%s: %s", datestr, msg);
  log_line (log_path, line);
}

static void hexstr (char *out, size_t size, const unsigned char *f, int n) {
  int i;
  size_t pos = 0;
  out[0] = 0;
  for (i = 0; i < n && pos + 4 < size; i++) {
    pos += snprintf (out + pos, size - pos, i ? " %02x" : "%02x", f[i]);
  }
}

static void enqueue_line (char *s) {
  unsigned char f[QFRAME];
  int n = 0;
  char *p = s, *end;

  for (;;) {
    while (*p == ' ' || *p == '\t' || *p == '\r') p++;
    if (!*p || *p == '#') break;
    long v = strtol (p, &end, 16);
    if (end == p || v < 0 || v > 255 || n >= QFRAME - 1) {
      log_event ("SENDERR bad line: %.60s", s);
      return;
    }
    f[n++] = (unsigned char) v;
    p = end;
  }
  if (n == 0) return;                       // empty line or comment
  if (n < 3 || f[0] != 0x00 || f[1] == 0x00) {
    log_event ("SENDERR bad frame: %.60s", s);
    return;
  }
#ifdef PROTO_CRC
  f[n] = crc8 (f + 1, n - 1);
  n++;
#endif
  if (n != frame_len (f[1])) {
    log_event ("SENDERR C%02x: %d bytes, expected %d", f[1], n, frame_len (f[1]));
    return;
  }
  if (q_count == QLEN) {
    log_event ("SENDERR queue full");
    return;
  }
  int t = (q_head + q_count) % QLEN;
  memcpy (q_buf[t], f, n);
  q_len[t] = n;
  q_count++;
}

static void read_fifo (void) {
  char chunk[256];
  int r, i;

  while ((r = read (fifo_fd, chunk, sizeof (chunk))) > 0) {
    for (i = 0; i < r; i++) {
      if (chunk[i] == '\n') {
        fifo_line[fifo_line_len] = 0;
        enqueue_line (fifo_line);
        fifo_line_len = 0;
      } else if (fifo_line_len < (int) sizeof (fifo_line) - 1) {
        fifo_line[fifo_line_len++] = chunk[i];
      }
    }
  }
}

static void q_pop (void) {
  q_head = (q_head + 1) % QLEN;
  q_count--;
  q_tries = 0;
  echo_deadline = 0;
}

// a complete frame was received: is it the echo of the frame being sent?
static void check_echo (const unsigned char *f, int n) {
  if (echo_deadline && n == q_len[q_head] && !memcmp (f, q_buf[q_head], n)) {
    q_pop ();
  }
}

static void send_tick (long long t) {
  if (echo_deadline && t >= echo_deadline) {      // no correct echo
    echo_deadline = 0;
    if (q_tries >= SEND_TRIES) {
      char h[QFRAME * 3 + 1];
      hexstr (h, sizeof (h), q_buf[q_head], q_len[q_head]);
      log_event ("SENDFAIL %s", h);
      q_pop ();
    } else {
      backoff_until = t + 10 + rand () % 40;
    }
  }
  if (q_count && !echo_deadline && t >= backoff_until && t - last_rx_ms >= CS_MS) {
    if (write (fd, q_buf[q_head], q_len[q_head]) != q_len[q_head]) {
      fail ("unable to write to tty");
    }
    q_tries++;
    echo_deadline = t + ECHO_MS;
  }
}

/*
 * Wait for a start byte (other bytes between frames are dropped). With -q
 * the FIFO is read meanwhile and queued frames are sent on a silent bus.
 */
static void wait_start (unsigned char *b) {
  fd_set fds;
  struct timeval tv;
  int r, maxfd;
  long long t, due;

  for (;;) {
    t = now_ms ();
    if (fifo_fd >= 0) {
      send_tick (t);
    }
    due = -1;
    if (echo_deadline) {
      due = echo_deadline;
    } else if (q_count) {
      due = last_rx_ms + CS_MS > backoff_until ? last_rx_ms + CS_MS : backoff_until;
    }
    FD_ZERO (&fds);
    FD_SET (fd, &fds);
    maxfd = fd;
    if (fifo_fd >= 0) {
      FD_SET (fifo_fd, &fds);
      if (fifo_fd > maxfd) maxfd = fifo_fd;
    }
    if (due >= 0) {
      long long ms = due > t ? due - t : 0;
      tv.tv_sec = ms / 1000;
      tv.tv_usec = (ms % 1000) * 1000;
    }
    r = select (maxfd + 1, &fds, NULL, NULL, due >= 0 ? &tv : NULL);
    if (r < 0) {
      if (errno == EINTR) continue;
      fail ("select failed");
    }
    if (r == 0) continue;
    if (fifo_fd >= 0 && FD_ISSET (fifo_fd, &fds)) {
      read_fifo ();
    }
    if (FD_ISSET (fd, &fds)) {
      r = read (fd, b, 1);
      if (r == 1) {
        last_rx_ms = now_ms ();
        if (*b == 0x00) return;
        continue;
      }
      if (r < 0 && (errno == EINTR || errno == EAGAIN)) continue;
      if (r == 0) {
        fprintf (stderr, "end of input\n");
        unlink (lock);
        exit (0);
      }
      fail ("unable to read from tty");
    }
  }
}


int main (int argc, char **argv) {

#if defined(HAVE_TERMIOS) || defined(STREAM)
      	struct termios term;
#endif
#if defined(HAVE_TERMIO) || defined(HAVE_SYSV_TTYS)
  struct termio term;
#endif
  unsigned char buf[LINELEN];
  char device[LINELEN] = DEFTTY;
  char logf[LINELEN] = DEFLOG;
  char fifo[LINELEN] = "";
  char proc[21];
  int pid;
  FILE *lockfile;
  FILE *logfile;
  FILE *procfile;
  int c;
  char *s;
  char *program = argv[0];
  time_t ltime;
  char datestr[80];
#ifdef PROTO_V2
  static unsigned char st_seen[256];
  static unsigned char st_last[256][4];
#endif

  // remove the dirpath from the program name
  if ((s = strrchr (program, '/'))) {
    program = ++s;
  }

  while ((c = getopt (argc, argv, "f:l:q:tsV")) != -1) {
    switch (c) {
      case 'q':
        snprintf (fifo, sizeof (fifo), "%s", optarg);
        break;
      case 'f':
        snprintf (device, sizeof (device), "%s", optarg);
        break;
      case 'V':
        copyright(program);
        break;
      case 's':
        use_syslog = 1;
        break;
      case 'l':
        snprintf (logf, sizeof (logf), "%s", optarg);
        use_syslog = 0;
        break;
      default:
        usage (program);
        exit (1);
        break;
    }
  }

  log_path = logf;
  if (use_syslog) {
    openlog (program, LOG_PID, LOG_LOCAL5);
  } else {
    if ((logfile = fopen (logf, "a")) == NULL) {
      fprintf (stderr, "cannot open %s for logging\n", logf);
      perror ("fopen");
      exit (1);
    }
    fclose (logfile);
  }

  // check for a valid UUCP lock file
  s = strrchr (device, '/');
  s = s ? s + 1 : device;
  if (strlen (lock) + strlen (s) + 7 > sizeof (lock)) {
    fprintf (stderr, "device name too long: %s\n", device);
    exit (1);
  }
  strcat (lock, "/LCK..");
  strcat (lock, s);
  if ((lockfile = fopen (lock, "r")) != NULL ) { // does exist
    if (fscanf (lockfile, "%11d", &pid) != 1) {
      fprintf (stderr, "unable to read from lockfile: %s\n", lock);
      if (use_syslog) {
        syslog (LOG_ERR, "unable to read from lockfile: %s", lock);
      }
      fclose (lockfile);
      exit (2);
    }

    snprintf (proc, sizeof (proc), "/proc/%d/cmdline", pid);
    if ((procfile = fopen (proc, "r")) == NULL) { // process doesn't exist
      fprintf (stderr, "stale lockfile exists: %s, pid %d\n", lock, pid);
      if (use_syslog) {
        syslog (LOG_ERR, "stale lockfile exists: %s, pid %d", lock, pid);
      }
      fclose (lockfile);
      unlink (lock);
    } else {
      fprintf (stderr, "valid lockfile exists: %s, pid %d\n", lock, pid);
      if (use_syslog) {
        syslog (LOG_ERR, "valid lockfile exists: %s, pid %d", lock, pid);
      }
      fclose (procfile);
      fclose (lockfile);
      exit (2);
    }
  }

  // create new PID file
  if ((lockfile = fopen (lock, "w")) == NULL) {
    fprintf (stderr, "cannot create lockfile %s\n", lock);
    exit (2);
  }
  fprintf (lockfile, "%11d", getpid());
  fclose (lockfile);

  // open the serial device
  if ((fd = open (device, (fifo[0] ? O_RDWR : O_RDONLY) | O_NDELAY)) == -1) {
    if (use_syslog) {
      syslog (LOG_ERR, "cannot open %s", device);
    }
    fprintf (stderr, "cannot open %s\n", device);
    perror ("open");
    unlink (lock);
    exit (1);
  }
  fcntl (fd, F_SETFL, 0);           // blocking again (clears O_NDELAY)

  if (fifo[0]) {
    struct stat st;
    if (mkfifo (fifo, 0600) == -1 && errno != EEXIST) {
      perror ("mkfifo");
      unlink (lock);
      exit (1);
    }
    if (stat (fifo, &st) == -1 || !S_ISFIFO (st.st_mode)) {
      fprintf (stderr, "%s is not a fifo\n", fifo);
      unlink (lock);
      exit (1);
    }
    // read and write: the fifo never reports end of file when writers close
    if ((fifo_fd = open (fifo, O_RDWR | O_NONBLOCK)) == -1) {
      perror ("open fifo");
      unlink (lock);
      exit (1);
    }
    srand ((unsigned) getpid ());
  }
  if (use_syslog) {
    syslog (LOG_INFO, "startup, logging from %s into %s\n", device, logf);
  } else {
    fprintf (stderr, "startup, reading from %s into %s\n", device, logf);
  }

  //*** setup TTY (38400 bps, 8N1); a plain file (replay) is read as is ***//
  if (isatty (fd)) {
    if (TTY_GETATTR(fd,  &term) == -1) {
      if (use_syslog) {
        syslog (LOG_ERR, "error in tcgetattr");
      }
      perror("tcgetattr");
      exit(1);
    }

    memset(term.c_cc, 0, sizeof(term.c_cc));
    term.c_cc[VMIN] = 1; // read ONE character
    term.c_cc[VTIME] = 5; //read timeout 5/10 sec
    term.c_cflag = DEFBPS|CS8|CREAD|CLOCAL|CRTSCTS;
    if (fifo[0]) {
      term.c_cflag &= ~CRTSCTS;     // sending: no RTS/CTS handshake on RS485
    }
    term.c_iflag = IGNBRK;
    term.c_oflag = 0;
    term.c_lflag = 0;

    if (TTY_SETATTR(fd, &term) == -1) {
      if (use_syslog) {
        syslog (LOG_ERR, "error in tcsetattr");
      }
      perror("tcsetattr");
      exit(1);
    }
  }

  signal (SIGTERM, closefiles);
  signal (SIGHUP, closefiles);
  signal (SIGINT, closefiles);
  signal (SIGQUIT, closefiles);

  // endless loop: one frame per pass

  while (1) {
    int len, n;
    unsigned char b;

    // wait for the start byte (and send queued frames meanwhile)
    wait_start (&b);
    buf[0] = 0x00;

    // command byte; further start bytes are skipped (00 00 CMD ID)
    int got;
    while ((got = read_byte (&b, FRAME_GAP_MS)) && b == 0x00)
      ;
    if (!got) {
      continue;             // silence after a lone start byte: no frame
    }
    buf[1] = b;

    // the rest of the frame; a long silence drops it
    len = frame_len (buf[1]);
    for (n = 2; n < len; n++) {
      if (!read_byte (&buf[n], FRAME_GAP_MS)) {
        break;
      }
    }
    if (n < len) {
      printf ("incomplete frame (%d of %d bytes) dropped\n", n, len);
      continue;
    }
    check_echo (buf, len);

    unsigned char device = *(buf + 2);
    unsigned char input = *(buf + 1) & 0x0f;
    unsigned char state = (*(buf + 1) >> 4) & 0x0f;

    unsigned int i;

    printf ("%d:", len);
    for (i = 0; i < 10 && i < (unsigned) len; i++) {
      printf (" %02x", *(buf + i));
    }

    printf (" - D%02x I%1x S%1x", device, input, state);
    printf ("\n");

    ltime = time(NULL);  // get current calendar time
    strftime(datestr, 80, "%F %H:%M:%S", localtime(&ltime));

    char output[1000] = "";

#ifdef PROTO_CRC
    if (crc8 (buf + 1, len - 1) != 0) {   // over CMD..crc the result is 0
      snprintf (output, sizeof (output), "%s: %d CRCERR D%02x C%02x", datestr, len, device, buf[1]);
      log_line (logf, output);
      continue;
    }
#endif

#ifdef PROTO_V2
    if (buf[1] == 0x30) {   // status: only log a change
      if (st_seen[device] && !memcmp (st_last[device], buf + 3, 4)) {
        continue;
      }
      st_seen[device] = 1;
      memcpy (st_last[device], buf + 3, 4);
      snprintf (output, sizeof (output), "%s: %d STATUS D%02x in=%02x%02x out=%02x%02x",
                datestr, len, device, buf[4], buf[3], buf[6], buf[5]);
      log_line (logf, output);
      continue;
    }
#endif

    switch (state) {
      case 0x01:
        snprintf (output, sizeof (output), "%s: %d %s D%02x I%1x", datestr, len, "CMDPEDGE", device, input);
        break;
      case 0x02:
        snprintf (output, sizeof (output), "%s: %d %s D%02x I%1x", datestr, len, "CMDNEDGE", device, input);
        break;
      default:
        snprintf (output, sizeof (output), "%s: %d S%1x D%02x I%1x", datestr, len, state, device, input);
    }
    log_line (logf, output);
  }  // while (1)

 // NEVER REACHED

} // main ()
