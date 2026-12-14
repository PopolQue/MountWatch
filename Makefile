.PHONY: test build icon app install run clean

test:
	swift test

build:
	swift build

icon:
	swift scripts/generate-icon.swift

app:
	./scripts/build-app.sh

install: app
	rm -rf /Applications/MountWatch.app
	cp -R dist/MountWatch.app /Applications/MountWatch.app
	@echo "Installed /Applications/MountWatch.app"

run: app
	open dist/MountWatch.app

clean:
	rm -rf .build dist
