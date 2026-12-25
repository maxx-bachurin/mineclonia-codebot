# Contributing

For bug reports, include the versions of Luanti and Mineclonia, the
Codebot release or commit (use `git rev-parse --short HEAD` in a clone),
steps to reproduce the problem and what you expected to happen. If you
downloaded a ZIP, give its filename, download date and source page. Share
only relevant lines from `debug.txt`. Remove player names, local paths,
addresses, pairing links, QR codes and tokens from logs and screenshots.

## Development setup

Run the scripts from a Git checkout on Linux. Use Bash, Git, curl,
unzip and Python 3 for the development tools. The browser tests use
Firefox and Google Chrome. The game and the installed mod require
none of these development tools.

Make sure `luanti --version` reports version 5.10 or later. If the
binary is outside your PATH, set the server command before running
the tests. On Debian you can use `export LUANTI="/usr/games/luanti --server"`.
Set `PORT` to a free port if another test is already using the default.

To test against the same Mineclonia release as CI, use a fresh directory.

```sh
game_dir=$(mktemp -d)
tests/get_mineclonia.sh "$game_dir"
export MINECLONIA="$game_dir/mineclonia"
tests/check_runtime.sh .
tests/run.sh
tests/web/run.py
```

## Making changes

- Keep Codebot portable and self-contained. The game runs all mod logic
  in its own Lua or LuaJIT runtime. Keep external tools out of the release
  and the player setup, including for optional features.
- `docs/SPEC.md` describes the behaviour. A change of behaviour starts there.
- Every bug fix comes with a test that fails without it.
- `tests/run.sh` runs the suite in a throwaway headless server. It needs `luanti` 5.10 or newer in the path, and Mineclonia in
  `~/.minetest/games/mineclonia` or in the directory that the variable `MINECLONIA` names. `tests/run.sh "editor:"` runs only tests whose name contains the text.
- `PORT=32001 tests/run.sh "worker:"` checks the local listener with simulated single-player steps in a separate headless world, then checks the regular server with sharing on. On Linux x86-64 with glibc it expects a working in-process worker. Use `WORKER_TESTS=fallback` for a build without the required exports. Other platforms expect fallback by default. These options set the test expectation only. They never select a runtime mode in the mod.
- `tests/web/run.py` runs the tests of the block editor's page in headless Firefox and Chrome, as far as they are installed.
- After changes of blocks, their words or colours: `WEB_DEFS=web/definitions.js tests/run.sh "web: definitions"`.
- `web/blockly/` stays unmodified. To update it, follow `web/blockly/ORIGIN.md`.
- `tests/release.sh codebot.zip` builds the release archive from the
  current commit, checks it and runs the suite on it. Commit changes
  before using this command to test them.
- Textures are drawn by `tools/make_textures.py`. Change the script, not the pictures.

## Publish a GitHub release

1. Move the release notes from `## Unreleased` to a new section in
   `CHANGELOG.md`. For tag `v0.1.0`, use `## 0.1.0` or
   `## 0.1.0 - YYYY-MM-DD` with the release date. Keep exactly one
   nonempty section for that version. Commit the change on the branch
   you want to release.
2. Check the committed ZIP and its release notes locally. Use a fresh
   directory and substitute your actual version throughout.

   ```sh
   out=$(mktemp -d)
   tests/release.sh "$out/codebot.zip" &&
     tests/prepare_release.sh refs/tags/v0.1.0 "$out" &&
     (cd "$out" && sha256sum --check codebot.zip.sha256 && cat notes.md)
   ```

3. Push the reviewed commit, then create and push its version tag.

   ```sh
   git tag -a v0.1.0 -m "Codebot v0.1.0"
   git push origin refs/tags/v0.1.0
   ```

GitHub Actions tests branches and pull requests too. Only a newly pushed
`vMAJOR.MINOR.PATCH` tag can publish. After the mod tests pass, the
publishing job verifies the tag and publishes `codebot.zip`, its checksum
and the matching notes. Push the matching `luanti-vMAJOR.MINOR.PATCH` tag
for the desktop clients. Those builds test the standalone mod from the
corresponding version tag and publish their ZIPs, patched Luanti sources
and `desktop.sha256` in a separate release.
It uses the built-in GitHub token. No personal token is required.

If a test runner fails temporarily, rerun the failed jobs on GitHub.
On retry, desktop publishing verifies an existing release against its
published checksums. It can also finish an interrupted draft when the
files already uploaded match the tested artifacts. For a change to the
tagged files, use a new version. Never move a published tag.

## Add a language

Use the language code that Luanti reports. Keep the same spelling in
all three filenames. For example, a German translation uses these files.

| File | What to translate |
| --- | --- |
| `locale/codebot.de.tr` | Copy `locale/template.txt`. Translate forms, messages, block templates, categories and hints. |
| `locale/codebot_place.de.tr` | Copy `locale/template_place.txt`. Translate directions used as locations, such as “below” in “something below”. |
| `locale/web/de.json` | Use `locale/web/en.json` as a list of editor keys. Set the language name as speakers write it. |

Keep the text domain at the top of each Luanti file. Write the
translation after the equals sign. Keep placeholders such as `@1`,
`{dir}` and `{n}` exactly once for each occurrence in the original.
You can move them to fit the sentence. For example, `dig {dir}` can
be translated with `dig {dir}={dir} graben`.

Here is a partial editor pack. Save it as UTF-8 JSON.

```json
{
  "name": "Deutsch",
  "text": {
    "more": "Mehr",
    "connected_to": "Mit {name} verbunden."
  },
  "items": {
    "mcl_core:stone": "Stein"
  },
  "blockly": {
    "DELETE_BLOCK": "Block löschen"
  }
}
```

The keys stay the same across languages. Item names can override
Mineclonia's translated descriptions. Use Blockly message IDs for
context menu labels. Keep program data and technical identifiers intact.
Omit untranslated entries to use the fallback. You can submit these
three files without changing JavaScript, HTML or a language list.
The export reports unfamiliar editor text keys. Check their spelling
against `locale/web/en.json`. The generator keeps these entries in the
pack so a newer editor can still use them.

For the History block count, translate the plural forms used by your
language. The keys start with `history_blocks_` and end with `zero`,
`one`, `two`, `few`, `many` or `other`. Each value includes `{n}`.
The browser chooses a form based on the number and language.

Use a two- or three-letter language code. You can add region or script
subtags, as in `pt_BR`. The browser treats `pt-BR` and `pt_BR` as the
same selection. Supply only one spelling. If you have a general
translation and a regional one, give each its own set of files.

### Prepare a translation for release

From the repository root, run the following commands with the same
Luanti and Mineclonia setup as the server tests.

```sh
WEB_DEFS=web/definitions.js tests/run.sh "web: definitions"
tests/run.sh "web: definitions"
```

Review the generated files and include them with the translation.
Open `web/index.html#l=de` in a browser and check the menu, a block
with inputs, a hint and a direction. Switch back to English with loose
blocks on the canvas. Also check the game forms with the matching
Luanti language. Players receive the prepared editor in the mod.

Run `tests/localization.sh` to exercise the export in a disposable
copy. The test adds partial German and Brazilian Portuguese packs,
checks missing and malformed translations, and verifies that the editor
requests only the languages it uses. These samples stay under `tests/`.

Contributions are licensed like the project: code GPL-3.0-or-later, media CC BY-SA 4.0. Do not add code or media from other projects without
naming their origin and a compatible licence. Say so if you used AI tools.
