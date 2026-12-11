#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/compile.sh
swiftc -swift-version 5 -O -I .build/native -L .build/native -lQuickshotCore Tests/QuickshotCoreTests/*.swift -o .build/native/CoreChecks
.build/native/CoreChecks
swiftc -swift-version 5 -O -I .build/native -L .build/native -lQuickshotCore Sources/Quickshot/Appearance.swift Sources/Quickshot/WelcomeWindow.swift Sources/Quickshot/Canvas.swift Sources/Quickshot/Editor.swift Sources/Quickshot/HistorySession.swift Sources/Quickshot/HistoryWindow.swift Sources/Quickshot/PDFExportWindow.swift Tests/NativeUIChecks/main.swift -o .build/native/NativeUIChecks
.build/native/NativeUIChecks
