#!/bin/bash
# Only a separate simulator build receives the offline URL protocol.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Build/Preview
scratch=$(mktemp -d "$PWD/Build/Preview/run.XXXXXX")
cp -R TeaHouse TeaHouse.xcodeproj "$scratch/"
sed '/^@main struct Checks/,$d' Tests/Offline.swift > "$scratch/TeaHouse/Fixture.swift"
sed -i '' 's/transport: URLProtocol.Type? = nil/transport: URLProtocol.Type? = Fixture.self/' "$scratch/TeaHouse/Core/Client.swift"
xcodebuild -project "$scratch/TeaHouse.xcodeproj" -scheme TeaHouse -configuration Debug -quiet -destination 'generic/platform=iOS Simulator' -derivedDataPath "$PWD/Build/Preview/Derived" PRODUCT_BUNDLE_IDENTIFIER=com.wflswiki.teahouse.fixture CODE_SIGNING_ALLOWED=NO build
