#!/bin/bash
# Formats Swift files in place. Pass paths, or nothing for the whole project.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
paths=("$@"); [[ ${#paths[@]} -gt 0 ]] || paths=(Package.swift Sources Tests)
swift format format --in-place --parallel --recursive "${paths[@]}"
