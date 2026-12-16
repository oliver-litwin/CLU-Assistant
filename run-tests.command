#!/bin/bash
# Runs CLU's unit tests with Xcode's toolchain. Output also goes to
# $CLU_LOG_DIR/clu_test_output.txt (default: the build cache, see below).
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export PATH="$DEVELOPER_DIR/usr/bin:$PATH"
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
# Same build cache as build-app.command, outside the (often iCloud-synced) sources.
SCRATCH="${CLU_SCRATCH_PATH:-$HOME/Library/Caches/CLU-build}"
mkdir -p "$SCRATCH"
LOG_DIR="${CLU_LOG_DIR:-$SCRATCH}"
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/clu_test_output.txt"
echo "▸ Running CLU tests..."
swift test --scratch-path "$SCRATCH" 2>&1 | tee "$LOG_FILE"
STATUS=${PIPESTATUS[0]}
echo "TEST_EXIT_CODE=$STATUS" >> "$LOG_FILE"
if [ "$STATUS" -eq 0 ]; then echo "✅ All tests passed."; else echo "❌ Tests failed. Log: $LOG_FILE"; fi
