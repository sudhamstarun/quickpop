.PHONY: build test app install uninstall clean

build:
	swift build -c release

test:
	swift test

app:
	chmod +x scripts/build-app.sh
	./scripts/build-app.sh build

install:
	chmod +x scripts/build-app.sh
	./scripts/build-app.sh install

uninstall:
	@if command -v paneopen >/dev/null 2>&1; then \
		paneopen uninstall || true; \
	fi
	rm -rf /Applications/PaneOpen.app
	rm -f /usr/local/bin/paneopen /opt/homebrew/bin/paneopen "$$HOME/.local/bin/paneopen"
	@echo "Removed PaneOpen.app and CLI symlink."

clean:
	rm -rf .build build
