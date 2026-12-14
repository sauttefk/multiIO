# mioserver: portable core (core/) + POSIX platform (posix/)
CC      ?= cc
CFLAGS  ?= -O2
WARN     = -std=c99 -Wall -Wextra -Wpedantic -Wshadow -Wconversion -Wno-sign-conversion
OUT     ?= build

all: $(OUT)/mioserver $(OUT)/test_core

$(OUT):
	mkdir -p $(OUT)

$(OUT)/mioserver: core/mio.c core/mio.h posix/mioserver.c | $(OUT)
	$(CC) $(CFLAGS) $(WARN) -o $@ core/mio.c posix/mioserver.c

$(OUT)/test_core: core/mio.c core/mio.h tests/test_core.c | $(OUT)
	$(CC) -O1 -g $(WARN) -fsanitize=address,undefined -o $@ core/mio.c tests/test_core.c

test: all
	$(OUT)/test_core
	python3 tests/test_pty.py $(OUT)/mioserver

clean:
	rm -rf $(OUT)

.PHONY: all test clean
