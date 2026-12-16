#!/bin/sh
# Inspect a scratch candidate, never install it or launch the GUI.
set -eu
umask 077
case ${SCRATCH:-} in /*) ;; *) exit 2;; esac
cd "$(dirname "$0")/.."
out=$(cd -P "$SCRATCH" && pwd -P)
case "$out/" in //|"$(pwd -P)/"*|"${HOME:?}/"*) exit 2;; esac
export HOME="$out/home" CFFIXED_USER_HOME="$out/home" TMPDIR="$out/tmp"
unset PYTHONPATH PYTHONHOME
exec /usr/bin/python3 -I -B macos/verify_distribution.py "$out" "${1:?staged, signed or extracted}"
