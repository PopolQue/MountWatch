.PHONY: test build icon app universal dmg release install install-cli run clean

PREFIX ?= /usr/local

test:
	swift test

build:
	swift build

icon:
	swift scripts/generate-icon.swift

app:
	./scripts/build-app.sh

universal:
	UNIVERSAL=1 ./scripts/build-app.sh

dmg: release

release:
	./scripts/package-release.sh

install: app
	rm -rf /Applications/MountWatch.app
	cp -R dist/MountWatch.app /Applications/MountWatch.app
	@echo "Installed /Applications/MountWatch.app"

install-cli: install
	mkdir -p $(PREFIX)/bin
	ln -sf /Applications/MountWatch.app/Contents/MacOS/mountwatch-cli $(PREFIX)/bin/mountwatch
	@echo "Symlinked $(PREFIX)/bin/mountwatch"

run: app
	open dist/MountWatch.app

clean:
	rm -rf .build dist
