SDK_MACOS := $(shell xcrun --sdk macosx --show-sdk-path)
CLANG := $(shell xcrun --find clang)
SWIFT := $(shell xcrun --find swift)

BUILD_DIR := build
SHIM_OUT := $(BUILD_DIR)/BootShim.dylib
SHIM_SRC := Shims/BootShim/BootShim.m

# Cross-compile BootShim.dylib for Apple Silicon (arm64) Mac Catalyst/macOS
# Linked against macOS frameworks that exist in UIKitForMac / Mac Catalyst runtimes
# (AVFAudio / AudioToolbox / Security / Foundation / CoreFoundation).
SHIM_FRAMEWORKS := -framework Foundation -framework CoreFoundation -framework AudioToolbox -framework Security -framework AVFAudio

.PHONY: all build test shim shim-host input-shim input-shim-host input-test harness harness-verify harness-host dmg clean

all: build shim

build:
	$(SWIFT) build

test:
	$(SWIFT) test

shim: $(SHIM_OUT)

$(SHIM_OUT): $(SHIM_SRC)
	@mkdir -p $(BUILD_DIR)
	$(CLANG) -arch arm64 -target arm64-apple-ios14.0-macabi \
		-isysroot $(SDK_MACOS) \
		-iframework $(SDK_MACOS)/System/iOSSupport/System/Library/Frameworks \
		-dynamiclib -fobjc-arc -O2 -Wall -Wextra \
		-install_name @rpath/BootShim.dylib \
		$(SHIM_FRAMEWORKS) \
		-o $(SHIM_OUT) $(SHIM_SRC) || \
	$(CLANG) -arch arm64 -target arm64-apple-macos14.0 \
		-isysroot $(SDK_MACOS) \
		-dynamiclib -fobjc-arc -O2 -Wall -Wextra \
		-install_name @rpath/BootShim.dylib \
		$(SHIM_FRAMEWORKS) \
		-o $(SHIM_OUT) $(SHIM_SRC)
	@file $(SHIM_OUT)

shim-host: $(SHIM_SRC)
	@mkdir -p $(BUILD_DIR)
	$(CLANG) -isysroot $(SDK_MACOS) -dynamiclib -fobjc-arc -O2 -Wall -Wextra \
		-install_name @rpath/BootShim.dylib \
		$(SHIM_FRAMEWORKS) \
		-o $(BUILD_DIR)/BootShim-host.dylib $(SHIM_SRC)
	@file $(BUILD_DIR)/BootShim-host.dylib

INPUT_SHIM_OUT := $(BUILD_DIR)/InputBridge.dylib
INPUT_SHIM_HOST_OUT := $(BUILD_DIR)/InputBridge-host.dylib
INPUT_SHIM_SRCS := \
	Shims/InputBridge/InputBridgeConfig.m \
	Shims/InputBridge/InputStateMachine.m \
	Shims/InputBridge/NativeHostBridge.m \
	Shims/InputBridge/InputBridge.m
INPUT_SHIM_FRAMEWORKS := -framework Foundation -framework CoreFoundation
INPUT_TEST_SRC := Harness/InputBridgeTest/test_input_bridge.m
INPUT_TEST_APP := $(BUILD_DIR)/InputBridgeTest.app
INPUT_TEST_LOG := $(BUILD_DIR)/input-bridge-telemetry.jsonl
INPUT_TEST_ENT := $(BUILD_DIR)/input-test-entitlements.plist
INPUT_DEFAULT_CFG := Config/default-input-profile.json

input-shim: $(INPUT_SHIM_OUT)

$(INPUT_SHIM_OUT): $(INPUT_SHIM_SRCS)
	@mkdir -p $(BUILD_DIR)
	$(CLANG) -arch arm64 -target arm64-apple-ios14.0-macabi \
		-isysroot $(SDK_MACOS) \
		-iframework $(SDK_MACOS)/System/iOSSupport/System/Library/Frameworks \
		-dynamiclib -fobjc-arc -O2 -Wall -Wextra \
		-install_name @rpath/InputBridge.dylib \
		$(INPUT_SHIM_FRAMEWORKS) \
		-o $(INPUT_SHIM_OUT) $(INPUT_SHIM_SRCS)
	@file $(INPUT_SHIM_OUT)

