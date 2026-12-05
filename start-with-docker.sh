#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$script_dir"

if ! docker image inspect text-poker-game >/dev/null 2>&1; then
    echo 'Image "text-poker-game" not found. Building image...'
    docker build -t text-poker-game .
fi

exec docker run -it --name thunder-poker --rm text-poker-game "$@"
