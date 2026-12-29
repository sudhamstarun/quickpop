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
	@if command -v quickpop >/dev/null 2>&1; then \
		quickpop uninstall || true; \
	fi
	rm -rf /Applications/QuickPop.app
	rm -f /usr/local/bin/quickpop /opt/homebrew/bin/quickpop "$$HOME/.local/bin/quickpop"
	@echo "Removed QuickPop.app and CLI symlink."

clean:
	rm -rf .build build