input-shim-host: $(INPUT_SHIM_SRCS)
	@mkdir -p $(BUILD_DIR)
	$(CLANG) -isysroot $(SDK_MACOS) -dynamiclib -fobjc-arc -O2 -Wall -Wextra \
		-install_name @rpath/InputBridge.dylib \
		$(INPUT_SHIM_FRAMEWORKS) \
		-o $(INPUT_SHIM_HOST_OUT) $(INPUT_SHIM_SRCS)
	@file $(INPUT_SHIM_HOST_OUT)

input-test: input-shim-host $(INPUT_TEST_SRC) $(INPUT_DEFAULT_CFG)
	@rm -rf $(INPUT_TEST_APP) $(INPUT_TEST_LOG) $(INPUT_TEST_ENT)
	@mkdir -p $(INPUT_TEST_APP)/Contents/MacOS $(INPUT_TEST_APP)/Contents/Frameworks
	@cp $(INPUT_SHIM_HOST_OUT) $(INPUT_TEST_APP)/Contents/Frameworks/InputBridge.dylib
	@printf '%s\n' \
		'<?xml version="1.0" encoding="UTF-8"?>' \
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
		'<plist version="1.0"><dict>' \
		'  <key>CFBundleExecutable</key><string>InputBridgeTest</string>' \
		'  <key>CFBundleIdentifier</key><string>com.fortmac.inputbridgetest</string>' \
		'  <key>CFBundlePackageType</key><string>APPL</string>' \
		'</dict></plist>' > $(INPUT_TEST_APP)/Contents/Info.plist
	@printf '%s\n' \
		'<?xml version="1.0" encoding="UTF-8"?>' \
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
		'<plist version="1.0"><dict>' \
		'  <key>com.apple.security.app-sandbox</key><false/>' \
		'  <key>com.apple.security.cs.disable-library-validation</key><true/>' \
		'  <key>com.apple.security.cs.allow-dyld-environment-variables</key><true/>' \
		'</dict></plist>' > $(INPUT_TEST_ENT)
	$(CLANG) -isysroot $(SDK_MACOS) -fobjc-arc -O2 -Wall -Wextra \
		$(INPUT_SHIM_FRAMEWORKS) \
		-Wl,-rpath,@executable_path/../Frameworks \
		-o $(INPUT_TEST_APP)/Contents/MacOS/InputBridgeTest \
		$(INPUT_TEST_SRC) \
		$(INPUT_TEST_APP)/Contents/Frameworks/InputBridge.dylib
	codesign --force --sign - $(INPUT_TEST_APP)/Contents/Frameworks/InputBridge.dylib
	codesign --force --sign - --entitlements $(INPUT_TEST_ENT) $(INPUT_TEST_APP)
	codesign --verify --deep --strict $(INPUT_TEST_APP)
	FORTMAC_INPUT_HEADLESS=1 \
	FORTMAC_INPUT_CONFIG=$(abspath $(INPUT_DEFAULT_CFG)) \
	FORTMAC_INPUT_TELEMETRY_LOG=$(abspath $(INPUT_TEST_LOG)) \
		$(INPUT_TEST_APP)/Contents/MacOS/InputBridgeTest
	@echo "==> Checking InputBridge JSONL telemetry"
	@for stage in input_bridge_init input_profile_loaded input_kbm_probe window_bridge_ready; do \
		grep -q "\"stage\":\"$$stage\"" $(INPUT_TEST_LOG) || { echo "FAIL: missing stage $$stage"; exit 1; }; \
	done
	@echo "PASS: all InputBridge telemetry stages verified in $(INPUT_TEST_LOG)"
	@cat $(INPUT_TEST_LOG)

HARNESS_SRC := Harness/DummyCatalystApp/main.m
HARNESS_PLIST := Harness/DummyCatalystApp/Info.plist
HARNESS_IPA := $(BUILD_DIR)/DummyCatalystApp.ipa
HARNESS_STAGE := $(BUILD_DIR)/harness-stage
HARNESS_HOST_APP := $(BUILD_DIR)/DummyCatalystApp-host.app
HARNESS_HOST_LOG := $(BUILD_DIR)/harness-host-telemetry.jsonl
HARNESS_ENT := $(BUILD_DIR)/harness-entitlements.plist

