#!/usr/bin/env bash
# Usage: bash tests/build_desktop.sh <windows-x64|macos-arm64> <output dir> [CMake options]
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
platform=$1
mkdir -p "$2"
out=$(cd "$2" && pwd)
shift 2
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cd "$work"
git clone --quiet --depth 1 --branch 5.18.1 -c core.autocrlf=false https://github.com/luanti-org/luanti.git engine
test "$(git -C engine rev-parse HEAD)" = d4692a50d06084b2ad422a8c6b050693563225af
case "$platform-$(uname -s)-$(uname -m)" in
    windows-x64-MSYS*_NT-*-x86_64|windows-x64-MINGW*_NT-*-x86_64|windows-x64-CLANG*_NT-*-x86_64) os=windows ;;
    macos-arm64-Darwin-arm64) os=macos ;;
    *) echo "Unsupported build host for $platform" >&2; exit 1 ;;
esac
git -C engine apply "$root/docs/build/luanti-5.18.1-$os.patch"
if [[ ${GITHUB_REF:-} == refs/tags/luanti-v* ]]; then
    mod_tag=${GITHUB_REF#refs/tags/luanti-}
    number='(0|[1-9][0-9]*)'
    [[ "$mod_tag" =~ ^v$number[.]$number[.]$number$ ]]
    release_url=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/releases/download/$mod_tag
    curl -fsSL --retry 3 "$release_url/codebot.zip" -o codebot.zip
    curl -fsSL --retry 3 "$release_url/codebot.zip.sha256" -o codebot.zip.sha256
    sha256sum codebot.zip | diff -u codebot.zip.sha256 -
    unzip -q codebot.zip
else
    git -C "$root" archive --format=tar --prefix=codebot/ HEAD | tar -xf -
fi

opts=(
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DBUILD_CLIENT=ON -DBUILD_SERVER=OFF
    -DBUILD_UNITTESTS=OFF -DREQUIRE_LUAJIT=ON -DENABLE_CURL=ON -DENABLE_GETTEXT=ON
    -DENABLE_LEVELDB=OFF -DENABLE_POSTGRESQL=OFF -DENABLE_REDIS=OFF
)
if [[ $os == windows ]]; then
    opts+=(-DCMAKE_C_COMPILER=clang
        -DCMAKE_CXX_COMPILER=clang++ -DENABLE_LTO=OFF -DPRECOMPILE_HEADERS=ON -DRUN_IN_PLACE=ON)
    prefix=$work/stage/Luanti-Codebot
else
    brew_prefix=$(brew --prefix)
    export PKG_CONFIG_PATH="$brew_prefix/opt/zlib/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
    opts+=(-DCMAKE_FIND_FRAMEWORK=LAST -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0
        -DCMAKE_PREFIX_PATH="$brew_prefix/opt/gettext;$brew_prefix/opt/zlib;$brew_prefix/opt/sdl2-compat;$brew_prefix"
        -DCMAKE_INSTALL_RPATH="$brew_prefix/lib" -DENABLE_SOUND=ON -DRUN_IN_PLACE=OFF)
    prefix=$work/stage
fi

cmake -S engine -B build -G Ninja "${opts[@]}" -DCMAKE_INSTALL_PREFIX="$prefix" "$@"
cmake --build build --parallel "${BUILD_JOBS:-2}"
cmake --install build

if [[ $os == windows ]]; then
    app=$prefix
    exe=$app/bin/luanti.exe
    bash engine/util/bundle_dlls.sh "$exe" "$app/bin"
    cp /clang64/bin/SDL3.dll "$app/bin/"
    resources=$app
    mkdir -p "$resources/licenses"
    (
        cd "$app/bin"
        for dll in *.dll; do pacman -Qoq "/clang64/bin/$dll"; done
    ) | sort -u > "$work/packages.txt"
    while read -r package; do
        pacman -Ql "$package" | awk '$2 ~ /\/share\/licenses\// && $2 !~ /\/$/ { print $2 }'
    done < "$work/packages.txt" > "$work/licenses.txt"
    while IFS= read -r notice; do
        destination=$resources/licenses/${notice#*/share/licenses/}
        mkdir -p "$(dirname "$destination")"
        cp "$notice" "$destination"
    done < "$work/licenses.txt"
    cp "$work/packages.txt" "$resources/licenses/"
else
    app=$prefix/Luanti-Codebot.app
    mv "$prefix/luanti.app" "$app"
    exe=$app/Contents/MacOS/luanti
    resources=$app/Contents/Resources
    plist=$app/Contents/Info.plist
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier org.luanti.codebot.experimental' "$plist"
    /usr/libexec/PlistBuddy -c 'Set :CFBundleName Luanti-Codebot' "$plist"
    /usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName Luanti-Codebot' "$plist"
    # SDL2-compat loads SDL3 dynamically, so CMake's bundle fixup can miss it.
    sdl3=$app/Contents/Frameworks/libSDL3.dylib
    cp -L "$brew_prefix/opt/sdl3/lib/libSDL3.dylib" "$sdl3"
    chmod u+w "$sdl3"
    install_name_tool -id @loader_path/libSDL3.dylib "$sdl3"
    for formula in freetype gettext gmp jpeg-turbo libogg libpng libvorbis luajit libzip sdl2-compat sdl3 zlib zstd brotli bzip2 libiconv xz openssl@3 openssl@4 sqlite; do
        formula_prefix=$brew_prefix/opt/$formula
        for notice in "$formula_prefix"/LICENSE* "$formula_prefix"/COPYING* "$formula_prefix"/Copyright*; do
            [[ -f $notice ]] || continue
            mkdir -p "$resources/licenses/$formula"
            cp "$notice" "$resources/licenses/$formula/"
        done
    done
fi

mkdir -p "$resources/licenses" "$resources/patches"
cp engine/LICENSE.txt engine/COPYING.LESSER "$resources/licenses/"
cp "$root/docs/build/luanti-5.18.1-$os.patch" "$resources/patches/"
if [[ $os == macos ]]; then
    codesign --force --deep -s - "$app"
    codesign --verify --deep --strict "$app"
    for binary in "$exe" "$app"/Contents/Frameworks/*.dylib; do
        otool -L "$binary" | awk '
            NR > 1 && $1 !~ /^(@|\/usr\/lib\/|\/System\/Library\/)/ { print; failed=1 }
            END { exit failed }
        '
    done
else
    # Keep the compiler's DLLs off PATH when testing the installed client.
    export PATH="/usr/bin:$(cygpath -u "$SYSTEMROOT")/System32"
fi
"$exe" --version > "$work/version.txt" 2>&1
cat "$work/version.txt"
grep -q LuaJIT "$work/version.txt"
if [[ -z ${MINECLONIA:-} ]]; then
    bash "$root/tests/get_mineclonia.sh" "$work/game"
    export MINECLONIA=$work/game/mineclonia
fi
CODEBOT_TEST_MOD="$work/codebot" LUANTI_EXE="$exe" WORKER_TESTS=active \
    bash "$root/tests/run.sh" 'worker: automatic worker serves frozen game steps'

archive=$out/luanti-codebot-$platform
if [[ $os == windows ]]; then
    (cd "$work/stage" && zip -qr "$archive.zip" Luanti-Codebot)
else
    ditto -c -k --keepParent "$app" "$archive.zip"
fi
git -C engine add -A -- src
git -C engine archive --format=tar.gz --prefix=luanti-5.18.1/ \
    -o "$archive-source.tar.gz" "$(git -C engine write-tree)"
