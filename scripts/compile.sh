#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/native
swiftc -target "$(uname -m)-apple-macosx13.0" -swift-version 5 -O -enable-testing -emit-library -static -emit-module -module-name QuickshotCore Sources/QuickshotCore/*.swift -emit-module-path .build/native/QuickshotCore.swiftmodule -o .build/native/libQuickshotCore.a
swiftc -target "$(uname -m)-apple-macosx13.0" -swift-version 5 -O -I .build/native -L .build/native -lQuickshotCore Sources/Quickshot/*.swift -o .build/native/Quickshot
