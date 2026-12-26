#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
swift build -c release --target DewCore
bin=$(swift build -c release --show-bin-path)
swiftc -parse-as-library -I "$bin/Modules" "$bin"/DewCore.build/*.swift.o \
    Sources/Dew/{BannerCover,CornerCapture,DewMark,DropPattern,Focus,Ripple,Session,WaterRenderer}.swift \
    Tests/SwitchChecks.swift -o .build/check-switch
.build/check-switch
