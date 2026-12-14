.PHONY: test build icon app universal dmg release install run clean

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

run: app
	open dist/MountWatch.app

clean:
	rm -rf .build dist