harness: $(SHIM_OUT) $(HARNESS_SRC) $(HARNESS_PLIST)
	@rm -rf $(HARNESS_STAGE) $(HARNESS_IPA)
	@mkdir -p $(HARNESS_STAGE)/Payload/DummyCatalystApp.app
	$(CLANG) -arch arm64 -target arm64-apple-ios14.0-macabi \
		-isysroot $(SDK_MACOS) \
		-iframework $(SDK_MACOS)/System/iOSSupport/System/Library/Frameworks \
		-Wl,-headerpad_max_install_names \
		-fobjc-arc -O2 -Wall -Wextra \
		-framework Foundation \
		-o $(HARNESS_STAGE)/Payload/DummyCatalystApp.app/DummyCatalystApp \
		$(HARNESS_SRC)
	vtool -set-build-version ios 14.0 14.0 -replace \
		-output $(HARNESS_STAGE)/Payload/DummyCatalystApp.app/DummyCatalystApp \
		$(HARNESS_STAGE)/Payload/DummyCatalystApp.app/DummyCatalystApp
	@otool -l $(HARNESS_STAGE)/Payload/DummyCatalystApp.app/DummyCatalystApp | grep -A 3 LC_BUILD_VERSION
	cp $(HARNESS_PLIST) $(HARNESS_STAGE)/Payload/DummyCatalystApp.app/Info.plist
	cd $(HARNESS_STAGE) && zip -qr $(abspath $(HARNESS_IPA)) Payload
	@rm -rf $(HARNESS_STAGE)
	@ls -lh $(HARNESS_IPA)

harness-verify: harness
	@bash Harness/DummyCatalystApp/verify.sh

harness-host: shim-host $(HARNESS_SRC) $(HARNESS_PLIST)
	@rm -rf $(HARNESS_HOST_APP) $(HARNESS_HOST_LOG) $(HARNESS_ENT)
	@mkdir -p $(HARNESS_HOST_APP)/Contents/MacOS $(HARNESS_HOST_APP)/Contents/Frameworks
	@cp $(BUILD_DIR)/BootShim-host.dylib $(HARNESS_HOST_APP)/Contents/Frameworks/BootShim.dylib
	@cp $(HARNESS_PLIST) $(HARNESS_HOST_APP)/Contents/Info.plist
	@printf '%s\n' \
		'<?xml version="1.0" encoding="UTF-8"?>' \
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
		'<plist version="1.0"><dict>' \
		'  <key>com.apple.security.app-sandbox</key><false/>' \
		'  <key>com.apple.security.cs.disable-library-validation</key><true/>' \
		'  <key>com.apple.security.cs.allow-dyld-environment-variables</key><true/>' \
		'</dict></plist>' > $(HARNESS_ENT)
	$(CLANG) -isysroot $(SDK_MACOS) -fobjc-arc -O2 -Wall -Wextra \
		-framework Foundation \
		-Wl,-rpath,@executable_path/../Frameworks \
		-o $(HARNESS_HOST_APP)/Contents/MacOS/DummyCatalystApp \
		$(HARNESS_SRC) \
		$(HARNESS_HOST_APP)/Contents/Frameworks/BootShim.dylib
	codesign --force --sign - $(HARNESS_HOST_APP)/Contents/Frameworks/BootShim.dylib
	codesign --force --sign - --entitlements $(HARNESS_ENT) $(HARNESS_HOST_APP)
	codesign --verify --deep --strict $(HARNESS_HOST_APP)
	FORTMAC_TELEMETRY_LOG=$(abspath $(HARNESS_HOST_LOG)) FORTMAC_TEST_EXIT_TRAP=1 \
		$(HARNESS_HOST_APP)/Contents/MacOS/DummyCatalystApp
	@echo "==> Checking host JSONL telemetry"
	@for stage in dyld_init objc_ready container_redirect exit_trap; do \
		grep -q "\"stage\":\"$$stage\"" $(HARNESS_HOST_LOG) || { echo "FAIL: missing stage $$stage"; exit 1; }; \
	done
	@echo "PASS: all telemetry stages verified in $(HARNESS_HOST_LOG)"
	@cat $(HARNESS_HOST_LOG)

dmg: shim input-shim
	$(SWIFT) build -c release --product FortMac
	@bash Scripts/package-dmg.sh

clean:
	rm -rf .build $(BUILD_DIR)
