#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
device=${1:-booted}
build=build/simulator
cmake -S . -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Debug \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphonesimulator \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
  "-DCMAKE_EXE_LINKER_FLAGS=-Wl,-sectcreate,__TEXT,__entitlements,$PWD/ios/Simulator.entitlements"
cmake --build "$build" --parallel 4
xcrun simctl install "$device" "$build/drawdo.app"
xcrun simctl launch --terminate-running-process "$device" dev.drawdo.app
open -a Simulator 2>/dev/null || open "$(xcode-select -p)/../Applications/DeviceHub.app"
