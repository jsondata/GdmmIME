#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
deps="$PWD/.build/deps"
build="$PWD/.build"
app="$build/gdmm.app"
ice_rev=a324536f15d62f0f46315c4ee93f58d01d294342
wubi_rev=3c3ae84262477f41dadb20aff6bc2b39fa3b38de
wubi="$deps/rime-wubi-source"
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
if [[ ! -d "$wubi/.git" ]]; then
    git init -q "$wubi"
fi
if [[ $(git -C "$wubi" rev-parse HEAD 2>/dev/null || true) != "$wubi_rev" ]]; then
    git -C "$wubi" fetch --depth=1 https://github.com/rime/rime-wubi.git "$wubi_rev"
    git -C "$wubi" checkout -q --detach FETCH_HEAD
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
cp "$wubi/LICENSE" "$contents/Resources/Rime-Wubi-LICENSE.txt"
cp "$wubi/AUTHORS" "$contents/Resources/Rime-Wubi-AUTHORS.txt"
cp "$wubi/wubi86.dict.yaml" "$shared/"
cp "$deps/ice/"{default.yaml,rime_ice.dict.yaml,melt_eng.dict.yaml,melt_eng.schema.yaml} "$shared/"
cp "$deps/ice/cn_dicts/"{8105,base,ext,tencent,others}.dict.yaml "$shared/cn_dicts/"
cp "$deps/ice/en_dicts/"{en.dict.yaml,en_ext.dict.yaml,cn_en.txt} "$shared/en_dicts/"
# Precompile the dictionaries in an isolated build profile. Cache across UI-only rebuilds.
data_key=$(shasum -a 256 Sources/CompileData.c Resources/{*.custom,*.dict,*.schema}.yaml "$wubi/wubi86.dict.yaml" "$deps/librime-source/src/rime_api.h" \
    "$upstream/Frameworks/librime.1.dylib" "$deps/ice/"*.yaml "$deps/ice/cn_dicts/"*.yaml \
    "$deps/ice/en_dicts/"*.yaml "$deps/ice/en_dicts/cn_en.txt" | shasum -a 256 | cut -d' ' -f1)
compiled="$build/data-$data_key"
if [[ ! -d "$compiled" ]]; then
    mkdir "$stage/profile"
    cp Resources/*.custom.yaml "$stage/profile/"
    xcrun clang -I "$deps/librime-source/src" Sources/CompileData.c "$contents/Frameworks/librime.1.dylib" \
        -Wl,-rpath,"$contents/Frameworks" -o "$stage/compile-data"
    "$stage/compile-data" "$shared" "$stage/profile"
    for table in default.yaml {gdmm,gdmm_exact,gdmm_wubi,gdmm_mixed,gdmm_mixed_exact,melt_eng}.schema.yaml \
        cat_exact.prism.bin {cat_pinyin,wubi86,melt_eng}.{table,prism}.bin; do
        test -s "$stage/profile/build/$table"
    done
    mv "$stage/profile/build" "$compiled"
fi
cp -R "$compiled" "$contents/SharedSupport/build"
# Derive read-only schemas from the resolved tables so privacy mode keeps the same candidates.
for schema in gdmm gdmm_exact gdmm_wubi gdmm_mixed gdmm_mixed_exact; do
    input="$contents/SharedSupport/build/$schema.schema.yaml"
    output="$contents/SharedSupport/build/${schema}_quiet.schema.yaml"
    case "$schema" in
        gdmm_wubi) learners=1 ;;
        gdmm_mixed*) learners=3 ;;
        *) learners=2 ;;
    esac
    [[ $(grep -c 'enable_user_dict: true' "$input") == "$learners" ]]
    sed -e "s/schema_id: $schema$/schema_id: ${schema}_quiet/" \
        -e 's/enable_user_dict: true/enable_user_dict: false/g' "$input" > "$output"
    grep -q "schema_id: ${schema}_quiet" "$output"
done
cp "$shared/en_dicts/cn_en.txt" "$contents/SharedSupport/en_dicts/"
swift -module-cache-path "$build/modules" "$PWD/Sources/GenerateIcon.swift" "$contents/Resources/Cat.pdf"
swift -module-cache-path "$build/modules" "$PWD/Sources/GenerateSkins.swift" "$contents/Resources/Skins"
if [[ -d Resources/Skins ]]; then
    for pkg in Resources/Skins/*.gdmm-skin; do
        [[ -f "$pkg" ]] || continue
        name="$(basename "$pkg" .gdmm-skin)"
        mkdir -p "$contents/Resources/Skins/$name"
        /usr/bin/ditto -x -k "$pkg" "$contents/Resources/Skins/$name"
    done
fi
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
