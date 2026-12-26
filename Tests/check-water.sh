#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build dist
swiftc -parse-as-library Sources/Dew/DewMark.swift Sources/Dew/DropPattern.swift Sources/Dew/WaterRenderer.swift Sources/Dew/WaterSample.swift Tests/WaterChecks.swift -o .build/check-water
.build/check-water "$@"
