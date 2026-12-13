TURTLE_SOFTWARE_DIR ?= ../../../turtle_software
CC ?= cc
PKGS = libsodium libcurl json-c openssl sqlite3
CPPFLAGS += -I$(TURTLE_SOFTWARE_DIR) $(shell pkg-config --cflags $(PKGS))
CFLAGS ?= -O2 -g
CFLAGS += -std=c99 -Wall -Wextra -Werror -pedantic
LDLIBS += $(shell pkg-config --libs $(PKGS))
SOURCES = server.c service.c littlebear.c fcm.c
HEADERS = service.h attributes.h
.PHONY: all test sanitize clean
all: build/push_notification_service
build/push_notification_service: $(SOURCES) $(HEADERS)
	@mkdir -p build
	$(CC) $(CPPFLAGS) $(CFLAGS) $(SOURCES) $(LDFLAGS) $(LDLIBS) -o $@
build/test_service: $(SOURCES) $(HEADERS)
	@mkdir -p build
	$(CC) $(CPPFLAGS) $(CFLAGS) -DPNS_TESTING $(SOURCES) $(LDFLAGS) $(LDLIBS) -o $@
build/test_hash.so: tests/hash.c
	@mkdir -p build
	$(CC) $(CPPFLAGS) -shared -fPIC $< -o $@
test: build/test_service build/test_hash.so
	python3 tests/integration.py ./build/test_service
sanitize:
	$(MAKE) clean
	$(MAKE) test CFLAGS='-O1 -g -std=c99 -Wall -Wextra -Werror -pedantic -fsanitize=address,undefined -fno-omit-frame-pointer' LDFLAGS='-fsanitize=address,undefined'
clean:
	rm -rf build
