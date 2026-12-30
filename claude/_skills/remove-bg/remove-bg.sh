#!/bin/bash
# usage: remove-bg.sh [options] IMAGE... (all images in one folder)
set -euo pipefail

skill=$(dirname "$(readlink -f "$0")")
options=()
names=()
folder=
while (($#)); do
    case $1 in
        --model) options+=("$1" "$2"); shift ;;
        -*) options+=("$1") ;;
        *)
            path=$(realpath -e -- "$1")
            if [[ -n $folder && $folder != "${path%/*}" ]]; then
                echo "all images must be in one folder" >&2
                exit 2
            fi
            folder=${path%/*}
            names+=("./${path##*/}")
            ;;
    esac
    shift
done
if ((${#names[@]} == 0)); then
    echo "no image given" >&2
    exit 2
fi

export BGRM_DIR=$folder
DOCKER_UID=$(id -u)
DOCKER_GID=$(id -g)
export DOCKER_UID DOCKER_GID

compose=(docker compose -f "$skill/compose.yaml")
trap '"${compose[@]}" down >/dev/null 2>&1' EXIT
"${compose[@]}" build --quiet
"${compose[@]}" run --rm remove-bg "${options[@]}" "${names[@]}"
