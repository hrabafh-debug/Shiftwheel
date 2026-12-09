DERIVED := build/DerivedData
APP := $(DERIVED)/Build/Products/Debug/Shiftwheel.app
XCB := xcodebuild -project Shiftwheel.xcodeproj -scheme Shiftwheel -derivedDataPath $(DERIVED) -destination 'platform=macOS,arch=arm64'

.PHONY: generate build test run clean

generate:
	xcodegen generate --quiet

build: generate
	$(XCB) -configuration Debug build 2>&1 | grep -E "warning:|error:|BUILD (SUCCEEDED|FAILED)" || true

test: generate
	$(XCB) test 2>&1 | grep -E "warning:|error:|✔|✘|Test run|TEST (SUCCEEDED|FAILED)|\*\* TEST" || true

run: build
	-pkill -x Shiftwheel
	open $(APP)

clean:
	rm -rf build Shiftwheel.xcodeproj
