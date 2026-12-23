# Command Line Tools ship Swift Testing, and its macros, outside the default search paths.
FW := $(shell xcode-select -p)/Library/Developer/Frameworks
TESTFLAGS := -Xswiftc -F -Xswiftc $(FW) -Xlinker -F -Xlinker $(FW) -Xlinker -rpath -Xlinker $(FW) \
	-Xlinker -rpath -Xlinker $(FW)/../usr/lib \
	-Xswiftc -plugin-path -Xswiftc $(shell xcode-select -p)/usr/lib/swift/host/plugins/testing

.PHONY: build setup run test bench check app install icon watch uninstall
build:
	swift build -c release
setup:      # check out the pinned Lua source
	git submodule update --init -- Vendor/Lua
run:
	swift run -c release raymarch
test:
	swift test $(TESTFLAGS)
bench:      # time searching, typing, moving the selection and opening, on your own apps
	swift run -c release raymarch --bench
check:
	swift run raymarch --check
app:        # build .build/Raymarch.app
	scripts/bundle.sh
install:    # build, replace /Applications/Raymarch.app and restart it
	scripts/install.sh
icon:       # draw assets/AppIcon.icns again
	swift scripts/draw-icon.swift .build/AppIcon.iconset
	iconutil -c icns -o assets/AppIcon.icns .build/AppIcon.iconset
watch:      # reinstall on every source change
	scripts/watch.sh
uninstall:
	-pkill -f "/Applications/Raymarch.app/Contents/MacOS/raymarch"
	rm -rf "/Applications/Raymarch.app"
