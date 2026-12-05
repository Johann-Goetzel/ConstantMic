.PHONY: build test app universal install run screenshots clean

build:
	swift build

test:
	swift test

app:
	./scripts/build-app.sh --no-install

universal:
	./scripts/build-app.sh --no-install --universal

install:
	./scripts/build-app.sh --install

run: app
	open build/ConstantMic.app

screenshots: build
	"$$(swift build --show-bin-path)/ConstantMic" --render-screenshots docs/screenshots

clean:
	swift package clean
	rm -rf build dist
