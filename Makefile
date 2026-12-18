.DEFAULT_GOAL := help

override VERSION_FILE := $(strip $(shell cat VERSION 2>/dev/null))
VERSION ?= $(VERSION_FILE)

ifeq ($(VERSION_FILE),)
$(error VERSION file is missing or empty)
endif

.PHONY: help build run test icon doctor release publish cask install clean

help:
	@printf '%s\n' \
	  'build    Build the local ad-hoc development LeanBattery.app' \
	  'run      Build and launch the local development LeanBattery.app' \
	  'test     Run LeanBatteryCore Swift tests' \
	  'icon     Rebuild branding/AppIcon.icns from branding/sources/app-icon-1024.png' \
	  'doctor   Verify signing identity, notary profile, Sparkle key, and CLI tools' \
	  'release  Build universal (arm64+x86_64), sign, notarize, staple DMG/ZIP + appcast.xml' \
	  'publish  Upload staged release artifacts to GitHub Releases (notes from CHANGELOG.md)' \
	  'cask     Print Homebrew Cask formula for the staged release' \
	  'install  Copy the staged notarized app (or dev app) into /Applications' \
	  'clean    Remove .build, .cache, and dist directories'

build:
	./script/build_and_run.sh --build-only

run:
	./script/build_and_run.sh run

test:
	./script/build_and_run.sh --test

icon:
	./script/build_icon.sh

doctor:
	./script/release.sh doctor

release:
	./script/release.sh release

publish:
	./script/release.sh publish

cask:
	./script/release.sh cask

install:
	@if [ -d "dist/releases/v$(VERSION)/LeanBattery.app" ]; then \
	  rm -rf /Applications/LeanBattery.app && cp -R "dist/releases/v$(VERSION)/LeanBattery.app" /Applications/LeanBattery.app; \
	  echo "Installed notarized /Applications/LeanBattery.app (v$(VERSION))"; \
	elif [ -d "dist/LeanBattery.app" ]; then \
	  rm -rf /Applications/LeanBattery.app && cp -R dist/LeanBattery.app /Applications/LeanBattery.app; \
	  echo "Installed dev /Applications/LeanBattery.app (v$(VERSION))"; \
	else \
	  echo "No built app found. Run 'make build' or 'make release' first." >&2; exit 1; \
	fi

clean:
	rm -rf .build .cache dist
