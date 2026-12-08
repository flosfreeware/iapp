.PHONY: build test dev release release-dmg notarize-dmg publish-release install-dev install-release uninstall

build:
	swift build

test:
	swift test

dev:
	./scripts/bundle.sh debug

release:
	./scripts/bundle.sh release

release-dmg:
	./scripts/release-dmg.sh

notarize-dmg:
	./scripts/notarize-dmg.sh

publish-release:
	./scripts/publish-release.sh

install-dev:
	./scripts/install.sh debug

install-release:
	./scripts/install.sh release

uninstall:
	./scripts/uninstall.sh
