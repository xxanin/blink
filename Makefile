APP       := build/Blink.app
BIN       := .build/release/Blink
ICON      := Resources/AppIcon.icns
INSTALL   := $(HOME)/Applications/Blink.app
# Command Line Tools ship Swift Testing but don't put it on the default search path.
CLT_FW    := /Library/Developer/CommandLineTools/Library/Developer/Frameworks
TEST_FLAGS := -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays -Xswiftc -F -Xswiftc $(CLT_FW) -Xlinker -F -Xlinker $(CLT_FW) -Xlinker -rpath -Xlinker $(CLT_FW)

.PHONY: all app build test run install uninstall clean icon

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
	codesign --force --sign - --timestamp=none $(APP)
	@echo "Built $(APP)"

test:
	swift test $(TEST_FLAGS)

run: app
	-pkill -x Blink
	open $(APP)

install: app
	-pkill -x Blink
	rm -rf $(INSTALL)
	mkdir -p $(HOME)/Applications
	cp -R $(APP) $(INSTALL)
	open $(INSTALL)
	@echo "Installed to $(INSTALL)"

uninstall:
	-pkill -x Blink
	rm -rf $(INSTALL)

clean:
	rm -rf .build build
