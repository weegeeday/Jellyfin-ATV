THEOS ?= $(HOME)/theos
CLANG ?= $(THEOS)/toolchain/linux/iphone/bin/clang
SDK   ?= $(THEOS)/sdks/iPhoneOS10.3.sdk
TARGET_IOS ?= 6.0

BUNDLE := pkg/Applications/AppleTV.app/Appliances/Jellyfin.frappliance
DYLIB  := pkg/Library/MobileSubstrate/DynamicLibraries/ATVJellyfinLoader.dylib
SRCS   := src/JFRuntime.m src/JFConfig.m src/JFAPIClient.m src/JFMediaAsset.m src/JFControllers.m src/JFAppliance.m src/JFLoader.m

all: $(DYLIB)

$(DYLIB): $(SRCS) src/BackRowHeaders.h src/JFRuntime.h src/JFConfig.h src/JFAPIClient.h src/JFMediaAsset.h src/JFControllers.h src/JFAppliance.h
	@mkdir -p $(dir $@) $(BUNDLE)
	$(CLANG) -target armv7-apple-ios$(TARGET_IOS) \
		-isysroot $(SDK) \
		-dynamiclib -fno-objc-arc -O2 -Wall \
		-I$(THEOS)/vendor/include \
		-F$(THEOS)/vendor/lib \
		-framework Foundation \
		-framework CoreGraphics \
		-framework CydiaSubstrate \
		-install_name /Library/MobileSubstrate/DynamicLibraries/ATVJellyfinLoader.dylib \
		$(SRCS) -o $@

clean:
	rm -f $(DYLIB) $(BUNDLE)/Jellyfin
