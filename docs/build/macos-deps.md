# Private dependencies on Apple Silicon

Optional companion to the [macOS build](README.md#macos). Start in the
new working directory from **Prepare sources**. This recipe uses Apple
command line tools, pkg-config and existing native Homebrew libraries
for SDL2 compatibility, SDL3, libpng, JPEG, FreeType, zlib, zstd, gettext
and GMP. It leaves those installations alone. The publisher downloads
are for building Luanti. No download step runs in the mod.

The tested host ran macOS 27.3 on arm64 with Apple Clang 21. Versions
and archive hashes below identify that test. Run the commands in one
Bash session. Stop on any checksum failure and verify upstream changes.

```sh
set -e
cd "$LAB"
mkdir -p downloads deps tools
cd downloads
release=https://github.com/Kitware/CMake/releases/download/v3.31.8
curl -fLsS "$release/cmake-3.31.8-macos-universal.tar.gz" -o cmake.tgz
jit=b82d612fe6d4d9901e63cb9fb9d7ddd201b03180
curl -fLsS "https://codeload.github.com/LuaJIT/LuaJIT/tar.gz/$jit" -o luajit.tgz
curl -fLsS https://libzip.org/download/libzip-1.11.4.tar.xz -o libzip.tar.xz
curl -fLsS https://downloads.xiph.org/releases/ogg/libogg-1.3.5.tar.xz -o libogg.tar.xz
curl -fLsS https://downloads.xiph.org/releases/vorbis/libvorbis-1.3.7.tar.xz -o libvorbis.tar.xz
shasum -a 256 -c - <<'SUMS'
d1449f969c54d5c00886d5b643340d493dfb3c81cb39ee29b35453395c11ebf7  cmake.tgz
f3d3ac2702e8fac5e7db30d8ac8092e5180113f769d6f5ae0ac88d1f79c2ae9e  luajit.tgz
8a247f57d1e3e6f6d11413b12a6f28a9d388de110adc0ec608d893180ed7097b  libzip.tar.xz
c4d91be36fc8e54deae7575241e03f4211eb102afb3fc0775fbbc1b740016705  libogg.tar.xz
b33cc4934322bcbf6efcbacf49e3ca01aadbea4114ec9589d1b1e9d20f72954b  libvorbis.tar.xz
SUMS
tar xf cmake.tgz -C "$LAB/tools"
for f in luajit.tgz libzip.tar.xz libogg.tar.xz libvorbis.tar.xz; do
  tar xf "$f" -C "$LAB"
done
cd "$LAB"
export PATH="$LAB/tools/cmake-3.31.8-macos-universal/CMake.app/Contents/bin:$PATH"
export PKG_CONFIG_PATH="$LAB/deps/lib/pkgconfig:$(brew --prefix)/opt/zlib/lib/pkgconfig"
export MACOSX_DEPLOYMENT_TARGET=$(sw_vers -productVersion | cut -d. -f1,2)
nice -n 12 make -C "LuaJIT-$jit" -j2 BUILDMODE=static PREFIX="$LAB/deps"
make -C "LuaJIT-$jit" BUILDMODE=static PREFIX="$LAB/deps" install
cmake -S libzip-1.11.4 -B zipbuild -DCMAKE_INSTALL_PREFIX="$LAB/deps" \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DBUILD_TOOLS=OFF \
  -DBUILD_REGRESS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_DOC=OFF \
  -DENABLE_COMMONCRYPTO=OFF -DENABLE_OPENSSL=OFF -DENABLE_GNUTLS=OFF \
  -DENABLE_MBEDTLS=OFF -DENABLE_BZIP2=OFF -DENABLE_LZMA=OFF -DENABLE_ZSTD=OFF
nice -n 12 cmake --build zipbuild --parallel 2
cmake --install zipbuild
for s in libogg-1.3.5 libvorbis-1.3.7; do
  cmake -S "$s" -B "build-$s" -DCMAKE_INSTALL_PREFIX="$LAB/deps" \
    -DCMAKE_PREFIX_PATH="$LAB/deps" -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF
  nice -n 12 cmake --build "build-$s" --parallel 2
  cmake --install "build-$s"
done
```

Return to the [macOS commands](README.md#macos). Check that CMake
selects the private LuaJIT. To pin the selection add these arguments
to the engine configuration command.

```sh
-DLUA_INCLUDE_DIR="$LAB/deps/include/luajit-2.1" \
-DLUA_LIBRARY="$LAB/deps/lib/libluajit-5.1.a"
```

The libzip build here is for game content archives. It omits optional
codecs and encrypted archive support. Choose the host deployment target
when using current Homebrew libraries. The test used a 14.0 target for
private dependencies and 27.0 for Luanti. Several existing Homebrew
libraries required 27.2, so this was only tested on the build machine.
