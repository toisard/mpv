CC ?= gcc
ROOT ?= ../../..
CFLAGS ?= -O2 -Wall -Wextra -std=c11 -DMPV_CPLUGIN_DYNAMIC_SYM -I.
LDFLAGS ?= -shared -static-libgcc
LDLIBS ?= -lm
TARGET ?= $(ROOT)/portable_config/plugins/thumbpreview.dll
DEPS := thumbpreview.c mpv/client.h

all: $(TARGET)

$(TARGET): $(DEPS)
	mkdir -p $(dir $(TARGET))
	$(CC) $(CFLAGS) -o $@ thumbpreview.c $(LDFLAGS) $(LDLIBS)

clean:
	rm -f $(TARGET)

.PHONY: all clean
