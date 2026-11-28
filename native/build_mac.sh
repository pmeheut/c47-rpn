#!/bin/bash
# Kept for habit: the Mac build is now native/build_engine.sh <model> mac.
exec "$(dirname "$0")/build_engine.sh" "${1:-c47}" mac
