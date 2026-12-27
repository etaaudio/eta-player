# Windows (MSYS2 UCRT64: pacman -S mingw-w64-ucrt-x86_64-gcc make). Run from windows/: make
# ETA Player is here; the sender it plays through is built in ../eta-sender/windows. ETA makes the installer, and passes in VERSION.
CC      ?= gcc
WINDRES ?= windres
VERSION ?= $(shell cat ../VERSION)
CFLAGS  ?= -O2 -g
CFLAGS  += -std=c11 -Wall -Wextra -Werror -DNET_UDP_ONLY -D_WIN32_WINNT=0x0A00 -I.

all: sender eta-player.exe

sender:
	$(MAKE) -C ../eta-sender/windows

# ETA Player (app.h says which part is where); what it reads from music files, hears in them, sorts and searches by is the Mac's own (eta-library).
PARTS   = player send decode scan covers panel small system access draw library
LIBRARY = ../eta-library
LIBS    = -lws2_32 -lcomctl32 -lshell32 -lshlwapi -lole32 -loleaut32 -luuid -loleacc -ladvapi32 -lgdi32 -ld2d1 -ldwrite -lwindowscodecs -ldwmapi \
          -lmfplat -lmfreadwrite -lmfuuid -lwinhttp -lbcrypt -lruntimeobject -lshcore -liphlpapi

eta-player.exe: $(PARTS:%=%.c) $(wildcard $(LIBRARY)/*.c) $(wildcard *.h) $(LIBRARY)/LibraryCore.h ../VERSION eta-player.rc eta-player.ico eta-player.manifest
	$(WINDRES) eta-player.rc -o eta-player.res.o
	$(CC) $(CFLAGS) -DETA_VERSION='"$(VERSION)"' -I$(LIBRARY) -municode -mwindows $(PARTS:%=%.c) $(LIBRARY)/LibraryCore.c eta-player.res.o -o $@ $(LIBS) -static
	rm -f eta-player.res.o

clean:
	$(MAKE) -C ../eta-sender/windows clean
	rm -f eta-player.exe

.PHONY: all sender clean
