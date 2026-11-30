APP = AIBar
BUNDLE = build/$(APP).app
BINARY = build/$(APP)
CORE_SOURCES = $(wildcard Sources/AIBarCore/*.swift)
APP_SOURCES = $(wildcard Sources/AIBar/*.swift)

.PHONY: all build bundle test install clean

all: bundle

# Build with swiftc directly so minimal Command Line Tools installs work
# without needing full Xcode; `swift build` and `swift test` work too.
build: $(CORE_SOURCES) $(APP_SOURCES)
	mkdir -p build
	swiftc -O -swift-version 6 -module-name AIBar $(CORE_SOURCES) $(APP_SOURCES) -o $(BINARY)

# Wrap the binary in a minimal .app bundle. macOS ties the Accessibility
# permission to the bundle, so this beats a bare binary.
bundle: build
	rm -rf $(BUNDLE)
	mkdir -p $(BUNDLE)/Contents/MacOS $(BUNDLE)/Contents/Resources
	cp packaging/Info.plist $(BUNDLE)/Contents/
	cp packaging/AppIcon.icns $(BUNDLE)/Contents/Resources/
	cp $(BINARY) $(BUNDLE)/Contents/MacOS/
	codesign --force --sign - $(BUNDLE) 2>/dev/null || true
	@echo "Built $(BUNDLE)"

TESTING_PLUGIN_DIR = /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
SWIFT_TEST_FLAGS = $(if $(wildcard $(TESTING_PLUGIN_DIR)),-Xswiftc -plugin-path -Xswiftc $(TESTING_PLUGIN_DIR),)

test:
	swift test $(SWIFT_TEST_FLAGS)

install: bundle
	./install.sh

clean:
	rm -rf .build build
