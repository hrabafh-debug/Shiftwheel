DERIVED := build/DerivedData
APP := $(DERIVED)/Build/Products/Debug/Shiftwheel.app
SIGN_NAME := Shiftwheel Local Signing
# Use the stable local identity when it exists (keeps the Accessibility grant across rebuilds), else ad-hoc.
SIGN_ID := $(shell security find-identity -v -p codesigning 2>/dev/null | grep -q '"$(SIGN_NAME)"' && echo "$(SIGN_NAME)" || echo "-")
XCB := xcodebuild -project Shiftwheel.xcodeproj -scheme Shiftwheel -derivedDataPath $(DERIVED) -destination 'platform=macOS,arch=arm64' CODE_SIGN_IDENTITY="$(SIGN_ID)"

.PHONY: generate build test run clean signing-cert verify-signature

signing-cert:
	./scripts/create-signing-cert.sh

verify-signature:
	codesign -dv --verbose=2 $(APP) 2>&1 | grep -E "Authority|Identifier|Signature|TeamIdentifier"
	codesign -d -r- $(APP) 2>&1 | grep designated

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
