THEOS ?= $(HOME)/theos
CLANG ?= $(THEOS)/toolchain/linux/iphone/bin/clang
GO114 ?= $(HOME)/go114/go/bin/go
SDK   ?= $(THEOS)/sdks/iPhoneOS10.3.sdk
TARGET_IOS ?= 6.0

DAEMON := pkg/usr/sbin/atv-remote
BRIDGE := pkg/Library/MobileSubstrate/DynamicLibraries/ATVRemoteBridge.dylib

all: $(DAEMON) $(BRIDGE)

$(DAEMON): src/main.go src/opack.go src/tlv8.go src/srp.go src/bplist.go src/go.mod
	@mkdir -p $(dir $@)
	@printf '#!/bin/sh\nexec $(THEOS)/toolchain/linux/iphone/bin/clang -target armv7-apple-ios$(TARGET_IOS) -isysroot $(SDK) "$$@"\n' > /tmp/ios-armv7-clang
	@chmod +x /tmp/ios-armv7-clang
	cd src && CGO_ENABLED=1 GOOS=darwin GOARCH=arm GOARM=7 CC=/tmp/ios-armv7-clang $(GO114) build -ldflags "-s -w" -o ../$(DAEMON) .

$(BRIDGE): bridge/ATVRemoteBridge.m
	@mkdir -p $(dir $@)
	$(CLANG) -target armv7-apple-ios$(TARGET_IOS) \
		-isysroot $(SDK) \
		-dynamiclib -fno-objc-arc -O2 -Wall \
		-I$(THEOS)/vendor/include \
		-F$(THEOS)/vendor/lib \
		-framework Foundation \
		-framework CydiaSubstrate \
		-install_name /Library/MobileSubstrate/DynamicLibraries/ATVRemoteBridge.dylib \
		$< -o $@

clean:
	rm -f $(DAEMON) $(BRIDGE)
