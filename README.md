# Codebot

Codebot adds programmable agents to [Mineclonia](https://content.luanti.org/packages/ryvnf/mineclonia/).
Build a program by dragging blocks together in a browser, then run it
on an agent in your Luanti world. The editor works offline.

An agent can walk, dig, build, farm, carry things between chests, fight and guard. It works in creative and in survival.

[Install](#install) · [First program](#your-first-agent) · [Connect a tablet](#on-a-tablet-or-phone) · [AI helper](#an-ai-as-a-helper) · [Server settings](#for-server-owners)

![In the Codebot editor, a player puts Move forward and Place down inside a Repeat 5 loop. Pip runs the program and builds a bridge in Luanti.](docs/media/codebot-bridge.gif)

*Pip starts with five oak planks and flight enabled. Each time through the loop, Pip moves forward one step and places a plank underneath.*

## Install

Luanti starts Codebot when you enter the world. The mod uses the game's
own Lua runtime and includes the editor assets. There is no separate
launcher, background service or runtime to install.

Codebot needs Luanti 5.10 or newer and the game Mineclonia. Choose one way:

- **GitHub ZIP** — Choose **Code → Download ZIP**. Extract the archive,
  rename the extracted folder to `codebot` and move it into the
  [user data directory](#where-to-find-the-files) under `mods/`.
- **Release archive** — Download `codebot.zip` from [GitHub Releases](https://github.com/maxx-bachurin/mineclonia-codebot/releases/latest) and extract it into `mods/`.
- **Git** — Clone this repository into `mods/codebot`.

Check that `mods/codebot/mod.conf` exists. If you see an extra directory
between `codebot` and `mod.conf`, move the contents up one level.

Then select your Mineclonia world, click **Select Mods** and enable Codebot.
You can play and copy programs through the clipboard with the default settings.
For **Open page**, direct transfers and MCP, [enable the local server](#direct-connection).

GitHub Releases also offers experimental Luanti 5.18.1 clients for the Codebot worker.
Choose `luanti-codebot-windows-x64.zip` for Windows x64 or
`luanti-codebot-macos-arm64.zip` for Apple Silicon on macOS 26 or later.
The macOS app is ad hoc signed. Install Mineclonia through the game menu,
extract the separate `codebot.zip` into the client's `mods/` directory and
enable Codebot for your world. The source repository has build
instructions in `docs/build/README.md`.

### Where to find the files

On desktop, open **About → Open User Data Directory** in the copy of Luanti
you play. Leave that folder open and quit Luanti before editing any files.
The table shows the usual location of this folder.

| Platform or package | Luanti user data directory |
|---|---|
| Windows ZIP, including the experimental Codebot build | The extracted folder containing `bin\luanti.exe`, e.g. `Luanti-Codebot` |
| Windows system-wide installation | `%APPDATA%\Minetest` |
| Linux and BSD, standard installation | `~/.minetest/` |
| Linux, Flatpak | `~/.var/app/org.luanti.luanti/.minetest/` (older package: `~/.var/app/net.minetest.Minetest/.minetest/`) |
| Linux, Luanti Snap | `~/snap/luanti/common/.minetest/` |
| macOS | `~/Library/Application Support/minetest/` or `Contents/User/` in some app bundles |
| macOS, experimental Apple Silicon build | `~/Library/Application Support/Luanti-Codebot/` |
| Android, official app | `/storage/emulated/0/Android/data/net.minetest.minetest/files/Minetest/` |
| Other portable builds (`RUN_IN_PLACE=1`) | The folder containing the `bin` directory |

Find these paths **inside the user data directory**. Windows also accepts
backslashes. Keep the existing `minetest` names even if the app is called Luanti.

| Path | What it contains |
|---|---|
| `minetest.conf` | The active settings for the local server. Start Luanti and quit once to create it. `minetest.conf.example` is only a reference. |
| `mods/codebot/mod.conf` | Identifies the installed mod. Leave the server settings in `minetest.conf`. |
| `mods/codebot/settingtypes.txt` | Descriptions and defaults for Codebot settings |
| `mods/codebot/web/index.html` | The offline block editor for use with the clipboard |
| `games/mineclonia/` | A user-installed copy of Mineclonia |
| `worlds/<world>/world.mt` | The world's game and enabled mods. Use **Select Mods** to change them. |
| `debug.txt` | Default desktop log. Search for `codebot:` to check the listener and port. |

For a dedicated server, use the server account's directory. A custom
`--config` selects another settings file. System-wide builds can also use
`LUANTI_USER_PATH` or the older `MINETEST_USER_PATH`. Android may restrict
access to its app folder. If you use a tablet only as a browser, configure
the computer running the world. There is no official Luanti app for iOS or iPadOS.

See [Luanti paths](https://github.com/luanti-org/luanti/blob/5.18.1/README.md#paths),
[configuration](https://docs.luanti.org/for-players/minetest-conf/),
[mobile storage](https://docs.luanti.org/for-players/mobile/),
[Flatpak](https://github.com/flathub/org.luanti.luanti/blob/master/org.luanti.luanti.yaml)
and [Snap](https://github.com/snapcrafters/luanti/blob/master/snap/snapcraft.yaml).

## Your first agent

1. In single-player, open chat with **T** and enter these commands one at a time.
   The first grants the `give` privilege, which is off by default. Skip it if you already have `give`.

   ```text
   /grantme give
   /giveme codebot:agent
   ```

   On a multiplayer server, ask an administrator for `give` if you need it.
   You can also take the agent from the creative inventory or craft it with this recipe.

   | | | |
   |---|---|---|
   | iron ingot | glass | iron ingot |
   | iron ingot | redstone | iron ingot |
   | iron ingot | chest | iron ingot |

2. Place it and right-click it. The tab **Blocks** shows three steps.
3. Open the block editor: the file `mods/codebot/web/index.html` from your Luanti directory, in a browser. If your server or your settings give an address (`codebot_editor_url`), a button in the
   window opens the page, with the agent's program in it.
4. Drag blocks under "when started". This program digs a tunnel (categories **Control**, **Actions**, **Motion**):

       when started
       repeat 10 times
           dig forward
           move forward 1

5. Press **Copy for the game**, click into the empty field in the game's window, paste (Ctrl+V, or Cmd+V on a Mac) and press **Load**.
6. In survival, open the **Inventory** tab and give the agent a pickaxe. Drag items between the two inventories or use Shift-click to transfer a stack.
7. Press **Run**.

You can edit offline and transfer programs with the clipboard. To continue
working on the agent's program, copy the code from its window and press
**Load from the game**. Optional speech and AI features may use online
services.

**Former program** in the window brings back the program from before the last **Load**.

### Remove an agent from your inventory

**Discarding the item leaves a previously placed agent in storage.**
It still counts toward your limit of 16 agents by default. To free
the slot and permanently delete your own agent, follow these steps.

1. Save a copy of any program you want to keep and take out the
   agent's items. If the agent is in the world, run `/codebot list`,
   then choose **Inventory → Pick up** in its window.
2. Run `/codebot list` again. Look for the ID that changed from
   **deployed** to **packed**. If you already discarded the item,
   check the packed IDs carefully. Only proceed if you know which
   agent to delete.
3. Run `/codebot delete <id>`, replacing `<id>` with that ID.
   This erases the stored program and inventory. It requires no
   special privileges for your own packed agent.

To remove the item left in your inventory, or discard a new agent
that you have never placed, use the option for your game mode.

- **Creative** — Open your inventory with **I**. Drag the agent onto the
  red slot marked **×** at the bottom right, next to the hotbar.
- **Survival** — There is no trash slot. Put the agent on your hotbar,
  select it and check that you are holding it. Enter `/pulverize` in chat
  to destroy only the stack in your hand. This command requires `give`.
  In single-player, use `/grantme give` first if needed.

### Choose a language

Use **Language** in the editor. On a small screen, open **More** first.
Changing languages keeps your blocks in place. The game uses the
language you selected in Luanti.

When you open the editor from the game, the link can specify the language
for that visit. Otherwise the editor tries your last choice in this
browser, then the browser's preferred languages. Missing translations
appear in English. English and Russian are included. The language files
work offline.

### Clear the editor

Choose **More → Clear** and confirm. Only the **when started** block remains.
To recover what you cleared, open **More → My programs → History** and
choose **Restore**. Clearing leaves saved programs, the bot and any
waiting send alone.

### Save and recover programs

Open **More → My programs**.

- **Saved** holds the copies you name. Enter a name and save your work.
  Load a copy whenever you need it. Editing it leaves the saved copy intact.
- **History** holds up to 20 automatic copies. Before another program
  replaces your blocks, the editor keeps what was on the screen, including
  loose blocks and their positions. Choose a version by its time, reason
  and block count. If the same workspace appears again, its entry moves
  to the top. Restoring a different version also keeps your current
  work. To remove an entry, choose **Delete** and confirm.

For example, if you opened several examples from an AI helper, look for
your work from before the first example. Opening another example without
editing the last one keeps that earlier version easy to find.

Loading or restoring changes the editor. The agent keeps its program and
any waiting send. A connected helper can see the draft as it sees other
edits. Use the same browser and page address to return to your copies.
History and saved programs share the browser's storage limit. If space
runs out, delete unwanted history entries and try saving again.
Clearing site data removes both collections. If storage is unavailable, temporary
history lasts only until you reload or leave the page. For a backup,
choose **Copy for the game** and keep the code somewhere safe. Only
blocks attached to the start go into that code.

## Direct connection

Without the clipboard: the page gets the buttons **Send and run**, **Send to the bot** and **Stop**, and shows errors of the running program. Nothing has to be installed. It works when the game runs on your own computer.

Before enabling the built-in server, use [Luanti 5.15.2](https://github.com/luanti-org/luanti/releases/tag/5.15.2)
or newer, or a distribution build with the security fixes from that release.
A trusted mod can access your files and network. Codebot uses this permission
for its server and optional worker.

1. Open the [user data directory](#where-to-find-the-files) and quit Luanti completely.
   The game can overwrite changes on exit. If you trust Codebot and the other
   mods in your worlds, open `minetest.conf` in a text editor. For local access
   use these settings. Keep one line per setting. If `secure.trusted_mods` already
   lists other mods, append `,codebot` to that list.

       secure.trusted_mods = codebot
       codebot_local_port = 18322
       codebot_local_share = off

2. Save the file, restart Luanti and enter the world. Right-click the agent and
   press **Open page** in the **Blocks** tab. For MCP, enter `/codebot helper`
   in chat to see the server address and create a key.
3. Drag blocks and press **Send and run**. You may walk away from the agent meanwhile.

Keep the world open. In single-player on compatible Linux x86-64 builds with glibc and LuaJIT, Codebot automatically serves the editor and MCP on a separate thread inside Luanti when `codebot_local_share` is `off`. This requires no additional installation. The game log reports the selected mode.

The experimental clients for Windows x64 and Apple Silicon macOS also support this mode using the adapters in `codebot.zip`. Stock builds on those platforms use the regular server.

If the world stops updating for two seconds, the editor shows a pause notice. A stalled game can look the same. You can still open the page, edit blocks and save local copies. The helper can read the last program, see your draft and suggest examples.

### Send a program from the pause menu

1. Open the agent's page, press **Esc** in Luanti and switch to your browser. Wait for the pause notice.
2. Choose whether to send the program or send and run it when the game resumes. Check that the editor shows a waiting status. You can now switch back to Luanti or close the tab.
3. Resume play. Codebot installs the copy you sent and starts it only if you chose to run it. Stop becomes available when the game is responding again.

Only one copy can wait for each agent. Later edits stay in the editor. To send an updated copy, cancel the waiting one first. Once delivery starts you can no longer cancel it. Leaving the world discards waiting programs. If the game rejects a delayed request, the editor shows a failure. Check the agent before trying again, especially if the editor cannot confirm delivery.

If you replace a helper key while the game is sending a large program, the helper can be temporarily unavailable until the next update. Resume the game to finish the update.

Other builds and shared connections use the regular server. When single-player is paused, the connection and MCP may stop responding. An already open page still lets you edit and save locally. After a timeout, check that the world is running and the address is correct. Check the bot's state before repeating an action.

Keep pairing codes, QR codes and links from the agent window private.
The default local address is `http://127.0.0.1:18322/`.
If another program uses the port, choose a different one with `codebot_local_port`.
Setting it to `0` disables the server. With `codebot_local_share = off`, the
server listens only on this computer. Direct connections have been tested
on Linux, Windows and Apple Silicon macOS.

### On a tablet or phone

The game runs on your computer, and the blocks are moved on a tablet. The direct connection has to work first. Then choose in the settings of Codebot who may connect (`codebot_local_share`), and start the world again:

- `network`: devices in your home network. Nothing is encrypted there, so do not use it in a hotel or at school.
- `tailscale`: only devices in your own [Tailscale](https://tailscale.com/) network, encrypted, also when you are not at home. (If the computer with the game sends all its traffic through an exit node, its Tailscale address is not recognised.)

On the host computer, **Open page** still uses the local address.
Look at the bottom of **Blocks** for the tablet address and six-digit
code. Scan the **QR code** with the tablet, or open the address with
`http://` and enter the code. If both networks are available, select
the matching QR code. Keep the world running and unpaused while sharing.
Avoid forwarding the port to the internet.

To switch agents, choose **More → Another bot** and enter the new
code. Use **Forget devices** in the agent window to revoke access.
If nothing comes up, the firewall of your computer may be asking whether Luanti may accept connections.

Drag a block with one finger to move it. To pan across the program, start with your finger on an empty part of the workspace.

The page can read its hints aloud. If the browser has no voice of its own for the language, it may use a service in the internet for that; the button says so.

## An AI as a helper

A child can ask an AI about the blocks in the editor. The AI can explain why the bot stopped, suggest a small task or show an example. Parents can connect an AI app that supports MCP over HTTP.

Open **More → MCP** for setup help in the web editor, even before pairing a bot.

1. Enable the direct connection described above. In the game chat, type `/codebot helper`. The window shows the server address and whether you have an active key. **Helper: on** means a key exists even when the AI app is closed.
2. Press **New key**. This replaces any previous key. Copy **Address** and **Bearer token** into your app's Codebot connection settings. If the app asks for an HTTP header, use `Authorization: Bearer <token>`, replacing `<token>` with the value shown. The token appears only once. Reopen `/codebot helper` whenever you need to check the address.
3. Open the bot's block editor. Ask in the AI app, for example, “Why doesn't my bot dig?” or “Show me an example with a loop.” Look for hints, tasks and examples under **Helper** in the editor.

### Connect from a terminal

You can ask your agent to add Codebot MCP and prompt you for the token locally. Keep the token out of chat. To connect it yourself in Bash or zsh, replace `<address>` with the address from the game, including `/mcp`. Run these two lines, paste the token when the terminal waits for input and press Enter. The token stays hidden as you type.

```sh
URL='<address>'
read -rs CODEBOT_TOKEN; export CODEBOT_TOKEN
```

Run **one** of the following commands in the same terminal. The CLI saves the connection settings for you. OpenCode and Claude Code store the header with the token.

```sh
# OpenCode
opencode mcp add codebot --global --url "$URL" --header "Authorization=Bearer $CODEBOT_TOKEN"

# Claude Code
claude mcp add --transport http codebot "$URL" --header "Authorization: Bearer $CODEBOT_TOKEN"

# Codex CLI
codex mcp add codebot --url "$URL" --bearer-token-env-var CODEBOT_TOKEN
```

If you replace a key in Claude Code, remove the old entry created by the command above with `claude mcp remove --scope local codebot` in the same project. Then repeat the add command with the new token.

Launch Codex from the same terminal. In a new terminal, repeat the token input before starting Codex. [ChatGPT desktop shares the configuration on the same Codex host](https://learn.chatgpt.com/docs/extend/mcp?surface=cli) and needs access to that environment variable too. [ChatGPT web](https://help.openai.com/en/articles/12584461-connecting-custom-mcp-servers-in-chatgpt) cannot use the local address directly.

### What the helper can see and do

- It sees the program of the bot, the blocks on the page, the state of the program and its last error.
- It can show a hint, a task and an example on the page. The child decides whether to open an example, and only the child runs programs.
- It can neither start nor stop a bot nor change blocks, and it gets no names of players and no positions. A bot that still has the name of its owner is called "Bot" for it.
- **Everything it sees goes to the company that runs the AI,** including texts that the child typed into blocks. Choose a service that you trust with that, and read what it says about children.
- The key is like a password for looking: whoever has it sees the programs. **Remove** in the same window ends it, and it ends by itself after 60 days without use.

## From blocks to code

For children who ask what "real" code looks like: **Lua** in the block editor (in the menu **More** on small screens) shows the program as a text in Lua, the language in which mods for Luanti are written. The line of the block you touch is marked. It is only for reading: the bot goes on running the blocks.

## What it can do

| Category | Blocks |
|---|---|
| Motion | move, turn, face a compass direction, come to me, go to a target |
| Actions | dig, place, till, collect items, put into and take from containers, drop, select slot, attack, say |
| Control | wait, repeat, repeat forever, while, if, if / else, stop |
| Sensors | something there, which block, items in a slot, my position, last action worked, target nearby, my health |
| Operators | arithmetic, comparison, and / or / not, random |
| Variables | set, change, read, random integer |

Good to know:

- Agents fly by default. To make one fall when it steps over an edge or loses the block below it, switch on gravity in that agent's **Settings**. Its program waits until it lands. Falls do no damage. Switch gravity off to hover again. The agent remembers the choice even when picked up and placed again.
- The random block in **Variables** and **Operators** picks a whole number from 1 to 10 by default. You can change both ends, in either order, within ±1,000,000,000. Both ends count. The bot rounds decimal bounds down.
- **Survival:** the agent needs the right tool for a block, and tools wear out. It needs no fuel.
- **Farms:** keep water near the field, as for your own farm. Dry farmland turns back into dirt.
- **Health:** an agent has 20 health. At zero it drops as an item. Its program and inventory stay inside, and only its owner can place it again.
- **Protection:** agents respect protected areas with the rights of their owner.
- **Agents can place most blocks and plants that you can,** a wither included. They do not use buckets, potions, boats, minecarts, spawn eggs or bone meal.
- An agent works only while the area around it is loaded. It does not load areas by itself.
- **Looks:** choose one of seven skins or your own player's in the Settings tab.
- The window and the page are available in English and Russian.

## For server owners

| Setting | Default | Meaning |
|---|---|---|
| `codebot_max_agents` | 4 | Placed agents per player |
| `codebot_max_stored` | 16 | Agents per player, packed ones included |
| `codebot_run_offline` | false | Programs go on while the owner is offline |
| `codebot_attack_players` | true | Agents may attack players, if `enable_pvp` is on as well |
| `codebot_offline_guard` | false | Agents may attack players while their owner is offline. Needs `codebot_run_offline` |
| `codebot_editor_url` | empty | Address of the block editor, for a button that opens it. Any web server can offer the directory `web/` |
| `codebot_local_share` | off | Who may connect to the direct connection besides this computer: `off`, `tailscale` or `network` (which includes Tailscale) |
| `codebot_local_port` | 18322 | Choose a port from 1024 to 65535. Use 0 to disable the server. Values from 1 to 1023 fall back to 18322. |

Changes of these settings need a restart.

Agents never attack their owner, the owner's friends or creative players. Kills of players are written to the server log.

`/codebot list` and `/codebot delete <id>` manage your own agents, and with the privilege `server` those of others (`/codebot list <player>`). With
`protection_bypass` you can open any agent. A program runs in small steps with a time limit, so an endless loop does not stop the server.

## For modders

    codebot.register_skin("my_skin", {
        description = "My skin",
        texture = "my_mod_skin.png", -- 64x32, player layout
    })

## Contributing, licence, credits

See `CONTRIBUTING.md` in the source repository. Code: GPL-3.0-or-later ([LICENSE.txt](LICENSE.txt)). Media: CC BY-SA 4.0
([LICENSE-media.md](LICENSE-media.md)). The block editor uses [Blockly](https://www.blockly.com/), which is included unmodified in `web/blockly/` under the Apache License 2.0.

**AI disclosure:** the code, textures, translation and documentation were mostly generated with AI tools, under human direction, and are covered by automated tests.

Codebot is an independent project inspired by programmable agents in
educational games. The editor includes item names from Mineclonia and
its translators. See `web/blockly/ORIGIN.md` for the bundled Blockly
version and source. The optional Luanti engine patches in the source
repository are covered by LGPL-2.1-or-later.
