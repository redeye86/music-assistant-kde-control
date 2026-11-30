# music-assistant-kde-control
VERSION    := $(shell python3 -c "import json;print(json.load(open('plasmoid/package/metadata.json'))['KPlugin']['Version'])")
PLASMOID   := dist/music-assistant-kde-control-$(VERSION).plasmoid
PREFIX     ?= $(HOME)/.local
PYTHON     ?= python3

.PHONY: all translations plasmoid install install-plasmoid uninstall-plasmoid \
        install-bridge uninstall-bridge bridge-dist test lint mock clean

all: plasmoid

translations:
	$(PYTHON) tools/i18n.py compile

## Widget ---------------------------------------------------------------------
plasmoid: translations
	@mkdir -p dist
	rm -f $(PLASMOID)
	cd plasmoid/package && $(PYTHON) -m zipfile -c ../../$(PLASMOID) metadata.json contents
	@echo "Built $(PLASMOID)"

install-plasmoid: translations
	kpackagetool6 --type Plasma/Applet --upgrade plasmoid/package 2>/dev/null \
	  || kpackagetool6 --type Plasma/Applet --install plasmoid/package
	@echo "Widget installed. Restart plasmashell (systemctl --user restart plasma-plasmashell) to pick up updates."

uninstall-plasmoid:
	kpackagetool6 --type Plasma/Applet --remove io.github.redeye86.musicassistant

## Bridge ---------------------------------------------------------------------
install-bridge:
	pipx install --force ./bridge
	install -Dm644 bridge/systemd/ma-mpris-bridge.service $(HOME)/.config/systemd/user/ma-mpris-bridge.service
	install -Dm644 bridge/ma-mpris-bridge.desktop $(PREFIX)/share/applications/ma-mpris-bridge.desktop
	install -Dm644 bridge/ma-mpris-bridge.svg $(PREFIX)/share/icons/hicolor/scalable/apps/ma-mpris-bridge.svg
	ma-mpris-bridge install-krunner
	systemctl --user daemon-reload
	@echo
	@echo "Next steps:"
	@echo "  ma-mpris-bridge login                       # store server URL + token"
	@echo "  systemctl --user enable --now ma-mpris-bridge"

uninstall-bridge:
	-systemctl --user disable --now ma-mpris-bridge
	rm -f $(HOME)/.config/systemd/user/ma-mpris-bridge.service
	rm -f $(PREFIX)/share/applications/ma-mpris-bridge.desktop
	rm -f $(PREFIX)/share/icons/hicolor/scalable/apps/ma-mpris-bridge.svg
	rm -f $(PREFIX)/share/krunner/dbusplugins/ma-mpris-bridge.desktop
	-pipx uninstall ma-mpris-bridge
	systemctl --user daemon-reload

bridge-dist:
	cd bridge && $(PYTHON) -m build --outdir ../dist

install: install-bridge install-plasmoid

## Development ----------------------------------------------------------------
test:
	cd bridge && $(PYTHON) -m pytest -q
	QT_QPA_PLATFORM=offscreen $(PYTHON) -m pytest -q -p no:asyncio plasmoid/tests

lint:
	cd bridge && ruff check . && ruff format --check .
	ruff check tools --select E,F,W,I --line-length 100

# a fake Music Assistant server on :8095 (token "devtoken", login admin/secret)
mock:
	$(PYTHON) tools/mock_ma_server.py --playing

clean:
	rm -rf dist bridge/dist plasmoid/package/contents/locale
	find . -name __pycache__ -type d -exec rm -rf {} +
