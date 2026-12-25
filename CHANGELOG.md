# Changelog

Versions follow [Semantic Versioning](https://semver.org/).

## 0.1.0 - 2026-12-25

- The editor loads the selected language on demand and remembers manual choices. Translators can add a language through translation files.
- Agents with their own inventory, health and program, for creative and survival.
- Agents fly by default. Owners can turn gravity on or off for each agent. Items can be transferred as soon as the inventory opens.
- The web editor has named local saves, MCP setup help, a random integer block in Variables, touch controls and connection advice for paused games.
- Choose **More → Clear** to remove the blocks from the editor. Confirm first and use **My programs → History** to recover your work.
- **My programs** now has **Saved** and **History** tabs. You can restore or delete up to 20 automatic versions, including loose blocks.
- On compatible Linux builds, local single-player worlds can keep the editor and AI helper available during a pause. Codebot chooses the mode automatically. Only the game can apply or run a program.
- GitHub Releases offers experimental Luanti 5.18.1 clients for Windows x64 and Apple Silicon macOS with the native LuaJIT worker patches. Install the standalone `codebot.zip` separately to use the matching adapter. The macOS app is ad hoc signed and requires macOS 26 or later.
- In these worlds you can send one program per agent while paused, cancel it while it waits, or let the game install and optionally start it on resume.
- Block editor in the browser, made with Blockly: drag blocks, then copy the program into the game. Works without internet, and fits on a computer, a tablet and a phone.
- The page can be used on a tablet in the home network or over Tailscale, connected with a QR code or six digits. Off by default.
- Every block has a short hint for children, which the page can read aloud.
- The page can show the program as Lua, for reading.
- An AI can help over MCP. It sees the program and shows hints, tasks and examples on the page. It cannot run anything or change blocks. `/codebot helper` explains how to connect, shows the status and server address, and displays a new Bearer token once.
- Direct connection: the page sends programs straight to the agent, runs and stops them. Optional, needs `secure.trusted_mods`.
- Moving, digging, building, farming, containers and combat.
- Seven skins, and "same as my player". Other mods can add skins.
- English and Russian.
- Server settings for limits, offline programs and fights against players.
