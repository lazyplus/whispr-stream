#!/bin/bash
# Prepare an Apple Silicon Mac to build and run WhisprStream.
set -euo pipefail

cd "$(dirname "$0")"
PROJECT_ROOT="$(pwd)"
VENV="${VENV:-$PROJECT_ROOT/.venv}"

if [ "$(uname -m)" != "arm64" ]; then
    echo "error: WhisprStream requires an Apple Silicon Mac (arm64)" >&2
    exit 1
fi

PYTHON="${PYTHON:-}"
if [ -z "$PYTHON" ]; then
    if command -v python3.12 >/dev/null 2>&1; then
        PYTHON="$(command -v python3.12)"
    elif command -v python3 >/dev/null 2>&1; then
        PYTHON="$(command -v python3)"
    else
        echo "error: install Python 3.12 or later and retry" >&2
        exit 1
    fi
fi

PYTHON_VERSION="$("$PYTHON" -c 'import sys; print(f"{sys.version_info[0]}.{sys.version_info[1]}")')"
if ! "$PYTHON" -c 'import sys; sys.exit(sys.version_info[:2] < (3, 12))'; then
    echo "error: use Python 3.12 or later for the MLX environment (found $PYTHON_VERSION)" >&2
    echo "       select an installed version with PYTHON=/path/to/python ./setup-mac.sh" >&2
    exit 1
fi

REQUIREMENTS=requirements-macos-arm64.txt
if [ "$PYTHON_VERSION" != "3.12" ]; then
    REQUIREMENTS=requirements-macos-arm64-newer-python.txt
fi

if [ -x "$VENV/bin/python" ]; then
    VENV_PYTHON_VERSION="$("$VENV/bin/python" -c 'import sys; print(f"{sys.version_info[0]}.{sys.version_info[1]}")')"
    if [ "$VENV_PYTHON_VERSION" != "$PYTHON_VERSION" ]; then
        echo "error: $VENV uses Python $VENV_PYTHON_VERSION. Move it aside before setting up Python $PYTHON_VERSION." >&2
        exit 1
    fi
fi

echo "▸ creating virtual environment at $VENV"
"$PYTHON" -m venv "$VENV"
"$VENV/bin/python" -m pip install --upgrade pip
echo "▸ installing Apple Silicon ASR dependencies"
"$VENV/bin/python" -m pip install -r "$REQUIREMENTS"
"$VENV/bin/python" -m pip install --no-deps -r requirements-macos-arm64-nodeps.txt

echo "✓ setup complete"
echo "  next: ./WhisprStream/build.sh"
echo "  then: open WhisprStream.app"
