.PHONY: build test app install run clean

build:
	swift build

test:
	swift test

app:
	./scripts/build-app.sh --no-install

install:
	./scripts/build-app.sh --install

run: app
	open build/ConstantMic.app

clean:
	swift package clean
	rm -rf build dist
