# Command Line Tools ship Swift Testing, and its macros, outside the default search paths.
FW := $(shell xcode-select -p)/Library/Developer/Frameworks
TESTFLAGS := -Xswiftc -F -Xswiftc $(FW) -Xlinker -F -Xlinker $(FW) -Xlinker -rpath -Xlinker $(FW) \
	-Xlinker -rpath -Xlinker $(FW)/../usr/lib \
	-Xswiftc -plugin-path -Xswiftc $(shell xcode-select -p)/usr/lib/swift/host/plugins/testing

# SwiftPM can reuse a manifest evaluated before Vault was initialized or removed.
MANIFEST_FLAGS := --manifest-cache none
SUBMODULES := Vendor/Lua
# A linked worktree gets Vault when the main checkout has it, so its tests are not skipped there.
HAS_VAULT := $(shell [ -e Vault/.git ] || [ -e "$$(git rev-parse --git-common-dir 2>/dev/null)/../Vault/.git" ] && echo 1)
ifneq ($(HAS_VAULT)$(RAYMARCH_REQUIRE_VAULT),)
SUBMODULES += Vault
endif
ifneq ($(wildcard extensions/transcribe/.git),)
SUBMODULES += extensions/transcribe
endif

.PHONY: build setup run test bench check app install watch uninstall release
build:
	swift build $(MANIFEST_FLAGS) -c release
setup:      # initialize Lua, and Vault if this or the main checkout has it
	git submodule update --init -- $(SUBMODULES)
run:
	swift run $(MANIFEST_FLAGS) -c release raymarch
test:
	swift test $(MANIFEST_FLAGS) $(TESTFLAGS)
bench:      # time searching, typing, moving the selection and opening, on your own apps
	swift run $(MANIFEST_FLAGS) -c release raymarch --bench
check:
	swift run $(MANIFEST_FLAGS) raymarch --check
app:        # build .build/Raymarch.app
	scripts/bundle.sh
install:    # build, replace ~/Applications/Raymarch.app and restart it
	scripts/install.sh
release:    # publish a GitHub release and update the Homebrew tap (sylvanfranklin/raymarch)
	scripts/release.sh
watch:      # reinstall on every source change
	scripts/watch.sh
uninstall:
	-pkill -f "$(HOME)/Applications/Raymarch.app/Contents/MacOS/raymarch"
	rm -rf "$(HOME)/Applications/Raymarch.app"
