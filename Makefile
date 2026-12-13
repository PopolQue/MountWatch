.PHONY: test build app run clean

test:
	swift test

build:
	swift build

app:
	./scripts/build-app.sh

run: app
	open dist/MountWatch.app

clean:
	rm -rf .build dist
