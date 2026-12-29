#!/bin/sh
# In the container: builds, and shows only what is wrong.
HOVER_BUILD=${HOVER_BUILD:-/build} timeout 580 "$(dirname "$0")/build.sh" "$@" >"/tmp/build.log" 2>&1
code=$?
sed 's/\x1b\[[0-9;]*m//g' /tmp/build.log | grep -E '^/.*error:|undefined|^error:' | sort -u | cut -c1-240 | head -${MOST:-70}
echo "exit $code, $(sed 's/\x1b\[[0-9;]*m//g' /tmp/build.log | grep -cE '^/.*error:') errors"
[ $code = 0 ] || exit $code
# What the program looks for beside it.
cd "$(dirname "$0")/../.."
for out in "${HOVER_BUILD:-/build}"/out/Products/*-linux-*; do
    cp -ru Resources/SileroVAD.mlmodelc .linux-deps/Reading .linux-deps/bin-"$(uname -m)"/libonnxruntime.so "$out/"
done
for out in "${HOVER_BUILD:-/build}"/out/Products/*-linux-*; do
    mkdir -p "$out/Fonts"
    cp -ru Resources/Fonts/* Resources/Linux/* "$out/Fonts/"
    cp -ru Resources/Acts Resources/Legal Resources/HoverIcon.png "$out/"
done
