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

void usage (char *prog) {
  printf ("usage: %s [ -V ] [ -s ] [ -l <logfile> ] [ -f <device> ]\n", prog);
  printf ("\tdefault device: "DEFTTY"\n");
  printf ("\t-l <logfile>\tuse specified <logfile>\n");
  printf ("\t-s\tuse syslog instead of logfile\n");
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
  char proc[21];
  int pid;
  FILE *lockfile;
  FILE *logfile;
  FILE *procfile;
  fd_set fds;
  char c;
  char *s;
  char *program = argv[0];
  time_t ltime;
  char datestr[80];

  // remove the dirpath from the program name
  if ((s = strrchr (program, '/'))) {
    program = ++s;
  }

  while ((c = getopt (argc, argv, "f:l:tsV")) != -1) {
    switch (c) {
      case 'f':
        strcpy (device, optarg);
        break;
      case 'V':
        copyright(program);
        break;
      case 's':
        use_syslog = 1;
        break;
      case 'l':
        strcpy (logf, optarg);
        use_syslog = 0;
        break;
      default:
        printf ("found %i\n", c);
        usage (program);
        exit (1);
        break;
    }
  }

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
  s++;
  strcat (lock, "/LCK..");
  strcat (lock, s);
  if ((lockfile = fopen (lock, "r")) != NULL ) { // does exist
    if (!fscanf (lockfile, "%11d", &pid)) {
      fprintf (stderr, "unable to read from lockfile: %s, pid %d\n", lock, pid);
      if (use_syslog) {
        syslog (LOG_ERR, "unable to read from lockfiles: %s, pid %d", lock, pid);
      }
      fclose (lockfile);
      exit (2);
    }

    sprintf (proc, "/proc/%d/cmdline", pid);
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
      fclose (lockfile);
      exit (2);
    }
  }

  // create new PID file
  lockfile = fopen (lock, "w");
  fprintf (lockfile, "%11d", getpid());
  fclose (lockfile);

  // open the serial device
  if ((fd = open (device, O_RDONLY | O_NDELAY)) == -1) {
    if (use_syslog) {
      syslog (LOG_ERR, "cannot open %s", device);
    }
    fprintf (stderr, "cannot open %s\n", device);
    perror ("open");
    exit (1);
  }
  fcntl (fd, F_SETFL, O_RDONLY);
  if (use_syslog) {
    syslog (LOG_INFO, "startup, logging from %s into %s\n", device, logf);
  } else {
    fprintf (stderr, "startup, reading from %s into %s\n", device, logf);
  }

  //*** setup TTY (38400 bps, 8N1)  ***//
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

  signal (SIGTERM, closefiles);
  signal (SIGHUP, closefiles);
  signal (SIGINT, closefiles);
  signal (SIGQUIT, closefiles);

  // endless loop

  while (1) {
    unsigned char *u;
    FD_ZERO (&fds);
    FD_SET (fd, &fds);

    select (FD_SETSIZE, &fds, NULL, NULL, NULL);
    if (FD_ISSET (fd, &fds)) {
      u = buf;
      int len = 3;
      do {
        if (!read (fd, u++, 1)) {
          fprintf (stderr, "unable to read from tty\n");
          if (use_syslog) {
            syslog (LOG_ERR, "unable to read from tty");
          }
          fclose (lockfile);
          exit (2);
        }
        if ((u - buf) == 1) {
          if (*(u - 1) != 0x00) u = buf;  // wait for startbyte
          switch (*(u)) {
//          case 0x00:  // illegal command - reset read pointer
//            u = buf;
//            len = LINELEN;
//            break;
            case 0x05:  // write outputs
            case 0x08:  // read inputs answer
              len = 5;
              break;
            case 0x0D:  // read 256 bytes config answer
            case 0x0E:  // write 256 bytes config
              len = 259;
              break;
            default:
              len = 3;  // default command length
          }
        }
      } while (u - buf < len);

      unsigned char device = *(buf + 2);
      unsigned char input = *(buf + 1) & 0x0f;
      unsigned char state = (*(buf + 1) >> 4) & 0x0f;

      unsigned int i;

      printf ("%d:", len);
      for (i = 0; i < 10; i++) {
        printf (" %02x", *(buf + i));
      }

      printf (" - D%02x I%1x S%1x", device, input, state);
      printf ("\n");

      ltime = time(NULL);  // get current calendar time
      strftime(datestr, 80, "%F %H:%M:%S", localtime(&ltime));

      char output[1000] = "";

      switch (state) {
        case 0x01:
          sprintf (output, "%s: %d %s D%02x I%1x", datestr, len, "CMDPEDGE", device, input);
          break;
        case 0x02:
          sprintf (output, "%s: %d %s D%02x I%1x", datestr, len, "CMDNEDGE", device, input);
          break;
        default:
          sprintf (output, "%s: %d S%1x D%02x I%1x", datestr, len, state, device, input);
      }

      if (use_syslog) {
        syslog (LOG_INFO, "%s", output);
      } else {

        printf ("%s\n", output);

        logfile = fopen (logf, "a");
        fprintf (logfile, "%s\n", output);
        fclose (logfile);
      }
    }  // if (FD_ISSET ...)
  }  // while (1)

 // NEVER REACHED

} // main ()
