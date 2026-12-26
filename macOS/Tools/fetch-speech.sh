#!/bin/zsh
# The libraries that run Parakeet: sherpa-onnx 2.0.4 (Apache 2.0) with ONNX Runtime (MIT), as its authors publish them on NuGet, for both processors.
# Too large for the repository: put in build/speech, once checked. Tools/build.sh runs this one.
set -e
cd "${0:h}/.."
folder=build/speech version=2.0.4
names=(libsherpa-onnx-c-api.dylib libonnxruntime.dylib)
typeset -A sums=(
    arm64 25f092730705c8d9f8edbab94d18a8984c938675f4410d97b2652929f94f7b77
    x64 a05fa6501b3536d9360af9b8496019286f7f7b96e1a5a9f70fe8f17438260e70
)
[[ -f $folder/$version ]] && exit 0

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fetch() {
    local package="org.k2fsa.sherpa.onnx.runtime.osx-$1"
    curl -fsSL --retry 3 -o "$work/$1.zip" "https://api.nuget.org/v3-flatcontainer/$package/$version/$package.$version.nupkg"
    [[ $(shasum -a 256 "$work/$1.zip" | cut -d" " -f1) == $sums[$1] ]] || { echo "$package isn't the one expected." >&2; return 1; }
    unzip -qoj "$work/$1.zip" "runtimes/osx-$1/native/*.dylib" -d "$work/$1"
}
echo "Fetching sherpa-onnx…"
fetch arm64 & first=$!
fetch x64 & second=$!
wait $first
wait $second
rm -rf $folder
mkdir -p $folder
for name in $names; do lipo -create "$work/arm64/$name" "$work/x64/$name" -output $folder/$name; done
touch $folder/$version
