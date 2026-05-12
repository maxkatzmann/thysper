SCHEME   := Thysper
BUILD_DIR := .build/xcode

# Xcode 26.1 / oh-my-zsh workaround: unset GIT_CONFIG_* env vars that
# override git's safe.bareRepository setting and break package resolution.
UNSET_GIT_ENV := unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0

.PHONY: gen build run clean open

## Generate Xcode project from project.yml (run after any project.yml change)
gen:
	$(UNSET_GIT_ENV); xcodegen generate

## Build the app (generates first if needed)
build: gen
	$(UNSET_GIT_ENV); xcodebuild -scheme $(SCHEME) \
		-configuration Debug \
		-destination 'platform=macOS,arch=arm64' \
		SYMROOT=$(BUILD_DIR) \
		build 2>&1 | grep -E "(error:|warning:|Build succeeded|BUILD FAILED|Compiling|Linking)" || true

## Build and launch the app
run: build
	open $(BUILD_DIR)/Debug/Thysper.app

## Open the generated project in Xcode (for debugging/UI work)
open: gen
	$(UNSET_GIT_ENV); open Thysper.xcodeproj

## Remove generated project and build artifacts
clean:
	rm -rf $(BUILD_DIR) Thysper.xcodeproj
