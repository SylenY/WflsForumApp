#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Build
xcrun swiftc -parse-as-library TeaHouse/Core/*.swift Tests/Offline.swift -o Build/Offline
Build/Offline
