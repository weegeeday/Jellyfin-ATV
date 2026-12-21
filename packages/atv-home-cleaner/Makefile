THEOS ?= $(HOME)/theos
CLANG ?= $(THEOS)/toolchain/linux/iphone/bin/clang
SDK   ?= $(THEOS)/sdks/iPhoneOS10.3.sdk
TARGET_IOS ?= 6.0

OUT := pkg/Library/MobileSubstrate/DynamicLibraries/ATVHomeCleaner.dylib

all: $(OUT)

$(OUT): src/ATVHomeCleaner.m
	@mkdir -p $(dir $@)
	$(CLANG) -target armv7-apple-ios$(TARGET_IOS) \
		-isysroot $(SDK) \
		-dynamiclib -fno-objc-arc -O2 -Wall \
		-I$(THEOS)/vendor/include \
		-F$(THEOS)/vendor/lib \
		-framework Foundation \
		-framework CydiaSubstrate \
		-install_name /Library/MobileSubstrate/DynamicLibraries/ATVHomeCleaner.dylib \
		$< -o $@

clean:
	rm -f $(OUT)
