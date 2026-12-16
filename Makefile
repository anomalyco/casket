BLOOD ?= $(shell command -v blood || command -v blood-s53 || echo blood)
ifneq ($(wildcard $(HOME)/.local/blood/std-store),)
BLOOD_STD_STORE ?= $(HOME)/.local/blood/std-store
export BLOOD_STD_STORE
endif
ENTRY = cli.main
.PHONY: all test mac-ir windows-ir windows windows-test-bin
all:
	mkdir -p build
	$(BLOOD) load .
	$(BLOOD) build $(ENTRY) $(BUILD_FLAGS) -o build/casket

test: all
	python3 tests/validation.py "$(CURDIR)/build/casket"
	python3 tests/integration.py "$(CURDIR)/build/casket"
	python3 tests/lifetime.py "$(CURDIR)/build/casket"
	python3 tests/race.py "$(CURDIR)/build/casket"

mac-ir:
	mkdir -p build
	$(BLOOD) load .
	rm -rf build/mac-ir
	$(BLOOD) build $(ENTRY) --target aarch64-apple-darwin --emit-ir -o build/mac-ir

windows-ir:
	mkdir -p build
	$(BLOOD) load .
	rm -rf build/windows-ir
	$(BLOOD) build $(ENTRY) --target x86_64-pc-windows-msvc --emit-ir -o build/windows-ir

windows: windows-ir
	bash scripts/link-windows.sh

windows-test-bin: windows-ir
	bash scripts/link-windows.sh --fixture
