# Building Luanti with Codebot's in-process worker

This guide builds a desktop **client** for local single-player worlds.
The worker keeps WebUI and MCP responsive in the pause menu. The simulation
remains paused. Only the game thread can install, start or stop a program.
A player can send a program while paused for delivery when play resumes.

GitHub Releases has experimental Windows x64 and Apple Silicon macOS
clients with the matching Codebot adapter bundled. The macOS app is ad
hoc signed and requires macOS 26 or later. See the steps below to build
from source or check the worker in a local world.

| Platform | Build path | What to expect |
|---|---|---|
| Linux x86-64 with glibc | [Linux](#linux) | No engine patch on compatible dynamically linked builds |
| Windows x64 | [Windows](#windows) | Experimental Luanti 5.18.1 client and matching Windows Lua adapter |
| Apple Silicon macOS | [macOS](#macos) | Experimental Luanti 5.18.1 client and matching macOS Lua adapter |
| Other architectures, musl Linux, Intel Macs, BSD, Android and iOS | [Other platforms](#other-platforms) | No verified Codebot worker build |

## Prepare sources

Use a separate directory for each target. Native changes are specific to
the engine build. Only Lua and bundled assets go into the installed mod.
Keep the original game installation and any personal worlds separate.
Use a fresh test world. Never replace a working game with a test binary.

In a shell at the root of a Codebot Git checkout containing this guide,
choose an empty working directory. The examples below use a new directory
under the current user's home. On Windows use the MSYS2 CLANG64 shell.

```sh
GUIDE="$PWD/docs/build"
LAB=$(mktemp -d "$HOME/codebot-build.XXXXXXXX")
git archive --prefix=codebot/ HEAD | tar -xf - -C "$LAB"
cd "$LAB"
git clone --depth 1 --branch 5.18.1 https://github.com/luanti-org/luanti.git engine
```

Use the patches from the same checkout as the mod. The two patches
for a platform are a pair. Apply only that platform's pair, once, to
clean source trees. Rebuild the client when changing the engine patch.
The engine additions use LGPL-2.1-or-later and the Codebot changes use
GPL-3.0-or-later. Keep licences for bundled dependencies with any copies.

## Linux

First try a distribution client. Check `luanti --version` for LuaJIT and
use the [runtime check](#runtime-check). The worker has been exercised on
Linux x86-64 with glibc, Luanti 5.10.0 and dynamically linked LuaJIT.
To build from source, use the dependencies for your distribution in
[Luanti's Linux guide](https://github.com/luanti-org/luanti/blob/5.18.1/doc/compiling/linux.md).
Include development packages for LuaJIT, OpenSSL, zlib and glibc threads.
On Debian or Ubuntu these include libluajit-5.1-dev, libssl-dev, zlib1g-dev
and libc6-dev.

```sh
cmake -S engine -B build -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_CLIENT=ON -DBUILD_SERVER=OFF -DBUILD_UNITTESTS=OFF \
  -DRUN_IN_PLACE=ON -DREQUIRE_LUAJIT=ON -DENABLE_OPENSSL=ON
cmake --build build --parallel 2
mkdir -p engine/mods
cp -R codebot engine/mods/
engine/bin/luanti --version
ldd engine/bin/luanti | grep -E 'luajit|libcrypto|libz[.]|libc[.]'
```

Use `engine/` as the data directory. Ensure configuration reported that
LuaJIT and OpenSSL were found. The worker checks for the Lua C API,
glibc thread and pipe functions, zlib and libcrypto symbols in the game
process. An executable with hidden or missing symbols falls back even
when normal engine threads work. The startup log is the deciding check.

## Windows

Set up [MSYS2 CLANG64 and the Luanti dependencies](https://github.com/luanti-org/luanti/blob/5.18.1/doc/compiling/windows_msys2.md)
before preparing the sources. Include the CLANG64 packages for zlib,
LuaJIT, Ninja, SDL2 and SDL3. The tested client used Clang 23.1 and
CMake 4.5 with LuaJIT 2.1.1795877850.

```sh
git -C engine apply --check "$GUIDE/luanti-5.18.1-windows.patch"
git -C engine apply "$GUIDE/luanti-5.18.1-windows.patch"
(cd codebot && git apply --check "$GUIDE/codebot-windows.patch" &&
  git apply "$GUIDE/codebot-windows.patch")
cmake -S engine -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_C_COMPILER=clang \
  -DCMAKE_CXX_COMPILER=clang++ -DBUILD_CLIENT=ON -DBUILD_SERVER=OFF \
  -DBUILD_UNITTESTS=OFF -DENABLE_LTO=OFF -DPRECOMPILE_HEADERS=ON \
  -DREQUIRE_LUAJIT=ON -DENABLE_CURL=ON -DRUN_IN_PLACE=ON \
  -DENABLE_POSTGRESQL=OFF -DENABLE_REDIS=OFF -DENABLE_LEVELDB=OFF \
  -DENABLE_GETTEXT=ON
cmake --build build --parallel 2
cmake --install build --prefix "$LAB/Luanti-Codebot"
bash engine/util/bundle_dlls.sh Luanti-Codebot/bin/luanti.exe Luanti-Codebot/bin
cp /clang64/bin/SDL3.dll Luanti-Codebot/bin/
cp engine/LICENSE.txt engine/COPYING.LESSER Luanti-Codebot/
mkdir -p Luanti-Codebot/mods
cp -R codebot Luanti-Codebot/mods/
Luanti-Codebot/bin/luanti.exe --version
```

Use `Luanti-Codebot/` as the data directory. SDL2 compatibility builds
can need SDL3.dll even when the dependency collector misses it. Check
the executable from a normal Windows shell without the compiler on PATH.
Stock Windows Luanti lacks the experimental engine interface.

## macOS

Use a native arm64 shell and the Apple command line tools. See
[Luanti's macOS guide](https://github.com/luanti-org/luanti/blob/5.18.1/doc/compiling/macos.md)
for dependencies. Use an arm64 LuaJIT, CMake, pkg-config, SDL2, libzip,
libogg, libvorbis, FreeType, gettext, libpng, JPEG, GMP, zstd and zlib.
A system using SDL2 compatibility also needs SDL3. The Apple SDK supplies
OpenAL, curl and SQLite for the tested build. The [private prefix](macos-deps.md)
recipe covers missing tools and libraries without updating Homebrew.

The commands assume the working directory and variables from **Prepare
sources**. Use CMake 3.31.8 or another compatible version. Use a private
install prefix and an empty output directory. With all dependencies
already installed by Homebrew, omit any nonexistent private prefixes.

```sh
git -C engine apply --check "$GUIDE/luanti-5.18.1-macos.patch"
git -C engine apply "$GUIDE/luanti-5.18.1-macos.patch"
(cd codebot && git apply --check "$GUIDE/codebot-macos.patch" &&
  git apply "$GUIDE/codebot-macos.patch")
BREW=$(brew --prefix)
export PKG_CONFIG_PATH="$LAB/deps/lib/pkgconfig:$BREW/opt/zlib/lib/pkgconfig"
cmake -S engine -B build -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$LAB/stage" -DCMAKE_FIND_FRAMEWORK=LAST \
  -DCMAKE_PREFIX_PATH="$LAB/deps;$BREW/opt/gettext;$BREW/opt/zlib;$BREW/opt/sdl2;$BREW" \
  -DCMAKE_INSTALL_RPATH="$LAB/deps/lib;$BREW/lib" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DREQUIRE_LUAJIT=ON \
  -DENABLE_SOUND=ON -DENABLE_GETTEXT=ON -DBUILD_CLIENT=ON \
  -DBUILD_SERVER=OFF -DENABLE_LEVELDB=OFF -DENABLE_POSTGRESQL=OFF \
  -DENABLE_REDIS=OFF -DBUILD_UNITTESTS=OFF -DRUN_IN_PLACE=OFF
nice -n 12 cmake --build build --parallel 2
cmake --install build
app="$LAB/stage/Luanti-Codebot.app"
mv "$LAB/stage/luanti.app" "$app"
plist="$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier org.luanti.codebot.experimental" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName Luanti-Codebot" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Luanti-Codebot" "$plist"
mkdir -p "$app/Contents/Resources/mods"
cp -R codebot "$app/Contents/Resources/mods/"
```

When SDL2 is provided by sdl2-compat, it loads SDL3 at runtime. The bundle
tool can miss this dependency. Copy it into this new app **before signing**.

```sh
lib="$app/Contents/Frameworks/libSDL3.dylib"
cp -L "$BREW/opt/sdl3/lib/libSDL3.dylib" "$lib"
chmod u+w "$lib"
install_name_tool -id @loader_path/libSDL3.dylib "$lib"
```

Use local ad hoc signing for this private build. This does not produce
a notarized app. Keep signing scoped to the staged app. Check the paths
in the installed executable and its libraries with otool. Resolve missing
libraries before testing. Do not disable system protections.

```sh
codesign --force --deep -s - "$app"
codesign --verify --deep --strict "$app"
otool -L "$app/Contents/MacOS/luanti"
"$app/Contents/MacOS/luanti" --version
```

For this experimental build the default data directory is
`~/Library/Application Support/Luanti-Codebot/`. The environment
variable `LUANTI_USER_PATH` takes priority. The cache stays under `cache/`
in the selected data directory. The matched mod is in
`Contents/Resources/mods/codebot/` inside the app. Install just one
copy. Add a game through the game menu, or bundle Mineclonia under
`Contents/Resources/games/mineclonia/` before signing. Keep the app on
a compatible Mac. Libraries from Homebrew may require a newer OS than
the minimum deployment version printed by the compiler.

## Other platforms

The LuaJIT flag alone cannot give a new platform the worker interface.
Linux ARM, musl, BSD, Intel macOS, Windows ARM, Android and iOS do not
have a verified adapter in this release. Do not apply the Windows or
Apple Silicon patch to them. Use a normal build with the [upstream
platform instructions](https://github.com/luanti-org/luanti/tree/5.18.1/doc/compiling)
where available. Expect the ordinary listener only where the mod supports
the socket ABI and LuaJIT FFI. Otherwise use clipboard transfer. A tablet
browser connected to a desktop game does not build or run the worker.
Enabling network sharing on the desktop selects the ordinary listener.

## Runtime check

1. Start the built client, verify LuaJIT in `--version` and locate its
   user data directory. Install Mineclonia and enable Codebot for a new
   world. Quit before editing the configuration. Preserve existing entries
   in `secure.trusted_mods` and add Codebot only if you trust the mod.
2. Set these values in the active `minetest.conf`.

   ```ini
   secure.trusted_mods = codebot
   codebot_local_port = 18322
   codebot_local_share = off
   ```

3. Reopen the world in local single-player. Look for
   `codebot: automatic worker on port 18322` in the log. The ordinary
   listener or a message that the worker is unavailable means that
   selection failed. Check the logged reason, matching patches, ABI,
   permissions, sharing and port. A dedicated server uses the ordinary
   listener. Successful compilation alone does not prove that the worker ran.
4. Open the agent's linked editor. Press Esc, wait more than two seconds
   and reload the editor in the same tab. Verify the pause message, then
   send and cancel a program. Send a second one for launch and return to
   the game. Resume and check that only the second program starts. Leave
   the world and confirm that the port can be reused on the next visit.

See the [mod setup guide](../../README.md) for the data paths, privileges
and helper command. Keep the source checkout, patches and tests outside
the installed mod. A release archive made with git archive excludes them.

## Verification and limits

The Apple Silicon build ran on macOS 27.3 with LuaJIT 2.1.1795877850.
Using the client in server mode with the single-player test fixture, all
18 worker cases passed. These include frozen game steps, MCP reads and
drafts, revocation, resume, sending, canceling and replacing pending work.
The official client with the same mod passed the ordinary listener case.
In a separate test the simulation callback blocked for five seconds. An
external HTTP request sent three seconds into the hold received the editor
page before the callback ended. The stock client timed out on that check.
No desktop pause-menu or LAN test was performed on that Mac. The Windows
experiment also exercised the graphical pause menu. Linux testing used
the distribution client described above.

Use these private builds only for testing. A fault in the native engine
can bring down the client. On shutdown the host allows two seconds for
the worker to join. If it times out, its state remains allocated to avoid
freeing memory still in use. Quit the client completely if the worker
does not stop or the port cannot be reused.
