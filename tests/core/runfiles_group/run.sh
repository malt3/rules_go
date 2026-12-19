#!/usr/bin/env bash
set -eu
actual=$("$1")
[[ "$actual" == "transitive Go runfile" ]]
