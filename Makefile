DERIVED := build/DerivedData
APP := $(DERIVED)/Build/Products/Debug/Shiftwheel.app
RELEASE_APP := $(DERIVED)/Build/Products/Release/Shiftwheel.app
INSTALL_DIR := /Applications
SIGN_NAME := Shiftwheel Local Signing
# Use the stable local identity when it exists (keeps the Accessibility grant across rebuilds), else ad-hoc.
SIGN_ID := $(shell security find-identity -v -p codesigning 2>/dev/null | grep -q '"$(SIGN_NAME)"' && echo "$(SIGN_NAME)" || echo "-")
XCB := xcodebuild -project Shiftwheel.xcodeproj -scheme Shiftwheel -derivedDataPath $(DERIVED) -destination 'platform=macOS,arch=arm64' CODE_SIGN_IDENTITY="$(SIGN_ID)"

.PHONY: generate build test run clean signing-cert verify-signature release install uninstall icons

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

# Release build (optimised, signed with the local identity when present). Output: build/DerivedData/Build/Products/Release.
release: generate
	$(XCB) -configuration Release build 2>&1 | grep -E "warning:|error:|BUILD (SUCCEEDED|FAILED)" || true
	@test -d $(RELEASE_APP) || { echo "Release build failed"; exit 1; }
	codesign --verify --deep --strict $(RELEASE_APP) && echo "Signature OK: $(RELEASE_APP)"

# Copies the Release build to /Applications (replacing an older copy). Run it yourself; it is never part of other targets.
install: release
	-pkill -x Shiftwheel
	rm -rf "$(INSTALL_DIR)/Shiftwheel.app"
	ditto $(RELEASE_APP) "$(INSTALL_DIR)/Shiftwheel.app"
	open "$(INSTALL_DIR)/Shiftwheel.app"
	@echo "Installed to $(INSTALL_DIR)/Shiftwheel.app"

uninstall:
	-pkill -x Shiftwheel
	rm -rf "$(INSTALL_DIR)/Shiftwheel.app"

# Regenerates the app icon and menu bar icon (original artwork drawn in scripts/make-icons.swift).
icons:
	swift scripts/make-icons.swift Shiftwheel/Assets.xcassets

clean:
	rm -rf build Shiftwheel.xcodeproj
