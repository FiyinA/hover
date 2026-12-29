#!/bin/bash
# Fetches what the Linux build needs and the repository does not hold, each file at a fixed version and checked against the
# checksum written here, as scripts/windows/deps.ps1 does for Windows. Usage: deps.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
cache=$PWD/.linux-deps
mkdir -p "$cache"

pinned() { # name, address, sha256
    local file="$cache/$1"
    if ! echo "$3  $file" | sha256sum -c --status 2>/dev/null; then
        curl -fsSL --retry 3 --proto '=https' -o "$file.new" "$2"
        echo "$3  $file.new" | sha256sum -c --status || { rm -f "$file.new"; echo "$1 is not the expected file" >&2; exit 1; }
        mv "$file.new" "$file"
    fi
}

letters() { # the letters a network knows, one a line, in its order
    python3 -I -c 'import sys
out, inside = [], False
for line in open(sys.argv[1], encoding="utf-8").read().split("\n"):
    if line.strip() == "character_dict:": inside = True
    elif inside and line.startswith("  - "):
        c = line[4:]
        if len(c) > 1 and c[0] == c[-1] == "\x27": c = c[1:-1].replace("\x27\x27", "\x27")
        elif len(c) > 1 and c[0] == c[-1] == "\"": c = __import__("json").loads(c)
        out.append(c)
    elif inside: break
open(sys.argv[2], "w", encoding="utf-8").write("".join(c + "\n" for c in out))' "$cache/$1.yml" "$reading/$1.txt"
}

# QuickJS-ng (MIT): runs the tools Holo writes, in a process without any right (Sources/Windows/HoverSandbox).
pinned quickjs-0.19.0.zip https://github.com/quickjs-ng/quickjs/releases/download/v0.19.0/quickjs-amalgam.zip \
    755a7a2f1c432402e31d7b7e903be09ce30d73a3be6ed4c9f219e1c0621946c7
to=Sources/Windows/HoverSandbox/quickjs
mkdir -p "$to"
python3 -I -c 'import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
for name in ("quickjs-amalgam.c", "quickjs.h"): open(sys.argv[2] + "/" + name, "wb").write(z.read(name))' "$cache/quickjs-0.19.0.zip" "$to"

# ONNX Runtime (MIT): runs the voice model on this PC.
case $(uname -m) in
    x86_64) arch=x64 hash=bb169b7e374731730d2ae406fb39de7be4b315f413a9132efe896261c31bb503 ;;
    aarch64) arch=aarch64 hash=81a46251dd90da4122f4b9ceb4433f836fbc79ee1eddffca7c09033af81a1939 ;;
    *) echo "no voice model runtime for $(uname -m)" >&2; exit 1 ;;
esac
name=onnxruntime-linux-$arch-1.32.0
pinned "$name.tgz" "https://github.com/microsoft/onnxruntime/releases/download/v1.32.0/$name.tgz" "$hash"
rm -rf "$cache/$name"
tar -xzf "$cache/$name.tgz" -C "$cache" --no-same-owner
to=Sources/Windows/CHoverWin/onnxruntime
mkdir -p "$to"
cp "$cache/$name"/include/onnxruntime_*c_api.h "$cache/$name"/include/onnxruntime_error_code.h "$to"
bin=$cache/bin-$(uname -m)
mkdir -p "$bin"
cp -L "$cache/$name/lib/libonnxruntime.so" "$bin/"
cp "$cache/$name/LICENSE" "$cache/$name/ThirdPartyNotices.txt" "$bin/"
# PaddleOCR's networks (Apache 2.0): read the words on the screen (Sources/Linux/CHover/reading.cpp).
reading=$cache/Reading
mkdir -p "$reading"
paddle=https://huggingface.co/PaddlePaddle
pinned lines.onnx "$paddle/PP-OCRv6_small_det_onnx/resolve/28fe5895c24fd108c19eb3e8479f4ab385fbfc62/inference.onnx" \
    d73e0058b7a8086bbd57f3d10b8bcd4ff95363f67e06e2762b5e814fe9c9410e
cp "$cache/lines.onnx" "$reading/"
pinned letters.onnx "$paddle/PP-OCRv6_small_rec_onnx/resolve/b8f84f0b80c529de40b4fbb3544b84fa7233a513/inference.onnx" \
    5435fd747c9e0efe15a96d0b378d5bd157e9492ed8fd80edf08f30d02fa24634
cp "$cache/letters.onnx" "$reading/"
pinned letters.yml "$paddle/PP-OCRv6_small_rec_onnx/resolve/b8f84f0b80c529de40b4fbb3544b84fa7233a513/inference.yml" \
    ab078671bb49f06228eadccd34f1bb501e157f7a047095ffb943ba81512c77d1
letters letters
pinned cyrillic.onnx "$paddle/cyrillic_PP-OCRv5_mobile_rec_onnx/resolve/2cef88145434beb8afa9dd82d77d799eb1ad7b29/inference.onnx" \
    5371ee1ddaa7983cc62d0818d99e982b6804638c85e4f960d59a574094e172e5
cp "$cache/cyrillic.onnx" "$reading/"
pinned cyrillic.yml "$paddle/cyrillic_PP-OCRv5_mobile_rec_onnx/resolve/2cef88145434beb8afa9dd82d77d799eb1ad7b29/inference.yml" \
    5c76cc91fa98410178a09f498db10050d0ec1634a660053d3005ab7be581f501
letters cyrillic
pinned korean.onnx "$paddle/korean_PP-OCRv5_mobile_rec_onnx/resolve/5c6f574b8e2230adf4287b33e736d71b9fabd28e/inference.onnx" \
    92f0b7785e64fc9090106a241cf4c1eb97472824558272751b88a2a4476d3a08
cp "$cache/korean.onnx" "$reading/"
pinned korean.yml "$paddle/korean_PP-OCRv5_mobile_rec_onnx/resolve/5c6f574b8e2230adf4287b33e736d71b9fabd28e/inference.yml" \
    f757fa1c40e99edcf27e9cce879b93eb2a51fa46f5ef39095689b8c37dd75998
letters korean
pinned arabic.onnx "$paddle/arabic_PP-OCRv5_mobile_rec_onnx/resolve/14aaedcd75825982689ecf5cd64ab33ee083215a/inference.onnx" \
    799113ebf267fbe742deb99eb36e8d42c9ddc5291ceacf92add41b4d52a59110
cp "$cache/arabic.onnx" "$reading/"
pinned arabic.yml "$paddle/arabic_PP-OCRv5_mobile_rec_onnx/resolve/14aaedcd75825982689ecf5cd64ab33ee083215a/inference.yml" \
    21368419e6c016c31db55d316d59e11c128e1913e6e6fe10287084710043d3a6
letters arabic
echo "Linux dependencies are ready ($arch)"
