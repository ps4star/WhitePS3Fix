#!/bin/sh
# Builds WhitePS3Fix on Linux or macOS: build/WhitePS3Fix (macOS: also build/WhitePS3Fix.app, for both kinds of Mac).
# Needs Odin (https://odin-lang.org, dev-2026-12 or newer), clang, and on Linux libX11 (Debian/Ubuntu: libx11-dev). VERSION=v1.0 sh build.sh: the version shown.
set -e
cd "$(dirname "$0")"
V=${VERSION:-dev}
mkdir -p build
F="-o:speed -vet -strict-style -define:VERSION=$V"
if [ "$(uname)" = Darwin ]; then
	export MACOSX_DEPLOYMENT_TARGET=11.0
	for a in arm64 amd64; do odin build src -out:build/WhitePS3Fix_$a -target:darwin_$a -minimum-os-version:11.0 $F; done
	lipo -create -output build/WhitePS3Fix build/WhitePS3Fix_arm64 build/WhitePS3Fix_amd64
	rm -f build/WhitePS3Fix_arm64 build/WhitePS3Fix_amd64
	A=build/WhitePS3Fix.app/Contents
	rm -rf build/WhitePS3Fix.app
	mkdir -p $A/MacOS
	cp build/WhitePS3Fix $A/MacOS/
	sed "s/@VERSION@/${V#v}/" assets/Info.plist > $A/Info.plist
	codesign --force --deep -s - build/WhitePS3Fix.app
else
	odin build src -out:build/WhitePS3Fix $F
fi
echo "built: build/WhitePS3Fix ($V)"
