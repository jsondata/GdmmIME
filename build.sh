#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
deps="$PWD/.build/deps"
build="$PWD/.build"
app="$build/gdmm.app"
ice_rev=a324536f15d62f0f46315c4ee93f58d01d294342
mkdir -p "$deps"
if [[ ! -f "$deps/Squirrel.pkg" ]]; then
    curl -fL --retry 2 -o "$deps/Squirrel.pkg.part" https://github.com/rime/squirrel/releases/download/1.1.2/Squirrel-1.1.2.pkg
    mv "$deps/Squirrel.pkg.part" "$deps/Squirrel.pkg"
fi
(cd "$deps" && shasum -a 256 -c <<< '614746013212937623d5bbab9901e9c43d1ec937aa32307d6b6092a05e308287  Squirrel.pkg')
upstream="$deps/squirrel/Payload/Squirrel.app/Contents"
if [[ ! -f "$upstream/Frameworks/librime.1.dylib" ]]; then
    pkgutil --expand-full "$deps/Squirrel.pkg" "$deps/squirrel"
fi
if [[ ! -d "$deps/ice/.git" ]]; then
    git init -q "$deps/ice"
fi
if [[ $(git -C "$deps/ice" rev-parse HEAD 2>/dev/null || true) != "$ice_rev" ]]; then
    git -C "$deps/ice" fetch --depth=1 https://github.com/iDvel/rime-ice.git "$ice_rev"
    git -C "$deps/ice" checkout -q --detach FETCH_HEAD
fi
checkout_source() {
    local project="$1" ref="$2" revision="$3" directory="$deps/$1-source"
    if [[ ! -d "$directory" ]]; then
        git clone --depth 1 --branch "$ref" "https://github.com/rime/$project.git" "$directory"
    fi
    [[ "$(git -C "$directory" rev-parse HEAD)" == "$revision" ]]
}
checkout_source squirrel 1.1.2 876adebaf2f612951dcdca8a591de65401222b9a
checkout_source librime 1.16.0 a251145d3aafa33871824a40bbec04c966bd8b56
stage="$(mktemp -d "$build/stage.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
contents="$stage/gdmm.app/Contents"
shared="$stage/data"
mkdir -p "$contents/"{MacOS,Resources,Frameworks,SharedSupport/en_dicts} "$shared/"{cn_dicts,en_dicts}
cp Resources/Info.plist "$contents/"
pair_key=$(shasum -a 256 Sources/CompilePairs.swift Resources/Predictions.tsv "$deps/ice/cn_dicts/base.dict.yaml" | shasum -a 256 | cut -d' ' -f1)
pairs="$build/pairs-$pair_key.tsv"
if [[ ! -s "$pairs" ]]; then
    xcrun swiftc -O -module-cache-path "$build/modules" Sources/CompilePairs.swift -o "$stage/compile-pairs"
    "$stage/compile-pairs" "$deps/ice/cn_dicts/base.dict.yaml" Resources/Predictions.tsv "$pairs"
fi
cp "$pairs" "$contents/Resources/Predictions.tsv"
cp Packaging/重新启用猫猫输入法.command "$contents/Resources/"
for locale in zh-Hans en; do
    mkdir -p "$contents/Resources/$locale.lproj"
    plutil -convert binary1 -o "$contents/Resources/$locale.lproj/InfoPlist.strings" Resources/InfoPlist.strings
done
cp Resources/*.yaml "$shared/"
cp "$upstream/Frameworks/librime.1.dylib" "$contents/Frameworks/"
cp "$upstream/Resources/LICENSE.txt" "$contents/Resources/Squirrel-LICENSE.txt"
cp "$deps/ice/LICENSE" "$contents/Resources/Rime-Ice-LICENSE.txt"
cp "$deps/ice/"{default.yaml,rime_ice.dict.yaml,melt_eng.dict.yaml,melt_eng.schema.yaml} "$shared/"
cp "$deps/ice/cn_dicts/"{8105,base,ext,tencent,others}.dict.yaml "$shared/cn_dicts/"
cp "$deps/ice/en_dicts/"{en.dict.yaml,en_ext.dict.yaml,cn_en.txt} "$shared/en_dicts/"
# Precompile the dictionaries in an isolated build profile. Cache across UI-only rebuilds.
data_key=$(shasum -a 256 Sources/CompileData.c Resources/{*.custom,*.dict,*.schema}.yaml "$deps/librime-source/src/rime_api.h" \
    "$upstream/Frameworks/librime.1.dylib" "$deps/ice/"*.yaml "$deps/ice/cn_dicts/"*.yaml \
    "$deps/ice/en_dicts/"*.yaml "$deps/ice/en_dicts/cn_en.txt" | shasum -a 256 | cut -d' ' -f1)
compiled="$build/data-$data_key"
if [[ ! -d "$compiled" ]]; then
    mkdir "$stage/profile"
    cp Resources/*.custom.yaml "$stage/profile/"
    xcrun clang -I "$deps/librime-source/src" Sources/CompileData.c "$contents/Frameworks/librime.1.dylib" \
        -Wl,-rpath,"$contents/Frameworks" -o "$stage/compile-data"
    "$stage/compile-data" "$shared" "$stage/profile"
    for table in default.yaml gdmm.schema.yaml gdmm_exact.schema.yaml cat_exact.prism.bin melt_eng.schema.yaml {cat_pinyin,melt_eng}.{table,prism}.bin; do
        test -s "$stage/profile/build/$table"
    done
    mv "$stage/profile/build" "$compiled"
fi
cp -R "$compiled" "$contents/SharedSupport/build"
# Read-only modes must disable both Rime learners, including the English table.
# Derive from resolved schemas so the two modes always use the same dictionaries.
for schema in gdmm gdmm_exact; do
    input="$contents/SharedSupport/build/$schema.schema.yaml"
    output="$contents/SharedSupport/build/${schema}_quiet.schema.yaml"
    [[ $(grep -c 'enable_user_dict: true' "$input") == 2 ]]
    sed -e "s/schema_id: $schema$/schema_id: ${schema}_quiet/" \
        -e 's/enable_user_dict: true/enable_user_dict: false/g' "$input" > "$output"
    grep -q "schema_id: ${schema}_quiet" "$output"
done
cp "$shared/en_dicts/cn_en.txt" "$contents/SharedSupport/en_dicts/"
swift -module-cache-path "$build/modules" "$PWD/Sources/GenerateIcon.swift" "$contents/Resources/Cat.pdf"
cp Resources/squirrel.yaml "$contents/SharedSupport/build/"
cp "$deps/librime-source/LICENSE" "$contents/Resources/librime-LICENSE.txt"
./compile-frontend.sh "$contents" --universal
test -x "$contents/MacOS/GdmmIME"
xcrun lipo "$contents/MacOS/GdmmIME" -verify_arch arm64 x86_64
codesign --force --sign - "$contents/Frameworks/librime.1.dylib"
codesign --force --sign - "${contents%/Contents}"
codesign --verify --deep --strict "${contents%/Contents}"
if [[ -d "$app" ]]; then
    mv "$app" "$stage/previous.app"
fi
mv "${contents%/Contents}" "$app"
printf '%s\n' "$app"
