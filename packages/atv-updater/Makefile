THEOS ?= $(HOME)/theos
GO114 ?= $(HOME)/go114/go/bin/go
SDK   ?= $(THEOS)/sdks/iPhoneOS10.3.sdk
TARGET_IOS ?= 6.0

OUT := pkg/usr/sbin/atv-updater

all: $(OUT)

$(OUT): src/main.go src/go.mod
	@mkdir -p $(dir $@)
	@printf '#!/bin/sh\nexec $(THEOS)/toolchain/linux/iphone/bin/clang -target armv7-apple-ios$(TARGET_IOS) -isysroot $(SDK) "$$@"\n' > /tmp/ios-armv7-clang
	@chmod +x /tmp/ios-armv7-clang
	cd src && CGO_ENABLED=1 GOOS=darwin GOARCH=arm GOARM=7 CC=/tmp/ios-armv7-clang $(GO114) build -ldflags "-s -w" -o ../$(OUT) .

clean:
	rm -f $(OUT)
