APP       := build/Blink.app
BIN       := .build/release/Blink
ICON      := Resources/AppIcon.icns
INSTALL   := $(HOME)/Applications/Blink.app
# Command Line Tools ship Swift Testing but don't put it on the default search path.
CLT_FW    := /Library/Developer/CommandLineTools/Library/Developer/Frameworks
# A local self-signed "Blink Local" certificate keeps the signature stable across rebuilds, so macOS
# keeps Blink's Accessibility permission. Without it, sign ad hoc (permission resets on every build).
SIGN_ID   := $(shell security find-identity -p codesigning 2>/dev/null | grep -q '"Blink Local"' && echo "Blink Local" || echo -)
# Wait for the old instance to exit, or `open` races it and fails with error -600.
STOP      := pkill -x Blink; while pgrep -x Blink >/dev/null; do sleep 0.1; done
# Newer CLT keep the Swift Testing macro plugin in its own folder, outside the default plugin path.
CLT_TESTING_PLUGINS := /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
TEST_FLAGS := -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays -Xswiftc -F -Xswiftc $(CLT_FW) -Xlinker -F -Xlinker $(CLT_FW) -Xlinker -rpath -Xlinker $(CLT_FW) -Xswiftc -plugin-path -Xswiftc $(CLT_TESTING_PLUGINS)

.PHONY: all app build test run install uninstall clean icon dist

all: app

build:
	swift build -c release

$(ICON): scripts/make-icon.swift
	swift scripts/make-icon.swift $(ICON)

icon: $(ICON)

app: build $(ICON)
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp $(BIN) $(APP)/Contents/MacOS/Blink
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	cp $(ICON) $(APP)/Contents/Resources/AppIcon.icns
	codesign --force --sign "$(SIGN_ID)" --timestamp=none $(APP)
	@echo "Built $(APP)"

dist: app
	rm -f build/Blink.zip
	ditto -c -k --keepParent $(APP) build/Blink.zip
	@echo "Built build/Blink.zip"

test:
	swift test $(TEST_FLAGS)

run: app
	-$(STOP)
	open $(APP)

install: app
	-$(STOP)
	rm -rf $(INSTALL)
	mkdir -p $(HOME)/Applications
	cp -R $(APP) $(INSTALL)
	open $(INSTALL)
	@echo "Installed to $(INSTALL)"

uninstall:
	-$(STOP)
	rm -rf $(INSTALL)

clean:
	rm -rf .build build
