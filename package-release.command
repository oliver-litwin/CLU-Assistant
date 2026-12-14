#!/bin/bash
# Builds a shareable C.L.U. zip in dist/ without installing it and
# without embedding any private config (Google credentials etc.).
export CLU_PACKAGE_ONLY=1
unset CLU_GOOGLE_CONFIG
exec "$(cd "$(dirname "$0")" && pwd)/build-app.command"
