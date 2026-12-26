# Simple Music Player is a native SwiftUI app for macOS 26 or later; this Makefile wraps the common tasks.
# Requires Xcode 26, XcodeGen (brew install xcodegen) and, for fixtures, ffmpeg (brew install ffmpeg).

PROJECT   := SimpleMusicPlayer.xcodeproj
SCHEME    := SimpleMusicPlayer
DERIVED   ?= build/DerivedData
JOBS      ?= 6
FIXTURES  := /private/tmp/SimpleMusicPlayerFixtures
APP       := $(DERIVED)/Build/Products/Debug/Simple Music Player.app
RELEASE_APP := $(DERIVED)/Build/Products/Release/Simple Music Player.app

.PHONY: project build release test test-core test-app test-ui fixtures run demo clean icon

project:            ## Generate the Xcode project from project.yml
	xcodegen generate -q

build: project      ## Debug build
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug -derivedDataPath $(DERIVED) -jobs $(JOBS) build

release: project    ## Release build (ad-hoc signed)
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release -derivedDataPath $(DERIVED) -jobs $(JOBS) build
	@echo "Built: $(RELEASE_APP)"

test: test-core test-app test-ui  ## All tests

test-core:          ## PlayerCore package tests (Swift Testing)
	cd Packages/PlayerCore && swift test -j $(JOBS)

test-app: project   ## App unit tests
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DERIVED) -jobs $(JOBS) test -only-testing:SimpleMusicPlayerTests

test-ui: project fixtures  ## UI smoke tests (drives the app; don't touch the mouse/keyboard)
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DERIVED) -jobs $(JOBS) test -only-testing:SimpleMusicPlayerUITests

fixtures:           ## Generate the fictional demo/test library
	@test -d "$(FIXTURES)/Aurora Fields" || scripts/make-fixtures.sh "$(FIXTURES)"

run: build          ## Run with your real library
	open "$(APP)"

demo: build fixtures  ## Run against the demo library with throwaway state
	"$(APP)/Contents/MacOS/Simple Music Player" -SMPInMemoryDatabase YES -SMPEphemeralDefaults YES -SMPLibraryFolder "$(FIXTURES)"

icon:               ## Regenerate the app icon
	swift scripts/make-app-icon.swift

.PHONY: ci-test ci-ui dist dmg

ci-test:            ## The CI pipeline (scripts/ci-test.sh): preflight, fixtures, core tests with SMP_CI=1, app tests, ad-hoc Release + DMG
	scripts/ci-test.sh

ci-ui:              ## The CI UI job locally (takes over the GUI; needs Automation Mode and an unlocked screen)
	scripts/ci-test.sh audio ui-preflight ui

dist:               ## Signed Release build + DMG, as release.yml does it (needs VERSION, SIGNING_IDENTITY and SIGNING_P12 or KEYCHAIN; see docs/RELEASING.md)
	scripts/build-release.sh

dmg:                ## DMG from an existing app: make dmg VERSION=1.2.3 DMG_APP="path/to/Simple Music Player.app"
	VERSION="$(VERSION)" scripts/make-dmg.sh "$(DMG_APP)"

clean:
	rm -rf build $(PROJECT) Packages/PlayerCore/.build
