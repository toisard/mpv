CC ?= gcc
ROOT ?= ../../..
CFLAGS ?= -O2 -Wall -Wextra -std=c11 -I.
LDFLAGS ?= -static-libgcc
LDLIBS ?= -lole32 -luuid -lshlwapi -luser32
SCRIPTS_DIR ?= $(ROOT)/portable_config/scripts
TARGET_DLL ?= $(SCRIPTS_DIR)/openfile.dll
TARGET_EXE ?= $(SCRIPTS_DIR)/openfile-helper/openfile-dialog.exe

all: $(TARGET_DLL) $(TARGET_EXE)

$(TARGET_DLL): openfile.c dialog.h mpv/client.h
	mkdir -p $(dir $(TARGET_DLL))
	$(CC) $(CFLAGS) -DMPV_CPLUGIN_DYNAMIC_SYM -o $@ openfile.c $(LDFLAGS) -shared $(LDLIBS)

$(TARGET_EXE): openfile-dialog.c dialog.c dialog.h
	mkdir -p $(dir $(TARGET_EXE))
	$(CC) $(CFLAGS) -o $@ openfile-dialog.c dialog.c $(LDFLAGS) $(LDLIBS) -municode

clean:
	rm -f $(TARGET_DLL) $(TARGET_EXE)

.PHONY: all clean
