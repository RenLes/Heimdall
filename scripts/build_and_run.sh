#!/bin/bash
# Heimdall — One-command build & run
# Usage: ./scripts/build_and_run.sh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_NAME="Heimdall"
BUILD_DIR="${PROJECT_DIR}/build"

echo "╔══════════════════════════════════════════╗"
echo "║      ⚡ Heimdall — The All-Seeing        ║"
echo "║   Intelligent File Guardian for macOS    ║"
echo "╚══════════════════════════════════════════╝"
echo ""

echo "→ Checking prerequisites..."

if ! command -v xcodebuild &> /dev/null; then
    echo "✗ Xcode command line tools not found."
    echo "  Run: xcode-select --install"
    exit 1
fi

XCODE_VERSION=$(xcodebuild -version | head -1)
echo "  ✓ ${XCODE_VERSION}"

SW_VERSION=$(sw_vers -productVersion)
MAJOR_VERSION=$(echo "$SW_VERSION" | cut -d. -f1)
if [ "$MAJOR_VERSION" -lt 15 ]; then
    echo "✗ macOS 15+ required. Found: macOS ${SW_VERSION}"
    exit 1
fi
echo "  ✓ macOS ${SW_VERSION}"

if sysctl -n machdep.cpu.brand_string 2>/dev/null | grep -q "Apple"; then
    echo "  ✓ Apple Silicon — Apple Intelligence available"
else
    echo "  ⚠ Intel Mac — heuristic fallbacks for AI features"
fi

echo ""
echo "→ Building ${PROJECT_NAME}..."
echo ""

xcodebuild \
    -project "${PROJECT_DIR}/${PROJECT_NAME}.xcodeproj" \
    -scheme "${PROJECT_NAME}" \
    -configuration Debug \
    -derivedDataPath "${BUILD_DIR}" \
    -destination "platform=macOS" \
    build 2>&1 | tail -8

BUILD_EXIT=${PIPESTATUS[0]}
if [ $BUILD_EXIT -ne 0 ]; then
    echo ""
    echo "✗ Build failed. Open in Xcode:"
    echo "  open ${PROJECT_DIR}/${PROJECT_NAME}.xcodeproj"
    exit 1
fi

echo ""
echo "✓ Build succeeded!"

APP_PATH=$(find "${BUILD_DIR}" -name "${PROJECT_NAME}.app" -type d | head -1)

if [ -z "$APP_PATH" ]; then
    echo "✗ Could not locate built app."
    echo "  Try: open ${PROJECT_DIR}/${PROJECT_NAME}.xcodeproj"
    exit 1
fi

echo ""
echo "→ Summoning Heimdall..."
open "${APP_PATH}"

echo ""
echo "✓ Heimdall is watching from your menu bar."
echo ""
echo "  The Bifrost gate is open:"
echo "    • FSEvents file monitoring"
echo "    • On-device AI scoring (Foundation Models)"
echo "    • Smart file clustering"
echo "    • Conversational notifications"
echo "    • Predictive pre-pull suggestions"
echo "    • Idle-time background learning"
echo "    • iCloud cross-Mac sync"
echo ""
echo "  Siri shortcuts:"
echo "    • \"Clean my desktop with Heimdall\""
echo "    • \"What has Heimdall learned?\""
echo "    • \"Pause Heimdall\""
echo ""
echo "  Open in Xcode:"
echo "    open ${PROJECT_DIR}/${PROJECT_NAME}.xcodeproj"
