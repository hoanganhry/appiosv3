PROJECT := worse_query.xcodeproj
SCHEME := worse_query
CONFIGURATION ?= Release
BUILD_DIR ?= build

.PHONY: all build device simulator clean help

all: device

build: device

device:
	xcodebuild -project "$(PROJECT)" -scheme "$(SCHEME)" -configuration "$(CONFIGURATION)" -destination 'generic/platform=iOS' -derivedDataPath "$(BUILD_DIR)/DerivedData" CODE_SIGNING_ALLOWED=NO build

simulator:
	xcodebuild -project "$(PROJECT)" -scheme "$(SCHEME)" -configuration "$(CONFIGURATION)" -destination 'generic/platform=iOS Simulator' -derivedDataPath "$(BUILD_DIR)/DerivedData-Simulator" CODE_SIGNING_ALLOWED=NO build

clean:
	rm -rf "$(BUILD_DIR)"

help:
	@echo "make (or make device) - build iOS .app for device"
	@echo "make simulator       - build iOS Simulator .app"
	@echo "make clean           - remove build outputs"
	@echo "Override configuration with CONFIGURATION=Debug or BUILD_DIR=..."
