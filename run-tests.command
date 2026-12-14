#!/bin/bash
# Runs C.L.U.'s unit tests with Xcode's toolchain. Output also goes to
# $CLU_LOG_DIR/clu_test_output.txt (default .build/).
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export PATH="$DEVELOPER_DIR/usr/bin:$PATH"
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
LOG_DIR="${CLU_LOG_DIR:-$ROOT/.build}"
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/clu_test_output.txt"
echo "▸ Running C.L.U. tests..."
swift test 2>&1 | tee "$LOG_FILE"
STATUS=${PIPESTATUS[0]}
echo "TEST_EXIT_CODE=$STATUS" >> "$LOG_FILE"
if [ "$STATUS" -eq 0 ]; then echo "✅ All tests passed."; else echo "❌ Tests failed. Log: $LOG_FILE"; fi
