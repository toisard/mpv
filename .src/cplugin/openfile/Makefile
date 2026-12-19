CC ?= gcc
ROOT ?= ../../..
CFLAGS ?= -O2 -Wall -Wextra -std=c11 -DMPV_CPLUGIN_DYNAMIC_SYM -I.
LDFLAGS ?= -shared -static-libgcc
LDLIBS ?= -lole32 -luuid -lshlwapi -luser32
TARGET ?= $(ROOT)/portable_config/plugins/openfile.dll
DEPS := openfile.c mpv/client.h

all: $(TARGET)

$(TARGET): $(DEPS)
	mkdir -p $(dir $(TARGET))
	$(CC) $(CFLAGS) -o $@ openfile.c $(LDFLAGS) $(LDLIBS)

clean:
	rm -f $(TARGET)

.PHONY: all clean
