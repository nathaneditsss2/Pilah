#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
mkdir -p .build
swiftc -O Sources/Scanner.swift Tests/ScanTests.swift -o .build/check
.build/check
swiftc Sources/{Scanner,Cleanup}.swift Tests/CleanupTests.swift -o .build/cleanupTests
.build/cleanupTests "$@"
swiftc -D PILAH_TEST Sources/*.swift Tests/WindowTests.swift -o .build/checkUI
.build/checkUI
swiftc -O Sources/{Scanner,Cleanup,Model}.swift Tests/ScaleTests.swift -o .build/scale
.build/scale
if command -v ffmpeg >/dev/null; then
    if [[ ! -e .build/pilah-fixture.mp4 ]]; then
        ffmpeg -hide_banner -loglevel error -n -f lavfi -i color=c=blue:size=320x240:rate=12 -t 2 -an -c:v libx264 -pix_fmt yuv420p .build/pilah-fixture.mp4
    fi
    swiftc -D PILAH_TEST Sources/*.swift Tests/VideoTests.swift -o .build/video
    .build/video
else
    echo "SKIP · video fixture requires ffmpeg"
fi
