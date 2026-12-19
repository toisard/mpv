CC ?= gcc
ROOT ?= ../../..
CFLAGS ?= -O2 -Wall -Wextra -std=c11 -DMPV_CPLUGIN_DYNAMIC_SYM -I.
LDFLAGS ?= -shared -static-libgcc
LDLIBS ?= -lm
TARGET ?= $(ROOT)/portable_config/plugins/audioviz.dll
DEPS := audioviz.c mpv/client.h

all: $(TARGET)

$(TARGET): $(DEPS)
	mkdir -p $(dir $(TARGET))
	$(CC) $(CFLAGS) -o $@ audioviz.c $(LDFLAGS) $(LDLIBS)

clean:
	rm -f $(TARGET)

.PHONY: all clean
