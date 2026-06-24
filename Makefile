APP_NAME = StandupNotes
APP_DISPLAY = Standup Notes
BUNDLE = $(APP_NAME).app
CONFIG ?= release
BIN = .build/$(CONFIG)/$(APP_NAME)

.PHONY: all build app run debug clean

all: app

## Compile the Swift executable
build:
	swift build -c $(CONFIG)

## Assemble the .app bundle around the compiled binary
app: build
	rm -rf $(BUNDLE)
	mkdir -p $(BUNDLE)/Contents/MacOS
	mkdir -p $(BUNDLE)/Contents/Resources
	cp $(BIN) $(BUNDLE)/Contents/MacOS/$(APP_NAME)
	cp Resources/Info.plist $(BUNDLE)/Contents/Info.plist
	printf 'APPL????' > $(BUNDLE)/Contents/PkgInfo
	codesign --force --deep --sign - $(BUNDLE) 2>/dev/null || true
	@echo "Built $(BUNDLE)"

## Build and launch
run: app
	open $(BUNDLE)

## Build a debug bundle (faster compile)
debug:
	$(MAKE) app CONFIG=debug

clean:
	rm -rf .build $(BUNDLE)
