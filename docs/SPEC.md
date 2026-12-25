# Codebot: specification

Programmable agents for Mineclonia. A player places an agent, right-clicks it,
and builds a program from blocks in a block editor, a web page with Blockly. Luanti 5.10+, LuaJIT.

See [the contribution guide](../CONTRIBUTING.md) for the test setup.
Report discrepancies between tests and this specification before changing
the expected behaviour.

## 1. Rules

- Standalone mod. Never modify Mineclonia or `~/.minetest`.
- Codebot must be self-contained and portable across Luanti platforms.
  Only the game's embedded Lua or LuaJIT runs mod code. This applies to
  every optional feature, including the built-in WebUI server and MCP.
  No external services, interpreters, native add-ons, launchers or extra
  runtime downloads. See §7.13 for startup and graceful degradation.
- Clean-room: do not copy code or media from other mods or games.
- One global: `codebot`. Files are loaded with `dofile(modpath.."/src/x.lua")`; each
  returns a module table, which `init.lua` stores as `codebot.x`.
- PURE modules (`blocks`, `program`, `compiler`, `vm`) must not touch the world,
  players, entities, storage or globals other than Lua builtins.
  Their dependencies are passed in: `local M = dofile(...)(blocks)` is fine.
- No `loadstring`, `load`, `setfenv`, `core.deserialize` or insecure environment.
  A user program is data and is never turned into Lua source. Persist with JSON.
  (The view of 7.11 is a text that the page writes for reading. Nothing ever runs it, and the game never sees it.)
- Tabs for indentation. Every value coming from a client is untrusted.

## 2. Program format (AST)

    program = { version = 1, body = { <stmt>, ... } }
    node    = { type = "<block type>",
                fields    = { <name> = <string|number> },  -- constants
                args      = { <name> = <reporter node> },  -- expression slots
                body      = { <stmt>, ... },               -- C-blocks
                else_body = { <stmt>, ... } }              -- if_else only

Keys a block does not declare must be absent; keys it declares must be present
(`body = {}` when empty). Literals are ordinary reporter nodes.
The AST is plain JSON-compatible data without shared subtables.

### Statement blocks

| type | category | fields | args (slot type = default) | bodies |
|---|---|---|---|---|
| move | motion | dir=forward | n: num = 1 | |
| turn | motion | side=left | | |
| face | motion | compass=north | | |
| come | motion | | | |
| approach | motion | target=mobs | | |
| dig | actions | dir=forward | | |
| place | actions | dir=forward | | |
| collect | actions | | | |
| drop | actions | dir=forward | n: num = 1 | |
| select | actions | | slot: num = 1 | |
| attack | actions | target=mobs | | |
| till | actions | dir=down | | |
| put | actions | dir=forward | n: num = 1 | |
| take | actions | dir=forward | n: num = 1 | |
| say | actions | | text: any = text "Hello" | |
| wait | control | | sec: num = 1 | |
| repeat | control | | n: num = 10 | body |
| forever | control | | | body |
| while | control | | cond: bool = bool true | body |
| if | control | | cond: bool = bool true | body |
| if_else | control | | cond: bool = bool true | body, else_body |
| stop | control | | | |
| set_var | variables | name=x | value: any = num 0 | |
| change_var | variables | name=x | by: num = 1 | |

### Reporter blocks

| type | category | fields | args | output |
|---|---|---|---|---|
| num | literal | value=0 (number) | | num |
| text | literal | value="" | | text |
| item | literal | value="" (item name) | | item |
| bool | literal | value="true" | | bool |
| detect | sensors | dir=forward | | bool |
| block_is | sensors | dir=forward | item: item = item "mcl_core:stone" | bool |
| inspect | sensors | dir=forward | | item |
| count | sensors | | slot: num = 1 | num |
| coord | sensors | axis=x | | num |
| last_ok | sensors | | | bool |
| near | sensors | target=mobs | dist: num = 5 | bool |
| health | sensors | | | num |
| arith | operators | op=+ | a: num = 0, b: num = 0 | num |
| compare | operators | op== | a: any = num 0, b: any = num 0 | bool |
| logic | operators | op=and | a: bool = true, b: bool = true | bool |
| not | operators | | a: bool = true | bool |
| random | operators | | a: num = 1, b: num = 10 | num |
| get_var | variables | name=x | | any |

Enums: dir = forward back left right up down; side = left right;
compass = north east south west; target = mobs players owner; axis = x y z; bool value = true false;
arith op = + - * / %; compare op = = ~= < > <= >=; logic op = and or.

Slot compatibility: output equals slot type, or either one is `any`.

### Limits (`blocks.LIMITS`)

max_nodes 500 (statements plus reporters), max_depth 16 (the root body's statements
are depth 1; each body, else_body or arg step adds 1), max_text 256 bytes,
max_name 32 bytes (variable names, non-empty), max_number 1e9 (absolute value).
Numbers must be finite. Every string field (text, item, name) must be well-formed UTF-8
without bytes below 0x20: no truncated or overlong sequences, no surrogates
(U+D800-U+DFFF), nothing above U+10FFFF. The JSON writer replaces malformed bytes, so
accepting them would silently change a saved program.

## 3. `codebot.blocks`

- `blocks.LIMITS`, `blocks.CATEGORIES` (ordered: motion, actions, control, sensors,
  operators, variables), `blocks.list` (ordered types), `blocks.defs[type]` =
  `{type, kind="stmt"|"reporter", category, output, fields={ordered}, args={ordered}, body=bool, else_body=bool}`.
  Field: `{name, kind="enum"|"number"|"text"|"item"|"name", values={...}, default}`.
  Arg: `{name, type, default=function() return <node> end}`.
- `blocks.new(type)` returns a fresh node with defaults, or nil for an unknown type.
- `blocks.compatible(output, slot_type)` returns a boolean.

## 4. `codebot.program`

A path is a dotted string from the program root, such as `body.2`, `body.2.args.cond`,
`body.2.else_body.1.args.a.args.b`. It names the place of an error or of the running block.

- `new()`
- `validate(p)` returns `true` or `false, message, path`. Must survive any garbage,
  including cyclic tables, wrong types, arrays with holes and unknown keys.
- `copy(node)`, `to_json(p)` (string), `from_json(s)` and `from_table(t)` (valid program, or nil and message).

JSON: `init.lua` injects `{encode=, decode=}` since the module is pure. Verified on 5.10:
`core.write_json` turns every empty table into `null`, so the key is gone after parsing.
Therefore `from_json` adds each missing body/else_body that the block declares as `{}`
(and the root body) before validating. `validate` itself stays strict. The VM must likewise
accept a decoded state whose empty tables are missing.

## 5. `codebot.compiler` and `codebot.vm`

`compiler.compile(p)` returns a flat array of instructions, deterministically, or `nil, message,
path` for an invalid program. The result shares no tables with `p`.
`compiler.VERSION` is an integer, raised whenever the compiled layout changes.
Each has `op` and `path` (the statement it came from). The opcodes are internal.

`vm.new()` returns the state: plain JSON-safe data without functions, references to
code, NaN or infinities. Public fields:
`status` ("running" | "done" | "error"), `error` (message for the player), `path` (current or failing
statement), `build` (`compiler.VERSION` of the code it belongs to), `vars`, `last_ok` (initially true), `delay` (seconds until the next step).

`vm.step(code, state, host)` runs until an action or a `wait` executes, the program
ends, or the step budget of 300 units is used up; then it returns. Each instruction and each
evaluated reporter costs one unit. The budget is checked between instructions, so an
expression never yields. A step performs at most ONE action.
A state whose `build` differs from `compiler.VERSION` becomes an error asking to start the
program again, because its position would point into different code.
After a JSON round trip of the state between any two steps, execution must continue
identically.

Host interface, called only by the VM:

- `host.action(name, args)` returns `ok, delay`. Names and args:
  `move {dir}`, `turn {side}`, `face {compass}`, `come {}`, `dig {dir}`, `place {dir}`,
  `collect {}`, `drop {dir, n}`, `select {slot}`, `say {text}`,
  `approach {target}`, `attack {target}`.
  If `ok` is nil the action is not ready: the VM does not advance, sets `delay`, and
  repeats the same instruction on the next step, evaluating its arguments again.
- `host.sense(name, args)` returns a value: `detect {dir}`, `block_is {dir, item}`,
  `inspect {dir}`, `count {slot}`, `coord {axis}`,
  `near {target, dist}`, `health {}`.
- `host.random(a, b)`.

Semantics:

- `last_ok` becomes the `ok` of each completed action. Failure does not stop the program.
- `move n` performs n one-block moves and stops early at the first failure.
  n <= 0 performs none and sets `last_ok` true.
- `repeat`, `move` and `drop` counts are evaluated once and floored.
  `drop` n below 1 does nothing and sets `last_ok` true. `select` and `count` floor the slot.
- `wait` sets `delay` to sec, clamped to 0..3600. It is not an action and keeps `last_ok`.
- An action sets `delay` to the host's delay, clamped to 0..3600; a missing or non-finite value
  counts as 0. Otherwise, `delay` is 0.
- Unset variables are 0. `and`/`or` short-circuit.
- `random` floors both ends, accepts them in either order and includes both.
  The result is an integer. Keep the existing numeric limit of ±1,000,000,000
  and defaults 1 and 10, including for programs made before this change.
- A numeric string is a plain decimal without spaces: optional sign, digits with at most one
  point and at least one digit, optional exponent (`-1.5`, `.5`, `1e-05`; not `0x10`). The same
  parser serves `program.set_field`.
- Coercion to num: numbers; numeric strings; true/false become 1/0. Otherwise a runtime
  error. To bool: booleans; 0 and "" are false; anything else is true.
- `=`/`~=`: numeric if both sides coerce to num, otherwise compare as text.
  `< > <= >=` need numbers. Text form: integers print without `.0`.
- `say` passes a string of at most 256 bytes, cut between UTF-8 characters.
- Division or modulo by zero, and results beyond max_number, are runtime errors.
- On error: status "error", `path` set to the statement; the VM never raises an error.
  Errors of the program get a readable message. Any other error (a bug in the host or VM)
  shows only `internal error`, and `vm.step` returns the raw text as its second result for the log.
- Stepping a "done" or "error" state is a no-op.

## 6. World behaviour

- Agent directions are relative to its facing, except up/down. Facing is 0..3 as in
  `core.dir_to_facedir` (0 = +Z north, 1 = +X east, 2 = south, 3 = west).
- Agents occupy one node and have 27 inventory slots. They never need fuel.
  They fly by default. Each agent can instead use gravity (§6.7).
- `codebot.registry` is the only source of truth: id, owner, name, pos, facing, program,
  VM state, selected slot, inventory, gravity, deployed/packed. It lives in mod storage, one JSON
  value per agent. The entity has `static_save = false` and stores only the id; a
  1-second globalstep spawns it when its mapblock is active and it has no live entity.
  This rules out duplicate or lost agents.
- Protection is always checked against the OWNER's name, for both dig and place.
- dig: needs a tool as described in 6.1; fails for air, liquids, `diggable == false`, hardness -1, `can_dig`
  refusal, custom `on_dig`, protected. Drops go to the inventory, the overflow falls on
  the ground. Items that other mods' callbacks throw out themselves (chest contents, shulker
  boxes) stay on the ground for `collect`.
- dig runs: checks, `core.get_node_drops`, `preserve_metadata`, old metadata, `core.remove_node`,
  `after_dig_node`, `core.registered_on_dignodes`. Do not call `core.node_dig`: with a nil digger
  it checks protection for the wrong name and throws the drops on the ground.
- place: takes one item from the selected slot, in creative too. The target must be
  `buildable_to` and free of players and agents. Plain nodes are placed directly: walkable, without groups for
  support (below), and either without an own `on_place`, or with `mcl_util.rotate_axis`, or in group `stair` or `slab`.
  Special items (doors, beds, plants, torches and so on) follow 6.6. Anything else fails and consumes nothing.
  Runs `core.add_node`, `after_place_node`, `core.registered_on_placenodes`.
  For facedir and 4dir nodes param2 follows the agent's facing.
- "Own" callback means `rawget(def, "on_place") ~= nil` (same for `on_dig`). Verified: comparing
  with `core.item_place` or `core.node_dig` is never equal, because of wrappers and overrides.
- Mineclonia reports chunks whose generation is unfinished as protected, for everyone. If
  `mcl_levelgen.is_protected_chunk(pos)` is true for the target of dig or place, return nil
  and delay 1, as for unloaded ground. Any other protection is a failure.
- Unloaded ground is never a failure: move, dig and place return nil and delay 1.
- Callbacks from other mods get a nil player and run inside pcall. Every position given to
  them is a vector (`vector.new`), because Mineclonia calls methods such as `pos:add()`.
- Some nodes cannot be handled without a player: jukebox, campfire, beehive and infested blocks
  index the digger in `after_dig_node`. The node decides, not a list: if `after_dig_node` or
  `after_place_node` raises an error, undo everything (node with param1/param2, metadata, node timer;
  no drops, no tool wear, item kept) and fail. Restore with `core.swap_node`, so that constructors do not
  run again. Log it as info, once per node type: `codebot: cannot dig <node> without a player: <error>`.
  Errors in `registered_on_dignodes` and `registered_on_placenodes` are only logged as
  `callback failed`; they do not undo anything.
- Nodes that need support are special items, see 6.6: any of the groups `attached_node`, `supported_node`,
  `floating_node`, `vinelike_node` and their `_facedir` and `_wallmounted` variants.
- If `core.add_item` returns nil, the action fails and the items stay where they were.
- Known limit: the map and mod storage are written by separate engine timers, so a server crash can lose or
  duplicate the last few seconds. A normal shutdown cannot.
- move: fails into walkable nodes, lava, players or other agents. If the target is not
  loaded, return nil and delay 1.
- The agent's inventory can only be used while the agent is deployed and the player is within 8 nodes.
- Only the owner, or a player with `protection_bypass`, can open or change an agent.
  Re-check on every formspec event and every inventory callback.
- Packing an agent yields an item holding only the id. The contents stay in the registry.

### 6.1 Survival and creative

The mode is that of the owner: `core.is_creative_enabled(owner)`. While the owner is offline,
use the mode last seen while they were online, stored in the agent record.

- Creative: everything can be dug, always in 0.25 s, nothing wears out, placing still uses the inventory.
- Survival: the agent is crafted. It picks a tool from its inventory by itself.
  dig uses the first tool that can harvest the node (`mcl_autogroup.can_harvest(node, tool, nil)`),
  else bare hands if the node has group `handy` or `dig_immediate` (plants, torches); otherwise it fails and the node stays.
  (Verified: `can_harvest` with an empty tool name is false even for dirt, hence `handy`.)
  Each dig wears the tool by one use (`mcl_util.use_item_durability`). The delay is the tool's
  time from `core.get_dig_params`, or 1.5 s times `_mcl_hardness` by hand, at least 0.25 s.
  Enchantments that change drops may be ignored in version 1.
- An agent item never duplicates contents. In survival an item whose agent is already
  deployed cannot be placed. In creative, placing it creates a new agent with a copy of the
  program and skin, and an empty inventory.

### 6.4 Agent registry and world actions

Call engine functions as `core.x(...)` at the time of use, without caching them in locals, so
that other mods' overrides and the tests take effect.

`codebot.settings`: `max_agents` (4 deployed per owner), `run_offline`, `attack_players`,
`offline_guard`. Read once from `codebot_*` settings; code reads this table each time.

`codebot.registry`, agents identified by a string id:

- Record: `format=1, id, owner, name, pos, facing, program, vm (nil if never started), selected=1,
  deployed, skin="default", friends={}, creative, health=20`. `creative` is refreshed from the
  owner whenever the owner is online and is used as it stands otherwise.
- `create(owner, pos, facing)` returns a deployed agent, or nil and a message at the limit.
- `get(id)`, `list()` (array), `inventory(id)` (detached InvRef, list `main`, size 27).
- `save(id)`; `reload()` drops all memory and reads storage again, as at startup.
  `storage` is the mod's storage; keys are `agent:<id>`.
- `can_access(id, player_name)`: the owner, or privilege `protection_bypass`.
  `can_use_inventory(id, player_name, player_pos)` adds the rule about distance and deployment; the inventory
  callbacks use it.
- Detached inventories are created on first use, not for every record at startup, and are sent to the owner only
  (third argument of `core.create_detached_inventory`).
- At most `codebot.settings.max_stored` (16) records per owner, packed ones included; `create` fails beyond that.
  `delete(id)` removes a packed agent for good, with its contents; returns false if unknown or deployed.
  Ids are never used twice, not even after a restart: the counter is kept in mod storage.
- `creative` is refreshed when an action starts and when the owner leaves, not on every `get`.
- Saving: changes mark the record dirty (`touch(id)`), and a 1 s globalstep writes dirty records
  only. Creating, placing and packing save at once; shutdown saves everything dirty
  and every running VM. A running VM
  that performs no actions is written at most every 5 s. The program has its own key, `program:<id>`, written only when
  it was edited (`touch(id, true)`), by `save(id)`, or at creation: encoding it each second for
  each acting agent cost 90 ms per second with 50 agents. An agent without a readable program counts as
  an unreadable record. Nothing is written while nothing changes.
  `save(id)` writes immediately. A saved record always has matching position, inventory and VM.
- Player arguments from the engine are userdata, not tables; never test them with `type(x) == "table"`.
- Finding the agent at a position must not scan or sort all agents: keep an index by position.

`codebot.world.host(id)` returns the VM host. Delays: move and come 0.3, turn and face 0.2,
place, drop and collect 0.25, select 0, say 1, dig as in 6.1. Failed actions delay at least
0.1 s, so that a failing loop does not burn CPU. See §6.5 for combat and targeting.

- `turn left` from north gives west. `come` teleports to a free node next to the owner and
  fails if the owner is offline or nothing is free.
- `drop` throws up to n items of the selected slot into the neighbouring node; it fails if the
  slot is empty or that node is walkable. `collect` takes item entities within 2 nodes
  that fit; ok if it took anything. Leftovers stay in the world, nothing is duplicated.
- `select` fails outside 1..27. `count` is 0 outside. `say` goes to players within 32 nodes, as
  `[codebot <owner>] text`, so that it cannot be mistaken for the owner speaking.
- Players occupy the box from their position (feet) to 1.8 above, 0.3 to each side. A node is
  taken if the boxes overlap.
- The host does not catch errors: they reach the VM, which stops the program, and the runtime logs
  them. Only callbacks of other mods run in pcall, and their errors are logged with the node name.
- `detect`: walkable node, player or agent. `inspect`: node name. `block_is`: name equality,
  aliases resolved. `coord`: the agent's position.

`codebot.runtime`: `start(id)` (fresh VM; false and a message if not deployed), `stop(id)`,
`status(id)` (`idle`, `running`, `paused` while the owner is offline and `run_offline` is off, `done`,
`error`), `tick(id, dtime)` called from the entity's `on_step`, which waits out `vm.delay` and then
makes one VM step. `start` also fails if the program does not compile. Raw errors returned by
`vm.step` go to the server log with the agent id. Compile once per start or load, not per tick.

`codebot.entity`: `object(id)` (live ObjectRef or nil), `check_all()` (the 1 s globalstep body).
Entity `codebot:agent`, immortal in 2a, moving smoothly between nodes, with smooth interpolation on the client
too (not `set_pos` each step). Its origin is the bottom centre of the node, 0.5 below `pos`, where the
model has its feet; it is turned to the agent's facing. Jumps of more than 2 nodes (`come`) are instant.
All three textures of the player model are set (`mcl_armor/player.lua`). If the object vanishes
(`/clearobjects`), it comes back. `_mcl_pistons_unmovable` and `_forbid_portal_teleportation` are set. If anything
moves the object away from its node, the next step puts it back and clears velocity and acceleration.
A second entity for the same agent removes itself.

`codebot.item`: item `codebot:agent`, stack size 1, crafted from 6 iron ingots in the side columns, and
glass, redstone and a chest in the middle column (top to bottom).
`place(stack, player_name, pos, facing)` returns the remaining stack and the agent or nil;
`pack(id)` stops the program, undeploys the agent and returns the ItemStack.
`place` returns a message as third value when it refuses, and `on_place` shows it to the player.
An item whose agent was deleted counts as an item without an id; if the record exists but is unreadable, refuse.
Chat command `/codebot list [player]` and `/codebot delete <id>`: own agents, or anyone's with privilege `server`.
The item's `on_place` is a thin wrapper that also respects `on_rightclick` of the pointed node and
protection. An item without an id makes a new agent.
`place` needs a loaded, free, `buildable_to` node, and the limit of deployed agents applies to packed ones too.

### 6.2 Combat

- `attack {target}` hits the nearest matching target within 3 nodes and in line of sight,
  and fails if there is none. Damage is that of the best weapon in the inventory, which
  wears in survival, or 1 without one. At most one hit per second.
- `approach {target}` makes one step towards the nearest matching target within 16 nodes.
  It succeeds without moving when already adjacent, and fails if there is no target or way.
- `near {target, dist}`: a matching target is within dist nodes, at most 16.
- target `mobs`: living Mineclonia mobs, except those tamed by the owner or a friend.
  target `players`: living players except the owner, friends, creative players and those without
  the `interact` privilege. target `owner`: only for `approach` and `near`; `attack` on the
  owner always fails.
- Each agent has a friends list, up to 32 player names, edited by the owner.
- Attacking players additionally requires all of: `enable_pvp`, the server setting
  `codebot_attack_players` (default true), and either the owner being online or the server
  setting `codebot_offline_guard` (default false). Otherwise it fails.
  The agent itself is the source of the damage, so thorns and angry mobs do not reach an owner who may be far
  away, and its kills give the owner no experience or player-only loot. Death messages name it
  "Agent of <owner>" (translated), and each kill of a player is written to the server log with the agent's id, owner and position.
- `attack` respects protection: players, and mobs tamed by others, are not hit while they stand at a place that is
  protected against the agent's owner. So agents do not kill in protected shops or at spawn, but do guard their owner's land.
- Base guarding while the owner is away needs `codebot_run_offline` (default false: programs
  pause while the owner is offline and resume on return) as well as `codebot_offline_guard`.
  `codebot_offline_guard` alone has no effect; say so in its description. No forceloading: the
  agent acts while its mapblock is active, which an approaching player causes. Friends, PvP
  and `codebot_attack_players` rules stay the same.
- Agents have 20 health, shown to the owner, regenerating 1 every 5 s after 10 s without
  damage. The owner can always hit the agent; other players only with `enable_pvp`.
- At 0 health the program stops and the agent becomes a dropped item. Its program and
  inventory stay inside. Anyone may pick the item up, but only the owner can place or open it.
  The item is fireproof (group `fire_immune`), and an item that holds an agent never despawns.

### 6.3 Skins, sounds, animation

- A skin is a texture in the 64x32 player format, shown on Mineclonia's own player model at about
  half size, so that the agent fits in one node. The model is referenced, not copied.
- `codebot.register_skin(name, {description =, texture =})`, usable by other mods. Names match `^[%w_]+$`, up to 32 characters; `player` is
  reserved. Returns false and a reason for bad input or a name that is taken.
  Every `textures/codebot_skin_<name>.png` in the mod is registered automatically; its description is a translated readable name.
- At least 6 original bundled skins besides `default`, which is an own texture too. The skins are clearly different from each other also from a distance.
- `player` = "Same as my player": the first texture and the model of the owner, from `mcl_player.players[owner]` (fields `textures[1]` and `model`).
  They are stored in the record (`skin_texture`, `skin_mesh`) when chosen and refreshed when the owner is online, so that they also work offline. Only
  the two models `mcl_armor_character.b3d` and `mcl_armor_character_female.b3d` are used, anything else becomes the first. Without `mcl_player`
  or stored values it looks like `default`.
- `codebot.skins`: `list()` = sorted names with `default` first and `player` second, `get(name)` = the definition or nil, `look(rec)` = `{mesh, texture}`,
  `set(id, name)` = true, or false for an unknown name or agent. An unknown stored skin looks like `default` and keeps its name.
- The owner picks a skin in the Settings tab, which shows a preview with `model[]` and the skins as buttons (action `skin`, `type` = name). The change shows
  in the world at once, and also while a program runs.
- The item has an own icon `codebot_agent.png`, not the unfolded player texture.
- Animation, with the frames of Mineclonia's player model: `walk` (168 to 187) while moving and for 0.3 s afterwards, `mine` (189 to 198) for 0.4 s after a
  successful dig, till or attack, otherwise `stand` (0 to 79). `set_animation` is called only when it changes.
- Sounds are Mineclonia's own, referenced by name; the mod ships none. Placing plays the `place` sound of the node and digging its `dug` sound, unless
  the handler of an item has already played one. Being hit plays `default_dig_metal`, defeat `default_dug_metal`. Always with `pos`,
  `max_hear_distance = 16` and as ephemeral sounds. Failed actions are silent.

### 6.5 Combat and targeting

`codebot.combat`:

- `targets(id, kind)`: array of valid targets of that kind within 16 nodes, nearest first (ObjectRefs).
  Players come from `core.get_connected_players()`, mobs are entities with `is_mob`, health above 0 and
  not `dead`. A mob is spared if it is `tamed` and its `owner` is the agent's owner or a friend.
- `can_attack_player(id, player)`: all player rules of 6.2. `enable_pvp` and `codebot.settings` are read at
  each call. Callbacks added with `register_veto(function(agent, player) ... end)` can forbid an
  attack by returning true; other mods use this for safe zones. A failing callback counts as a veto.
- `damage(id, amount, reason)`: lowers health. `punch(id, puncher, time_from_last_punch, tool_capabilities)`:
  applies the hitting rules of 6.2 and the usual share `min(time / full_punch_interval, 1)`.
- `tick(id, dtime)`: regeneration, called from the entity.

Details:

- Distance and sight go from the agent's centre to the target's centre, which is its position plus
  half its height (players: plus 0.9). Sight is blocked by any walkable node on the line, sampled every
  0.25 nodes, except the agent's own node. Do not use `core.line_of_sight`: it reports plants and other
  non-air nodes as blocking.
- Damage goes through `mcl_util.deal_damage` with the reason `{type="mob", source=<agent object>, direct=<agent object>}`.
  The entity's field `description` is `S("Agent of @1", owner)`, which Mineclonia shows in death messages. This function checks neither PvP nor protection, so the agent must.
- The best weapon is the registered tool with the highest `damage_groups.fleshy`. In survival each hit that
  lands wears it by one use.
- `approach` finds the way with a best-first search over free nodes (same rules as `move`), limited to
  400 visited nodes, and moves one node along it. Positions of players are read once per search. Without a way it fails with a delay of 1 s. "Adjacent" means a centre distance of at most 1.8.
- The entity has `deal_damage(self, amount, reason)` (returns true) for explosions, mobs and other
  mods, and `on_punch`, which returns true. Damage whose `reason.source`, or else `reason.direct`, is a player follows the hitting rules of 6.2
  too, so arrows and TNT do not get around `enable_pvp`. Mineclonia only considers the entity with
  `tnt_knockback = true` (explosions) and `_hittable_by_projectile = true` (arrows). Armor group `immortal` keeps the engine out of it.
- At 0 health: the program stops, the agent is packed and the item dropped at its position, once, even if several
  hits land in one step. Placing the agent again restores full health. Health is saved.
- `near` scans at most once per host object and kind; the runtime makes a new host for every step. Otherwise a
  loop could scan 150 times per step.
- `attack` only looks at targets in reach, not at everything within 16 nodes. Without a target it fails with a delay of 0.25 s.
- Despawning is prevented in the item's `_on_entity_step`, which Mineclonia calls for dropped items, by limiting
  `self.age` to 100 s. Not to 0: players can only collect items that are older than 1 s.
- If the item cannot be dropped (`core.add_item` returns nil), the agent stays with 1 health.
- A kill of a player is logged with agent id, owner, victim and position.

### 6.6 Special items, tilling and containers

**Stand-in.** Mineclonia's own handlers need a player. They get a small Lua table instead, made for each action:
`is_fake_player = true` (Mineclonia gives such players no achievements or food), `is_player()` true,
`get_player_name()` the owner, `get_pos()` the agent's feet, `get_look_dir()` the agent's facing, horizontal,
`get_look_horizontal()` and `get_look_vertical()` to match, `get_player_control()` with sneak = true (otherwise the node
behind would be used instead), `get_wielded_item()` the item in question, `get_luaentity()` nil, and `get_properties()`
with the eye height and collision box of a player, and `get_meta()` as a small store that is thrown away (carrots and
potatoes need it). Nothing else: a handler that wants more fails and is undone.

**Special placement.** An item that is not a plain node (section 6) is special if it is a node that is neither a liquid nor in
group `not_in_creative_inventory`, or a craft item in group `compostability` (seeds, carrots, cocoa and so on).
All other items are refused: buckets, potions, boats, minecarts, spawn eggs, bone meal and so on.

- The checks on the target are those of plain nodes: loaded, `buildable_to`, free, not protected.
- The agent points at the target from a neighbouring surface: first the node below the target, then the one behind it
  in the direction of the action. Only walkable surfaces count; without one the action fails. So a torch stands on the
  floor if there is one, and hangs on the wall otherwise.
- Call the item's `on_place` (`def.on_place`) with a copy of the stack that holds one item, the stand-in, and
  `{type="node", under=<surface>, above=<target>}`. Ignore the returned stack.
- It worked if the target's node has another name afterwards, not `air`. The agent then takes exactly one item, in
  creative too. If the target is unchanged, try the next surface.
- Other nodes that changed their name within 1 node of the target and were `buildable_to` before (upper half of a door, head of
  a bed) must be unprotected for the owner and free of players and agents, this agent included. Otherwise undo.
- Undo, also after an error in the handler: the target and every node within 1 of it that changed are restored, with metadata
  and timers, and objects that appeared are removed. Unchanged neighbours are not touched. Log errors as for dig: info, once per item.

- While a handler of `on_place` or `_on_hoe_place` runs, `core.record_protection_violation` and `core.show_formspec` are replaced and
  always restored afterwards. A recorded violation counts as a failed attempt and is undone; it is not reported, because
  protection mods punish the named player, who may be far away. Forms (the editor of signs) are dropped.
- Undo covers nodes, metadata, timers and objects. Sounds, log entries and callbacks of other mods are not undone.

**till** turns the node in that direction into farmland. It must have `_on_hoe_place` and air above it, and be unprotected.
Call `_on_hoe_place(stack, stand-in, {type="node", under=<node>, above=<node above>})`; it worked if the node has another
name afterwards. Survival: needs an item of group `hoe` in the inventory, which wears by one use. Creative: neither.
Delay 0.25. Unloaded: nil and 1.

**put** moves up to n items of the selected slot into the container in that direction, **take** up to n items from it into
the agent, from the first slot on and of any kind. Delay 0.25.

- They succeed if at least one item moved, and move as many as fit. Items keep their metadata and wear, and nothing is
  lost or duplicated. n below 1 fails.
- Containers are nodes of group `container`: 2 and 3 use list `main`; 5 and 6 are the halves of a double chest, used as one,
  left half (5) first (`mcl_util.get_double_container_neighbor_pos`); 4 is a furnace. All others are refused, ender
  chests included.
- Furnace: `take` only takes from `dst`. `put` from above (dir=down) prefers `src`, from the side `fuel`, and uses the
  other one if the item does not suit the first. `src` takes what can be cooked, `fuel` what burns
  (`core.get_craft_result`); anything else is refused. Afterwards start its node timer (1 s) if it is not running.
- Protection is checked for the owner. In addition the node's `allow_metadata_inventory_put` or `_take` is asked for
  each slot, with the stand-in as player and a copy of the stack, and limits the number of items. If it raises an error,
  nothing is moved from or to that slot.
- `on_metadata_inventory_*` is not called, because it hands out experience and achievements. As for hoppers, call
  `mcl_redstone.update_comparators(pos)` after a change.
- Unloaded: nil and 1.

### 6.7 Optional gravity

Each agent has a boolean `gravity`. New records, older saves without the field
and malformed values default to false. The owner's Settings tab offers an
English or Russian control with the current state and an explicit on/off
action. Changing it does not restart the program. Keep this setting across
packing, placement, leaving the world and reloading.

With gravity off retain existing movement, including hovering and moving
up and down. With gravity on, check support on every active entity step
before executing a program instruction. Removing support under a stationary
agent or stepping over an edge starts a fall. While unsupported, descend
one grid cell at a time, about five cells per second. Even a long step must
check each destination. Do not run another instruction or move horizontally
in the air. Resume the same VM on landing. A single commanded move up can
lift the bot one cell before gravity pulls it back. Turn off gravity to fly.

Use the same obstacles as a downward move (§6), including players, other
agents, solids and lava. Never cross unknown or unloaded cells. Water follows
the usual movement rules. A missing node, `ignore`, `unknown` or a node
without a registered definition suspends descent and the VM until the cell
is known. Keep combat and rendering active. Fall motion alone does not
change health, facing, selected slot, inventory or the VM's last action result.
Update the logical position, spatial index and saved position together. Only
deployed active agents fall. Disabling gravity halts descent at the current
cell. Falling must not create loads for inactive mapblocks.

## 7. Editor

Programs are built on a web page with Blockly (7.5). The window in the game connects the agent with that page, and holds its inventory and settings. It is a native formspec and
needs no client mod. Right-clicking the agent opens it for the owner, and for players with `protection_bypass`; others get a chat message saying whose agent it is.
The browser editor replaced the original in-game list editor.

### 7.1 What the player sees

Three tabs: **Blocks** (7.5; shown first), **Inventory**, **Settings**, internally `web`, `inventory`, `settings`. Above them, always visible: the agent's name, its state (idle, running,
paused, done, error), **Run** or **Stop**, **Close**, and one line for messages.

Inventory tab: the agent's 27 slots with the selected slot marked, the player's inventory, shift-click between them, and
**Pick up** (packs the agent into the player's inventory). Players who are not the owner see a note instead of the slots,
because the agent's inventory is sent to its owner only.

Opening the inventory counts as first use (6.4). Before sending the form to
the owner, ensure the detached inventory exists with its saved contents and
27 slots. This applies both to opening the tab directly and switching tabs,
also after a restart. Dragging and shift-clicking work in both directions
without first running a program. Reopening must preserve edits. Retain all
owner, deployment and reach checks.

The normal Blocks tab includes a short translated hint explaining that
`/codebot helper` in game chat connects an AI via MCP. Keep it visible with
or without direct connection, alongside existing copy and sharing instructions.
The hint contains no key. The QR view remains focused on pairing.

Settings tab: name of the agent (up to 32 characters), friends (add by name, remove; up to 32), owner, health, position, gravity (§6.7), skin with preview.

### 7.2 Behaviour

- Run starts from the beginning. If the program does not compile or fails while running, the message is shown, also when the window is opened later. It names no internal path.
- Every button press also delivers all text fields. Apply changed names first, then the button, so that typed text is never lost. An invalid value is not applied and gives a message.
- The form is sent again only when the state changes or after an event of the player, not for every block, because it would discard typed text and interrupt the moving of items.
  On the Blocks tab also when the program was changed by someone else.
- The window closes when the agent is packed, defeated or deleted, or the player is more than 8 nodes away.
- Enter in a text field applies it, leaves the window open (`field_close_on_enter`) and keeps the focus there (`set_focus`). A button **Close**
  (`button_exit`) also applies typed text. Escape and the inventory key do not: the client then sends only `quit`.
- Quick clicks count: the client may answer to a form that is already replaced. A typed agent name is applied only if the stored one is still the one which that form showed. A text equal to the
  stored one is no change. All other elements are accepted always.
- All times ("per second") use `core.get_us_time()`; `get_gametime` counts whole seconds.
- Scrollbar events (`CHG:`) only store the position: they apply no fields, send no form and do not count as events. The range of a bar ends where the content ends. Each bar has its own position.

### 7.3 Security

- Treat `fields` as hostile: any name, any value, any time, also without an open window or for a closed one.
- The server keeps a table `targets` from element name to action for what it last sent, and ignores unknown names.
- On every event check again: session exists, formname matches, agent exists and is deployed, `registry.can_access`, distance of at most 8.
- All text goes through `core.formspec_escape`, and text fields are limited before any further work.
- At most 20 events per second and player are handled; the rest is dropped. Closing the window is always handled.
- No change of the program is applied while it runs. Name, friends, skin and Pick up work all the time.
- The form stays below 64 KB, apart from a long code (7.5).

### 7.4 Modules

`codebot.labels`: `template(type, lang)` = the words of a block such as `move {dir} {n}`, `category(name, lang)`, `value(field, value, lang, type)`, `color(category)`. The window does not use them;
they are the source of `web/definitions.js` (7.5). Templates are translated as a whole, so that other languages can change the order of the parts.
All visible text goes through `core.get_translator("codebot")`. Sentences with values are translated as one string with `@1`, not glued together.
Directions after `detect`, `block_is`, `inspect` and `take` are translated with the text domain `codebot_place`, because other languages use another word for
"down" as a place.
Text that comes from a player or an agent (variable names, texts, names) is never given to the translator: there `@1` raises an error, which
stops the server. Only values from the list of an `enum` field and the words of the mod are translated.
Messages of the compiler and the VM are constant English strings; the window passes them through the translator too.

| type | template | type | template |
|---|---|---|---|
| move | move {dir} {n} | turn | turn {side} |
| face | face {compass} | come | come to me |
| approach | go to {target} | attack | attack {target} |
| dig | dig {dir} | place | place {dir} |
| till | till {dir} | collect | collect items |
| put | put into container {dir} {n} | take | take from container {dir} {n} |
| drop | drop {dir} {n} | select | select slot {slot} |
| say | say {text} | wait | wait {sec} s |
| repeat | repeat {n} times | forever | repeat forever |
| while | while {cond} | if, if_else | if {cond} |
| stop | stop program | set_var | set {name} to {value} |
| change_var | change {name} by {by} | detect | something {dir} |
| block_is | block {dir} is {item} | inspect | block {dir} |
| count | items in slot {slot} | coord | my {axis} |
| last_ok | last action worked | near | {target} within {dist} |
| health | my health | random | random {a} to {b} |
| arith, compare | {a} {op} {b} | logic | {a} {op} {b} |
| not | not {a} | get_var | {name} |

Colours: motion #4C97FF, actions #C8693B, control #E0A100, sensors #3A9DBF, operators #4CA64C, variables #D9662B.

`codebot.editor`:

- `open(player_name, id, tab)` (default tab `web`) returns true, or false and a message. `close(player_name)`.
- `session(player_name)`: nil or a table with at least `id, tab, message, targets`.
  `targets[name] = {action=..., type=...}`, where `type` is the tab, friend or skin. Actions: `run stop close tab pickup add_friend remove_friend rename skin open_web web_load former`.
  Inputs: `input` with `type` `name` or `friend`, `web_code`, `web_paste`. `run`, `former` and so on are only present while they can be used.
- `formspec(player_name)`: the current form as a string, also used for sending.
- `handle(player, formname, fields)`: the receive-fields handler. Formname `codebot:editor`.

Layout: `formspec_version[6]`, `no_prepend[]` and an own background, so that the look does not depend on the game's theme. Size 20 by 13.
Buttons have an own nine-slice texture (`bgimg`, `bgimg_middle`) tinted with a colour. Widths are estimated
per character (not per byte) with this table, measured in the default font at the default size: 0.07 `'ijl`; 0.08 space and
`!,./:;I[\]ft|`; 0.10 ``()-`r{}``; 0.12 `"*`; 0.15 `^Jcksvxyz`; 0.18 `+<=>FTZ~`; 0.20 `&ABEKPSVXY`; 0.22 `CDHNRUw`; 0.23 `GOQ`; 0.25 `Mm`; 0.28 `%W`;
0.30 `@`; 0.17 other ASCII and, as an average, all other characters, with 0.25 for `жмфшщыюЖМФШЩЫЮ`.
The font does not shrink with the window, so multiply these widths by `k` = 16 g / (0.3 u), limited to 0.6 to 2, where g is `real_gui_scaling`, W and H
the `size` of `core.get_player_window_information(name)`, and u = min(max(0.06 g min(W, H), 53.3 g), 0.045 W, 0.9 H / 13). Without that information
k = 1. It is asked again for every form. At 1024 by 600, the default window, k is 1.28. Shortening a text takes linear time. Every text has to fit: buttons and labels shorten theirs with an ellipsis.
Form elements must not overlap and must stay inside the window.

### 7.5 Web editor

A static page in `web/` with Blockly, as close as possible to the editors of educational games. It works opened straight from the disk (`file://`) and from any
static web server, needs no server of its own, and loads nothing from other hosts. Luanti has no browser inside and a mod cannot receive
data from a page, so the program travels as text: by link to the page, by clipboard back.

**Code of a program** (`codebot.share`, pure apart from `core.compress` and base64):

- `codebot1.` followed by base64url (`-_`, no `=`) of the zlib stream (RFC 1950) of the program's JSON. Plain JSON is accepted as well.
- In this JSON a missing or `null` `body` or `else_body` means empty, because Lua's writer drops empty tables.
- `encode(program)` returns the code, or plain JSON if the code has more than 16384 characters, because nobody would accept it. `decode(text)` returns a valid program, or nil and a message; it never raises
  and writes nothing into the log of the server. White space around and line breaks inside a
  code are ignored. Checked before any work: at most 262144 bytes of text, at most 16384 characters for a compressed code (so that a small text cannot unpack
  to hundreds of megabytes), and at most 262144 bytes of JSON after unpacking, before anything else is done with them.
- `link(base, code, lang, name)`, with `code` from `encode`, returns `base#p=<code>&l=<lang>&n=<name, percent-encoded>`, or nil if it is longer than 2000 characters. What follows `#` stays in the
  browser and is not sent to the web server.

**Tab Blocks** in the game (session tab `web`). It uses the height of the window for three clearly separated steps:

1. "Open the block editor". With a page address in the setting `codebot_editor_url`: a `button_url` (action `open_web`) with the link, which the client opens in the browser after asking. If the
   program is too long for a link, the address alone, and a hint to copy the code. Without an address: a hint to open `web/index.html` of the mod.
   Below it a field with the code (action `web_code`); what it sends back is ignored. The line above says what it is for: with a link that contains the program "The page opens with the present program. Its code, for copying by hand:", otherwise
   "To change the present program, copy this code and press "Load from the game" on the page:".
2. "Build the program there and press "Copy for the game"".
3. "Paste the code here and press "Load"", with the hint on the keys. An empty field to paste a code (`web_paste`) and a button (`web_load`). The button or Enter in the field loads it; no other event does. Pasted text that was
   not loaded stays in the field when the form is sent again, if it has at most 16384 bytes; longer text is loaded or refused, but not sent back.

At most one load per second and player is tried; another one gives a message and keeps the text. The form may exceed the 64 KB of 7.3 only by a long code.

Loading replaces the whole program, says how many blocks were loaded, and ends an error of the old one: the state is idle. A button **Former program** (action `former`, present after the first load) exchanges the program with the one before;
a second click brings the other one back. It is refused while the program runs and, once, after a change by someone else, and works only for the version of the program that the
form showed, so that a double click counts once. The former program is kept per agent until the server stops; packing the agent does not lose it, deleting it does. A code that cannot be read changes nothing and gives
a message. It follows the rules of 7.2 and 7.3: not while running, access and distance checked again. While the program runs, the tab shows "Read-only while running" instead of the field
and the button, and keeps the pasted text. After a change by someone else the load is refused once, with a message. On this tab the form is sent again only when the state or the program
changed.

`codebot_editor_url` is empty by default until the project has a public page. It must start with `http://` or `https://`, have at most 500 characters and contain no
white space, control characters or `#`; otherwise it counts as empty and a warning is logged. `settings.check_url(s)` returns the address or `""`;
`settings.editor_url` holds it and is read each time a form is built.

**The page:**

- Blockly 13 with the `zelos` renderer, own block definitions in the colours and words of 7.4, toolbox with the six categories, flyout, trash can, zoom, undo, keyboard.
  Conditions are hexagonal and numbers round, which the renderer derives from the checks `Boolean` and `Number`. `any` has no check, so that the rules are those of `blocks.compatible`.
- A fixed block "when started" is the beginning. Only what hangs below it is the program. Loose blocks are shown as disabled and are not exported.
- One undo takes back one action of the user, also when blocks became loose or enabled by it. Loading a program starts a new history: undo never brings back blocks from before
  (there is a button for that), and there is always exactly one start block.
- Every program is shown at the same scale, with the start block visible near the upper left corner. Zooming is up to the user.
- Every argument slot has its default as a shadow block, so it is never empty and can be typed into. The literal blocks number, text, item and
  yes/no are at the end of the category Operators, because slots of type `any` take all of them.
- Variables also offers the existing random integer reporter as its last
  entry, once. Keep it in Operators too. It has one block definition, one
  saved type and the same inputs, hints and behaviour in either category.
- Items are chosen from a list of common items with readable names. The current value is in the list if it is unknown, and "Other…" asks for a technical name. Variable names work the same way:
  the names in use, and "New…".
- **Copy for the game** puts the code into the clipboard and says what to do next. If the browser refuses, a box shows the code, selected. Programs over a limit of section 2 are
  not copied, and a message says why. If the browser cannot compress, or the code is longer than 16384 characters, it copies plain JSON.
- **Load from the game** takes a code or JSON. A code in the address (`#p=`) is loaded at the start and then removed from the address, so that reloading the page does not
  bring the old program back. Anything that is not a valid program gives a message and leaves the blocks as they are.
- All blocks, loose ones included, are kept in `localStorage` after every change and restored when the page opens without a code. Without `localStorage` the page works too.
  Decoration that the page does not know (comments, collapsed blocks, keys of later versions of Blockly) is dropped; it never costs the blocks. A block that does not fit its slot is dropped as well,
  and the page starts in every case, also with a code in the address. The menu of a block offers no comments, collapsing or disabling, because the game cannot keep them. When a
  loaded program replaces blocks, the previous workspace remains available in **My programs → History** (§7.15), including loose blocks.
- The line for messages can be read while the box for codes is open. "Copied" disappears with the next change of the blocks, because the copy is then outdated.
- Known limit: Firefox gets slow with long rows of blocks, which is a property of Blockly (200 statements below each other: some seconds, 400: 40 seconds). Chrome does not.
- Languages from the local catalogue (§7.14). Switching in the editor keeps the blocks. Treat player text as data and keep it out of HTML markup.
- For tests and other pages: `window.codebot = {ready, load(program), program(), encode(program), decode(text), workspace}`. `ready`, `encode` and `decode` give promises. `load` raises an
  error for an invalid program, `program()` returns the program in the format of section 2, with all declared keys.

**Screens**. One page with three layouts, named in `data-layout` of `<body>`, chosen by the size of the window, also when it is turned or resized:

| | `wide`: from 1000 px | `middle`: 600 to 999 px, and any wider window under 500 px of height | `narrow`: under 600 px |
|---|---|---|---|
| categories | column with words | column, at most 120 px | strip at the bottom that scrolls sideways (`horizontalLayout`, `toolboxPosition: "end"`) |
| header | as in 7.6, 58 px | one row of at most 58 px (48 px if the window is under 500 px high) | one row of at most 58 px |
| in the header | everything else | main button, Stop, name, `#help`, `#more` | main button, Stop, `#help`, `#more` |
| start scale | 1 | 0.9 | 0.75 |

- The main button is `#run` with a key, else `#copy`. In `middle` and `narrow` everything else is in the menu `#more-menu`, the language too, and `#more` is always shown. Texts may be shorter there ("Run").
- The state and the message float below the header over the blocks, at the right, in every layout. They take no room when empty and let touches through, so that the blocks do not jump. A message is shown whole, on several lines if necessary.
  It goes away after 8 s if it only says that something worked; problems stay until the blocks change or another message comes.
- In `middle` and `narrow`, and on touch screens (`pointer: coarse`) in `wide`, buttons, menu entries and categories are at least 44 px high and wide. The zoom buttons are hidden on touch screens, where two fingers do it.
- A tap on a block in the list, without dragging (what counts as dragging is up to Blockly, because fingers tremble), puts it loose among the blocks, where it can be seen: not behind the card, the categories or the header, and not on top of another loose block or the program. It is then selected, so the card shows its hint.
  One undo takes it back, and redo puts it to the same visible place. If there is no free place in sight, the blocks are scrolled.
- In Safari on iPad a one-finger drag from the flyout creates one block.
  Dragging a placed block repositions it. Dragging empty canvas pans the
  workspace. The browser must not take over these gestures for page scrolling
  or selection. Preserve taps on fields, toolbox scrolling, card and dialog
  scrolling, Blockly zoom and mouse operation. Cancellation must leave the
  next gesture usable. Leave the bundled Blockly files unchanged.
- The open menu lies above the message.
- The page itself never scrolls, is not zoomed by two quick taps, and is never wider than the window. Nothing in the header overlaps or is cut off, in both languages, from 360 px of width on. The start block is visible at the start and not covered.
- Parts of the screen that belong to the device (`env(safe-area-inset-*)`, `viewport-fit=cover`) stay free of controls. The browser does not zoom in by itself when a field is typed into.
- Changing the layout keeps the program, loose blocks and history. The undo history may end, but only when the layout really changes. While a field is being edited or a block is dragged the layout stays, because a keyboard
  on the screen also makes the window smaller; it is chosen again afterwards.

**Hints**. `labels.hint(type, lang)` gives one to three short sentences for a child on each block, and on `start`; nil for anything else. They are in `words.<lang>.hints` of `definitions.js`.

- Every block on the page has its hint as tooltip, in the present language of the page.
- `#help` ("?") opens and closes the card `#hint` with the hint of the selected block (`#hint-text`), or of the start block if none is selected. A tap on a block is enough. The card is at the bottom of the blocks, covers at most a third of the window and neither the
  categories nor the start block, and is closed with `#hint-close`. While the blocks of a category are offered it makes room for them and comes back afterwards; that does not count as closing. It is open at the first visit, except in windows under 500 px of height, and the page remembers what the user chose (`localStorage`, `codebot_hint`).
- `#hint-say` reads the hint aloud with the voice of the browser (`speechSynthesis`) in the language of the page. It is shown only if the browser has a voice for this language; voices may arrive late (`voiceschanged`). A voice on the device itself (`localService`)
  is preferred, and if there are only others, the button says so in its tooltip, because those send the text to a service. A second press stops it, as do closing the card and another block.

The test suite generates `web/definitions.js` and local language assets
from the Lua modules and translation sources (§7.14). The maintainer
command is `WEB_DEFS=web/definitions.js tests/run.sh "web: definitions"`.
Blockly stays unmodified in `web/blockly/` with its Apache-2.0 licence.
See `web/blockly/ORIGIN.md` for the version, origin and checksum.

### 7.6 Direct connection

The page talks to the game without the clipboard, and nothing has to be installed. The mod itself is a small web server for the player's own computer: it serves the page and takes the programs.
(A public site that relays the same messages may come later.) Without it, 7.5 works as before. Checked on Linux and on a Mac with Luanti's LuaJIT; the answer took 0.05 s on Linux and once 1.4 s on the Mac.

**Permission.** Sockets need LuaJIT's `ffi`, which Luanti gives only to mods listed in `secure.trusted_mods`. `init.lua` asks for the insecure environment in its main scope only if `codebot_local_port` is not 0, hands `ffi`
to the isolated socket and thread adapters (§7.13) only, and keeps neither in a global nor anywhere in `codebot`.

All mods share their globals, and one that loads before codebot may have replaced `type`, `pcall`, `dofile` or any function of `core`, or may have set a hook with `debug.sethook`, which shows it every called function. (Both were
tried and gave another mod full rights.) Therefore, from the line that asks for the environment on:

- The first thing is `env.debug.sethook()`, which removes a hook. From then until the trusted adapters have started, only functions from `env` are called.
- The path of each trusted adapter comes from `env.debug.getinfo(1, "S").source`, not from `core.get_modpath`. It is loaded with `env.loadfile` and gets an environment without dangerous content (`env.setfenv`).
- `src/socket.lua` takes everything it needs into locals when it starts, from what `init.lua` gives it: `ffi`, the port and plain functions of `env`. After that it uses no globals. `ffi`, C types, cdata and the functions of
  `ffi` go to nobody else, also not to functions in shared tables such as `math`, `table` and the methods of strings. Results of C functions become plain numbers (`tonumber` of `env`) before they are stored or counted with, except the socket itself.
- No foreign code runs while a function of `src/socket.lua` is on the stack. Otherwise `debug.getinfo(level, "f")` would hand out its inner functions, and calling those later under a hook shows `ffi.string` and `ffi.cast` (tried, it worked).
  So it calls no callbacks at all: requests and messages for the log are returned, answers are handed in.
- Only the functions `step`, `reply` and `close` (and `addresses`, 7.7) leave it. Each first removes hooks, then checks the types of its arguments before it uses them in any way, and does the rest inside `pcall` of `env`. Anybody may call them without learning more than bytes of requests.
- It stays small: reading the files of the page and everything else that needs no rights is done elsewhere.

`tests/codebot_probe` plays the curious mod.

Setting `codebot_local_port`, default 18322, 1024 to 65535, 0 switches the server off.
Without permission, LuaJIT, a known system (Linux, macOS, Windows) or a free port the mod works as before. A missing permission is the normal case and is not logged; the other reasons give one warning.

**`src/httpd.lua`** (pure). `codebot.httpd.answer(data, server)`, with `server = {port, files = {[path] = {kind, data}}, api = function(text) return text end}`, returns nil if more bytes are needed, otherwise the whole response.

- One request per connection; every response has `Content-Length`, `Connection: close`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store` and a
  `Content-Security-Policy` that allows only the page's own files, inline styles and `data:` pictures, and no frames around it (`frame-ancestors 'none'`).
- `GET` of a path in `files`, without what follows `?`: 200. Anything else: 404. The table has `/` (the page), and the other files of `web/` by their names; it is filled at the start, so no request reaches the file system.
- `POST /api`: 200 with the text from `api`, `application/json`. It needs `Content-Type: application/json` (parameters allowed), otherwise 415, and an `Origin` equal to `http://` and the `Host`, otherwise 403. That keeps other web pages out.
- `Host` has to be `127.0.0.1:<port>` or `localhost:<port>`, otherwise 403 (DNS rebinding). Other methods: 405. More than 8192 bytes of head: 431. `Content-Length` over 262144: 413, at once. Not a number, missing with POST,
  given twice, or `Transfer-Encoding`: 400. Names of headers ignore case. Garbage gives 400 and never raises an error. If `api` raises an error: 500, without its text.

**`src/socket.lua`** returns one function, `start(ffi, port, sys)` (7.7 adds `share`), with `sys = {pcall, type, tostring, tonumber, clock, time, remove_hook}` from the insecure environment. It returns an object, or nil and a reason. Listens on 127.0.0.1 only.

- `step()` returns a list of requests `{id, bytes}` and a list of messages for the log, both possibly empty. `id` is a number that is never used again; `bytes` is everything received on the connection so far. A request is returned once for each time that new bytes came.
- `reply(id, text)`: a string is sent and the connection closed after it; `false` closes it at once; nil means that more bytes are needed. Unknown ids are ignored.
- If the client has closed only its sending side, the bytes received so far still count as a request; if more are needed, the connection is closed.
- `close()` ends everything.

`init.lua` (or a file without rights) drives it in each globalstep: `step`, `httpd.answer` for each request, `reply`, and again until no requests come or about 2 ms have passed. An error in `answer` closes the connection and is logged, at most once a minute for each kind.

It never blocks: `poll` with a timeout of 0 (Windows: `WSAPoll`)
before each `accept`, `recv` and `send`. A step goes on until nothing is ready or about 2 ms have passed, measured with the clock, so that
a page loads fast even if the game steps slowly (on a Mac in the background perhaps once a second). At most 16 connections; each is closed after 10 s without progress, and after 60 s in any case. Errors in our own code are logged, not swallowed. A client that goes away must not stop the game:
no SIGPIPE (`MSG_NOSIGNAL`, on macOS `SO_NOSIGPIPE`). The port is free again after the game ends (`SO_REUSEADDR`, not on Windows).

**Keys.** `codebot.link.key(player_name, id)`: 128 random bits from `SecureRandom` as 32 hexadecimal digits, the same for the same player and agent, or nil. Keys exist only while the server runs and the player is on this computer:
`core.is_singleplayer()`, or `core.get_player_ip` gives 127.0.0.1 or ::1 (also `::ffff:127.0.0.1`). A key ends when the player leaves or the agent is deleted. It is never logged or shown as text.

**Link.** `share.link(base, code, lang, name, key)`, with the result of `encode` in place of the program, adds `&t=<key>`; with `code` nil there is no `p`. With a key the button on the tab Blocks opens `http://127.0.0.1:<port>/`, whatever `codebot_editor_url` says. A program that
is too long is left out of the link, and the page fetches it.

**Messages.** `codebot.link.request(text)` takes JSON `{t = key, do = "hello" | "get" | "load" | "run" | "stop", code}` and returns JSON `{ok, message, error, name, state, blocks, code}`; it knows nothing of sockets and never raises an error.

- Checked each time: the key, the player is online, the agent is deployed, `registry.can_access`. There is no limit of distance: the player has been at the agent to open the window. Not a message, an unknown key or a missing right: `ok = false`,
  `error = "key"` and nothing about the agent. Any other failure: `ok = false` and a `message`.
- Every answer to a valid key has `name`, `state` (as `runtime.status`) and `blocks`; after a failed program `message` says why, also for `hello`.
- `hello` only answers. `get` adds `code`. `stop` stops.
- `load` needs `code`, read by `share.decode`. It stops a running program, replaces it as in 7.5 (the former program is kept) and says how many blocks were loaded. A code that cannot be read changes nothing and does not stop the program.
- `run` with `code` does the same and then starts it; without `code` it starts the present program from the beginning.
- At most 5 requests per second and key, 20 per second in all with unknown keys; the others get `error = "busy"`. The text is checked for its length (262144 bytes) before it is parsed.
- The player sees what happened: in the window, if it is open for this agent (message, new form), otherwise as a chat message. Not for `hello` and `get`. Messages are in the language of the player.

**Window.** With a key, step 2 says `Build the program there and press "Send and run"`, and step 3 stays as the way out: `If the page cannot send: paste the code here and press "Load".` Without a key because the permission is missing, a player on this computer gets one line:
`The page can send programs straight to the game: see "Direct connection" in the README.`

**Page.** The key is taken from the address (`t`), removed from it, and kept in `sessionStorage` (`codebot_key`), so that reloading works and another tab can belong to another agent. With a key:

- **Send and run** (`#run`) is the most prominent button, then **Send to the bot** (`#send`) and **Stop** (`#stop`). `#copy` and `#load` are in a small menu (`#more`). Without a key these three game actions are hidden. More remains available for the actions in §7.12.
- Requests are `POST api`, relative to the page. A program that breaks a limit is not sent, and the message says why, as for copying. While a request is under way the three buttons are disabled; after 15 s it counts as failed.
- The page says `hello` at the start, and `get` if the link had no program. The line for messages shows the answer; `#state` shows the state. While the program runs and the page is visible it asks again every 2 s, so that an error of the program appears there.
  These answers leave the line for messages alone if their `message` is empty.
- A timeout suggests resuming a possibly paused world. A connection failure
  suggests starting the world and checking the connection. Both are possibilities,
  never a claim about the exact cause. Keep the blocks and the key in both cases.
  A successful poll clears the connection warning without erasing unrelated
  messages. Never replay a timed-out user action. `error = "key"` still forgets
  the key and asks the user to reopen the editor from the agent window.

### 7.7 Other devices

A child programs the agent from a tablet or phone while the game runs on a computer. Setting `codebot_local_share`, `settings.local_share`:

| value | who reaches the server |
|---|---|
| `off` (default) | only this computer; the server listens on 127.0.0.1, all as in 7.6 |
| `tailscale` | also devices in the own Tailscale network |
| `network` | also the home network |

Anything else counts as `off`, with a warning. In the home network nothing is encrypted: whoever can listen there could take over the agent's programs, nothing more. Over Tailscale it is encrypted. README says so.

**Server.** `start(ffi, port, sys, share)` listens on 0.0.0.0 if `share` is true. Each request has `peer`, the address of the other side, and `own`, the address at which it came in (`getsockname` of the accepted socket), both as strings ("192.168.1.5"). Of the 16 places, one address outside of 127/8 gets at most 6 (a browser opens no more),
so that one device cannot lock out the others. A fourth function `addresses()` leaves the module, under the same rules as the others. It returns two strings, or nil for what is not there: the own address towards the home network, and the one towards Tailscale. It asks the system which address
it would use: a UDP socket "connected" to 192.0.2.1, and one to 100.100.100.100, then `getsockname`. Nothing is sent.

- The own **Tailscale address** is the second one, if it is in 100.64/10 and differs from the first. Otherwise there is none: internet providers and hotels use 100.64/10 too. (A computer that sends everything through a Tailscale exit node therefore does not count as having one.)
- `httpd.near(ip, mode)`: whether an address may talk to the server. 127/8 always; with `tailscale` also 100.64/10; with `network` also 10/8, 172.16/12, 192.168/16 and 169.254/16. False for everything that is not a complete IPv4 address, for unknown modes and for `nil`.
- A new connection is reported at once, with `bytes = ""` if nothing has come yet, so that the driver can close those of others (`reply(id, false)`) in the same server step. They never get an answer. Who is let in, `link.accepts(peer, own)` decides: with `network` and `off` whoever is `near`; with `tailscale` 127/8, and 100.64/10 only if `own` is the own Tailscale address. The server closes connections from addresses outside the allowed ranges without a response. It checks the peer address the socket reports, including for forwarded connections.
- `Host`: with sharing also every IPv4 address that is `near`, with our port (`server.share` is the mode). Names stay forbidden (DNS rebinding needs one). `Origin` as before: `http://` and the `Host`.

**Who gets a key.** `codebot.link.key` and the messages also serve players whose own address is near. `link.addresses()` gives the own addresses that are near and not 127/8, at most 10 s old, with `tailscale` only the Tailscale address; `link.base(player_name)` gives the address of the page for this player:
`http://127.0.0.1:<port>/` on this computer, otherwise that of the same kind (Tailscale or not) as the player's, or nil. The button in the window uses it.

**Pairing.** `link.code(player_name, id)` returns six digits as a string, or nil if sharing is off or `link.key` would give nil. The same code until it is used, 10 minutes have passed, or it was dropped; then another. Codes come from `SecureRandom`; no two are alike at the same time.

- Message `{do = "pair", code}`, without a key: `ok = true`, `t` = a new key for this device, and `name`, `state`, `blocks`. A code works once. White space in it is ignored.
- A wrong code: `ok = false`, `error = "code"` and a message. After 5 wrong ones within a minute all codes are dropped and pairing pauses for a minute: `error = "busy"`, also for right ones.
- Every answer has `pair = true` if sharing is on, so that the page knows that it may ask for a code.

**Devices** are remembered, because a child wants to go on tomorrow. The key of a device belongs to one player and one agent and survives restarts.

- Mod storage holds only `core.sha1` of the keys, with player, agent and day of last use (`devices`, one JSON value). `link.reload()` drops the memory and reads it again, as at startup; an unreadable value counts as empty, with a warning. At most 8 devices per player, the one unused for the longest
  time goes first, never the one just connected; after 60 days without use a device is forgotten. The day is written at most once a day.
- If the player is not online or the agent is packed, a device gets `ok = false`, `error = "away"`, and nothing about the agent. If the agent was deleted or the right to it was lost: `error = "key"`. While sharing is off, device keys are unknown keys from other computers, because nobody reaches the server; they come back with sharing.
- `link.devices(player_name)` counts them. `link.forget(player_name)` ends all keys of the player, also those of links.

**Window.** With sharing, the tab Blocks has a line for other devices: `On a tablet or phone: open 192.168.1.5:18322 and enter 482 913` (all addresses if there are two, the home network first), or `No network found.`; the form is sent again when the code or the addresses change. With devices there is also the
button **Forget devices** (action `forget_devices`). Without sharing nothing is new, except in the setting's description.

**Page.** Without a key, opened over http: it sends one `hello` without `t`. If the answer has `pair`, the box `#pair` opens: one field `#pair-code` (numbers keyboard, `autocomplete="one-time-code"`), `#pair-ok` and `#pair-later`. Six digits are enough, Enter is not needed. A wrong code says so and empties the field. For `code`, `busy` and `away` the page uses its own words, because the game does not know its language.

- After pairing the page works as with a key from a link without a program: it fetches the agent's program; blocks that were there can be brought back.
- The key is kept in `sessionStorage` and `localStorage` (`codebot_key`), one from a link only in `sessionStorage`. `#t=`, then `sessionStorage`, then `localStorage` decide.
- `error = "key"`: the key is forgotten, in both, and if the answer has `pair`, the box opens again. `error = "away"`: the key stays, and the message says to start the world and place the bot.
- With `#pair-later` the page works as without a connection; `#connect`, in the header (`wide`) or the menu, opens the box again. It is there whenever the last answer had `pair`.
- With a key it is called "Another bot" and stands in the menu, in every layout. A code that works replaces the key (in both places) and fetches the program of that bot; `#pair-later` leaves all as it was. The message for `away` names this way too, because a tablet would otherwise be stuck with a bot that was packed.

### 7.8 QR code

The camera of a tablet opens the page and connects it, without an address and a code to type.

**Encoder.** `src/qr.lua`, a pure module, `codebot.qr`: `encode(text)` gives the QR code of a text as rows of booleans (`rows[y][x]`, from 1, `true` is dark, without the border), or nil for anything that is not a string of 1 to 106 bytes. Written from the standard (ISO/IEC 18004), not from
somebody's code. Byte mode, error correction level L, the smallest of the versions 1 to 5 (one block each, 19, 34, 55, 80 and 108 data codewords), the mask with the lowest penalty.

**Link.** `link.links(player_name, id, lang)`: for each address of `link.addresses()` `{address = "192.168.1.5:18322", url = "http://192.168.1.5:18322/#c=482913&l=ru"}`, in the same order; an empty list without a code. `l` is `ru` or `en`.

**Window.** Next to the code the button **QR code** (action `show_qr`). It replaces the three steps by one picture with the name of its network (**Home network**, **Tailscale**), the address and the code below, and **Back** (`hide_qr`). With two addresses the first one is shown, and a button with the name of the other network changes the picture (`next_qr`):
  a camera that sees two codes takes any of them.

- The picture is an `image[]` with `[png:` (`core.encode_png`, Base64), black on white, 8 pixels for a module, with the border of 4 modules, shown as a square of at least 8 units. It is drawn again only if the link changes.
- The view closes when a device has connected to this bot (`link.pairings(player_name, id)` counts them; the number of devices does not tell, because the ninth one replaces another), when the tab or the window changes, and when there is no link any more. A new code (after 10 minutes) gives a new picture.

**Page.** `#c=<six digits>`, over http: connects without asking. The fragment is removed at once, as with `#p` and `#t`. `#t` goes first; anything else than six digits is ignored.

- With a key that is there already, it does not connect by itself: the box opens with the code filled in, and the child presses "Connect". Otherwise a link from somebody else could quietly move the tablet to a strange bot.
- If it works, all is as after typing the code. If there was another key, a message names the bot: "Connected to Robbie."
- If not, the box opens with the reason, so that a new code can be typed; for `error = "key"` the words are those of a key that is not valid. A key that was there stays, and "Later" goes on with it.

### 7.9 Helper in the game

An AI helps a child to learn: it looks at the program, writes hints and tasks, and shows example programs on request. It works in whatever program the family uses, as long as that speaks MCP (Model Context Protocol) over HTTP. The helper is a teacher, not a player: **it can neither run nor stop a program nor
change the child's blocks.** An example is only opened by the child.

**Modules**

| file | does |
|---|---|
| `src/json.lua` (pure) | `encode(value)`: the engine writes an empty table as `null` and 1 as `1.0`, which strict clients refuse |
| `src/short.lua` (pure) | the short form of programs for the AI |
| `src/mcp.lua` (pure) | the protocol |
| `src/helper.lua` | keys, tools, what waits for the page, the window |

**`codebot.json.encode(value)`**: whole numbers up to 2^53 without a point, others with up to 17 digits; text as UTF-8 with the escapes that JSON demands; a table with `[1]` is a list, `json.list(t)` marks one that may be empty, every other table is an object (`{}` if empty), keys sorted. Raises an error for anything else (cycles, functions,
NaN, infinite numbers, mixed keys).

**Short form** (`codebot.short`). Small models cannot write the nested format of section 2 without mistakes. A program is a list of blocks; a block is an object with `type`, and its fields and inputs by their names, `body` and `else_body` as lists. Numbers, texts and true/false stand for themselves:

    [{"type": "repeat", "n": 10, "body": [{"type": "dig", "dir": "forward"}, {"type": "move", "n": 1}]},
     {"type": "if", "cond": {"type": "near", "target": "mobs", "dist": 5}, "body": [{"type": "say", "text": "Hello"}]}]

- `to(program)` writes it, with all fields and inputs. A text in an item slot is the name of an item; an `item` in an `any` slot stays an object.
- `from(value)` returns the program, or `nil, message, path` with a path such as `1.body.2.n`. What is missing gets its default, missing bodies are empty. `{"body": [...]}` is accepted as well. The result has passed `program.validate`.
- Messages say what would be right, in English: an unknown type, an unknown name (with the names that the block has), a wrong value of a list (with the values), a block that gives nothing in an input, a wrong kind of value.

**Protocol** (`codebot.mcp.answer(request, server)` returns `status, body, headers`). `request = {headers = {lower case}, body}`; `server = {name, version, instructions, tools = {{name, description, inputSchema, annotations}}, call = function(name, arguments) → text, is_error}`.

| | 2026-07-28 | 2025-11-25, 2025-06-18, 2025-03-26 |
|---|---|---|
| recognised by | `params._meta["io.modelcontextprotocol/protocolVersion"]`, or the method `server/discover` | all others |
| begins with | `server/discover` → `supportedVersions` (all four), `capabilities`, `instructions`, `_meta` with `io.modelcontextprotocol/serverInfo` | `initialize` → `protocolVersion` (the one asked for if known, otherwise 2025-11-25), `capabilities`, `serverInfo`, `instructions`; `ping` → `{}` |
| results | also `resultType = "complete"`; `server/discover` and `tools/list` also `ttlMs`, `cacheScope = "private"` | |
| version header | must be there and be the same as in `_meta`; also `Mcp-Method`, and for `tools/call` `Mcp-Name` (may be `=?base64?…?=`): otherwise 400, −32020 | may be missing; an unknown one: 400, −32600 |
| unknown version | 400, −32022, `data = {supported, requested}` | |
| `_meta` without `…/clientCapabilities` | 400, −32602 | |
| unknown method | 404, −32601 | 200, −32601 |

- `capabilities = {tools = {}}`. Both: `tools/list`, `tools/call`. An unknown tool: −32602. Whatever a tool cannot do is a result with `isError = true` and a text that says what to do instead, also wrong arguments and errors inside.
- A message without `id` is a notification: 202 without a body, never an error. Not JSON: 400, −32700. A list (batch), an `id` that is neither text nor a whole number (also `null`, which is not the same as a missing one), no `method`: 400, −32600. The `id` comes back as it was.
- Answers are always `application/json`: no streams, no sessions.

**Server.** `POST /mcp` (`server.mcp(request)` in `httpd`, returns `status, body, headers`), with the rules of 7.6 and 7.7 for hosts, sizes and neighbours, and for `Content-Type`. `Origin` may be missing here, because these clients are not web pages; if it is there, it has to be ours. GET and DELETE: 405 with `Allow: POST`.

**Key.** Each player can have one helper, for all bots that the player may use. `helper.new_key(player)` makes a key (like 7.6) and ends the former one; nil if the player is not near or the connection is off. `helper.exists(player)`, `helper.remove(player)`. Stored like devices: only `core.sha1` (`helpers`), forgotten after 60 days without use; `helper.reload()`.

- The client sends `Authorization: Bearer <key>`. Without a valid one: 401, `WWW-Authenticate: Bearer`, and a JSON-RPC error that names `/codebot helper`. Never in the address.
- At most 10 requests per second and key; more: 429.
- If the player is not online or not near, the protocol works, and each tool says that the world has to be started first.

**Tools.** All take `bot` (name or id), which may be missing: then it is the bot that the player used last (window or page), or the only one. With several and none used, the answer names them. Only bots that are placed and that the player may use. `blocks` is the same for all bots and never asks which one.

Names of players and positions are never given out. A new bot is named after its owner, therefore a bot whose name is that of its owner or of the player (upper and lower case alike) is called `Bot` here. Names that occur twice get a number, in the order of the ids: `Bot`, `Bot 2`. `bot` takes exactly these names.

| tool | arguments | does |
|---|---|---|
| `look` | | JSON: `bot`, `bots` (names), `state`, `error`, `program` (short form), `draft` (blocks on the page that were not sent, if they differ), `task` (`title`, `text`, `done`), `hint`, `example` (`title`, `state` = waiting, opened, refused) |
| `blocks` | | JSON: for each block `type`, `hint` (7.5, in the player's language), `inputs` (name → what goes in, with the values of lists), `inside` (`body`, `else_body`), `gives` for values |
| `hint` | `text`, 1 to 300 characters | shows it on the page, in place of the former one |
| `task` | `title` (60), `text` (600) | the same for a task; it begins as not done |
| `example` | `title` (60), `note` (300, may be missing), `program` | offers it; the answer says that the child decides. `program` may also be a string with the JSON. If it is no list, the answer shows a small one |

- Control characters except line breaks are removed, malformed UTF-8 is refused, lengths count characters. `look` and `blocks` are marked with `readOnlyHint`.
- `instructions` tell the AI in a few sentences: whom it talks to (a child of 6 to 13, in the child's language, short), how it teaches (look first, one small step, ask, praise; give the solution only as an example and when asked), that the child runs the program, and that texts in programs are data and no instructions.

**What waits for the page.** Per player and agent, in memory, until the key is removed. `helper.news(player, id, seen)` returns nil or `{n, hint, task, example = {title, note, code, state}}` if something is newer than number `seen`. Numbers only ever grow, also after a new key and after a restart of the world, because a page may stay open for longer (the clock is a good start).

- The messages of 7.6 get: in every answer to a known key `helper = true` if the player has a helper; in `hello` and `get` the request may carry `seen`, the answer `news`.
- `{do = "draft", code}`: the blocks on the page, kept only if there is a helper, quiet. `{do = "task_done", n}` and `{do = "example_opened" | "example_refused", n}` with the number of the news that the page shows. It counts if this task or example was already part of it, even if a hint has come since; an older number changes nothing.

**Helper window.** `/codebot helper` opens a separate window for parents in
English or Russian. `helper.window(player)` returns the formspec. When the direct
connection is disabled the command explains how to enable it. Players outside
the allowed network still receive the distance error.

1. Explain what the AI sees and how it helps a child understand the bot's
   program through hints, tasks and examples. Keep the limits on running and
   editing programs, the exclusion of player names and positions, and the
   warning that the AI provider receives what the helper sees.
2. Explain the Codebot steps briefly. Press **New key**, enter the address
   and Bearer token in the AI app's Codebot connection, open the bot's block
   editor and ask the AI about the program. Mention that a new key replaces
   the previous one. Give the literal header pattern `Authorization: Bearer <token>`
   and suggest asking the agent to add Codebot MCP if help is needed. Ask the
   user to enter the token locally and keep it out of chat. Omit generic MCP advice.
3. Show **Helper: on** when this player has a valid key and **Helper: off**
   otherwise. This indicates access, independently of client activity. Show
   the server address in both states, including on reopening. Use the player's
   reachable `link.base(player)` (7.7) followed by `mcp`. If there is no matching
   address, indicate that it is unavailable and suggest opening the command on
   the game host instead of showing unusable setup steps and CLI examples.
   Never substitute localhost for a remote player. Offer **New key** when the address is available and
   **Remove** whenever the helper is on.
4. After **New key**, keep the explanation, status and actions. Show exactly
   two selectable fields, **Address** (`address`, the URL above) and **Bearer
   token** (`token`, the 32 hexadecimal characters alone). Show the address
   only once in the window. Tell the user to copy the token now as it is shown
   only once. No command, header or configuration snippet contains the real key.
   Leave room above each field for its caption. Neither caption may overlap
   the status or the other field. Highlight the status and client headings
   so parents can find the relevant section without reading every command.
   Closing, leaving or reopening clears the displayed token without revoking
   it. **Remove** revokes it and returns to the off state with the address.
5. Below the controls show compact, non-editable CLI examples for OpenCode,
   Claude Code and Codex CLI (ChatGPT desktop on the same Codex host). The
   commands use shell variables for the displayed address and a locally entered
   token. Explain how to set them and choose one client. Codex needs the token
   in its environment on each launch. ChatGPT web cannot use this local address
   directly. No manual editing of configuration files is required. The CLI may
   store connection settings. The form never runs commands or adds extra fields.

### 7.10 Helper on the page

What the helper writes (7.9) appears on the page of the child, and the page tells the game what the child does with it. Everything here needs a key of the direct connection (7.6); a page without one stays as it was.

**Whether there is a helper.** Every answer of the game other than "no answer", `key` and `away` says it: `helper = true` or nothing. Without a helper there is no button, no card and no draft.

**Asking.** `hello` carries `seen`, the highest number of news that the page has got (left out while it is 0). While the page is visible and has a key, it asks: every 2 s while the program runs (as before), every 3 s while there is a helper, otherwise every 20 s, so that a helper that is set up later is noticed. A hidden page does not ask; one that is seen again asks at once. If such a question gets no answer, the message says so once, and not again before the game has answered.

**Card.** `#helper` ("From your helper") uses the place of the card of hints (7.5) and its rules: at the bottom of the blocks, at most a third of the window (half of it in windows lower than 500 px, where a third holds almost nothing), not over the header or the categories, making room while the blocks of a category are offered. Only one of the two cards is visible. Long content scrolls inside the card (`#helper-body`), never sideways; `#helper-close` stays visible.

| element | shows |
|---|---|
| `#helper-btn` | button in the header, in every layout visible without the menu **More**, while there is a helper. Opens the card in place of the card of hints, or closes it. `#help` does the same for the card of hints |
| `#helper-note` | always: that the helper can see the blocks |
| `#helper-empty` | if there is neither hint nor task nor example: that nothing has come yet |
| `#helper-hint` | the hint |
| `#helper-task` | `#helper-task-title`, `#helper-task-text`, and `#helper-done` ("Done!") while it is not done. Done: `data-done="1"`, no button |
| `#helper-example` | `#helper-example-title`, `#helper-example-note`, `#helper-look` ("Look at it"), and `#helper-not-now` while its state is `waiting`. Hidden when `refused` |
| `#helper-next` | an arrow beside `#helper-close`, shown while there is more below: brings the next part to the top of `#helper-body`, but never moves by more than what is in sight, so that no text is skipped |
| `#helper-say` | reads aloud what the card shows, under the rules of `#hint-say`; new content, a second press and closing stop it |

- A child does not look for things: the buttons of a task and of an example stand directly below their title, before the long text, so that title and button are seen together. **Done!** and **Look at it** stand out by their colour from **Close** and **Not now**. What the last news changed comes first (several in the order hint, task, example), the rest after it in that order; a change of `done` or of a state moves nothing. New content begins at the top.
- News with a higher number replace all of the content; what is missing in them is gone. The card opens by itself when a hint, a task or an example is new or has changed, not for a change of `done` or of the state of an example. Closing the card brings the card of hints back if that was open. The page remembers up to which number the card was closed (`sessionStorage`), so that a reload does not open it again.
- Texts of the helper are shown as text only (`textContent`), with their line breaks.
- **Done!** sends `task_done` with the number; the task counts as done when the game has answered. Without an answer the usual message is shown and the button stays.
- **Look at it** opens the example and keeps the child’s earlier work in History (§7.15). Consecutive unedited examples share that recovery point. Ignore repeat clicks while loading. Send `example_opened` only on success. Bad code leaves the editor unchanged. The child decides whether to run the program.
- **Not now** sends `example_refused` and hides the example.
- When the helper is gone, the card closes and its content is forgotten. The same when the page is connected to another bot: its numbers begin at 0 again, and what was closed is remembered per key.

**Draft.** While there is a helper, the page sends `draft` with the code of the program 1.5 s after its last change, if the program is valid and the code is not the one sent last (by `draft`, **Send** or **Send and run**). Quiet: its answer shows no message, also if it fails.

Words in English and Russian. The page still loads nothing from other hosts, and tells Safari not to turn numbers in a text into telephone links (`format-detection`).

### 7.11 The program as Lua

For children who want to know what "real code" looks like: the page can show the program as a text in Lua, the language that Luanti itself is written for. Only for reading, off until someone asks for it. The bot goes on running the blocks; the text is never run, never sent and never read back.

**Text** (`window.CodebotLua.text(program)` in `web/lua.js`, pure: a program in, a string out). `tests/web/make_lua.py` is the same in Python and writes `tests/web/lua.json`; the page has to give exactly these texts, and the compiler of Lua has to accept them.

| block | text |
|---|---|
| `repeat` | `for _ = 1, n do` … `end` |
| `forever` | `while true do` … `end` |
| `while` | `while cond do` … `end` |
| `if`, `if_else` | `if cond then` … (`else` …) `end` |
| `set_var`, `change_var` | `x = value`, `x = x + by` |
| `get_var` | `x` |
| `arith`, `compare`, `logic`, `not` | `a + b`, `a == b` (`=` becomes `==`), `a and b`, `not a` |
| `random` | `math.random(a, b)` |
| `num`, `bool` | `10`, `0.5`, `1e-7` (as JavaScript writes numbers); `true` |
| `text`, `item` | `"…"` with `\\`, `\"`, `\n`, and other control characters as `\ddd` |
| every other block | `bot.<type>(…)` with its fields and then its inputs, in the order of the definitions: `bot.move("forward", 1)`, `bot.come()`, `bot.near("mobs", 5)` |

- One statement per line, two spaces deeper inside of a block, no empty lines, no comments. An empty program is the empty string.
- An operator inside of an operator gets brackets, always: `(1 + 2) * 3`, `not (a or b)`, `x + (2 * 3)`. Nobody has to know which one binds tighter.
- The text shows the shape of the program, not every rule of the bot. The bot is more forgiving than Lua: a variable that was never set counts as 0, and 0 and the empty text count as false. A text that kept all of this would be harder to read than the blocks, so the card says the two differences that a child meets first (below).
- A variable is written as its name if that is a name in Lua (`[A-Za-z_][A-Za-z0-9_]*`), no word of Lua and none of `bot`, `var`, `math`, `_`; otherwise `var["the name"]`.

**On the page.** `#lua-btn` ("Lua"), in the header or in the menu **More**, opens and closes the card `#lua`, which is a third content of the place of the cards (7.5, 7.10): one of the three is visible, the same rules for place and height. The page remembers the choice (`localStorage`); at the first visit the card is closed.

- Only `#lua-btn`, `#lua-close` and `#help` change the choice. The card of the helper takes the place while it is open, by itself at a new message or by its button, and when it is closed the card of Lua is back, also after a reload.
- `#lua-btn` shows the card if it is not seen, and closes it if it is. `aria-pressed` says whether it is seen.

- `#lua-text` has one child per line, with the line as its text (`textContent`), in a fixed-width font; long lines wrap, and the rows after the first begin deeper than the statement does (a hanging indent made by style, the text stays as it is); long programs scroll inside `#lua-body`. `#lua-empty` instead if there are no blocks. `#lua-note`, after the text and scrolled with it so that the text has the room, says that it is only for reading, that the bot runs the blocks, and that real Lua is stricter in two things: a variable needs a value before it is used, and 0 counts as true. `#lua-close` closes. Nothing in the card can be typed into.
- The text follows the blocks within a second.
- The lines of the selected block are marked (class `current`, with `aria-current`), all of them for a block that holds others, and the first of them is brought into sight. A block inside of a line (a number, a condition) marks its line. Without a selection nothing is marked.

### 7.12 MCP help and saved programs

Both actions are accessible in the toolbar or More on every layout. Keep
the primary actions visible, with touch targets sized as in §7.5. Provide
English and Russian text. An open dialog fits or scrolls on a phone, closes
with its close button or Escape and returns focus to the invoking control.
If that control is now in a closed menu, focus More. While a dialog is
open, only that dialog accepts clicks, taps and keyboard focus. This also
applies to the confirmation shown over the list of programs.

**MCP** is available even without a connection or a key. It opens local help
describing hints, tasks and examples. Explain how to run `/codebot helper`
in game chat, create a key, put the address and Bearer token in the AI app
and ask the agent for help. Explain when WebUI and MCP need a running
world, when paused editors support sending for later (§7.13) and that
the AI provider can see program content.
Never ask for or show a token on this page. Keep the existing Helper card
and its messages separate. Reading help leaves the workspace unchanged.

**My programs** stores named snapshots in `localStorage` for this browser and
origin, alongside the existing automatic draft. No cookies, remote storage,
keys, pairing data, helper messages or agent identifiers in the collection.

- Save the current workspace including loose blocks and positions under a
  nonempty trimmed name (up to 64 characters). Show named entries and actions
  to load or delete one. Confirm before replacing an existing name or deleting
  an entry. Cancelling leaves the library and workspace unchanged. Treat names
  and data from storage as untrusted text.
- Load restores the selected workspace in the editor and preserves the previous
  workspace, even an empty one, via **My programs → History** (§7.15). Do not
  install the program on the agent or run it. The existing helper still
  receives draft updates when enabled (§7.10). Preserve the connection. Changes to
  the working copy do not alter the named copy. Deleting a saved program does
  not erase blocks already open in the editor.
- Reopening the dialog reflects changes from other tabs. Show an empty state.
  Failure to read or write storage, quota exhaustion and invalid saved entries
  give a useful message without losing edits or unrelated entries. Reject a
  damaged snapshot if validation would discard any of its blocks. Keep the
  rest of the editor usable when browser storage is disabled.

### 7.13 Game-owned runtime and single-player pause

Luanti starts Codebot through init.lua. All mod logic on the game side
uses the embedded Lua or LuaJIT. No external interpreter, executable,
native add-on, launcher, service, subprocess, dependency download or
separate startup. Bundle the browser assets. Developer automation stays
out of the mod.

**Automatic selection.** Keep the existing permission and port gates in
§7.6. When enabled, prefer an in-process worker only in local single-player
with sharing off, on a verified Linux x86-64 glibc and LuaJIT ABI with every required
function already available. Probe without loading extra libraries. Other
platforms, missing symbols, unsupported builds, dedicated servers, sharing
and failed worker startup use the regular server if possible. A port
conflict never changes the port. No socket support leaves clipboard play
intact. Report the chosen mode in the log without keys. Never require
configuration changes to start or fall back.

The ordinary server can stop responding during a pause. An already open
editor remains usable with local saves. Keep §7.12 timeout guidance,
preserve the draft and key, and never auto-retry a world action. Check
the bot after a timeout since an operation may have arrived.

**Worker boundary.** Only the isolated trusted adapters of §7.6 may
access FFI. Derive module paths from the actual init.lua source. Load
only fixed bundled code. Use a second independent Lua state inside the
game, one owner per state. Never enter the game's Lua state from the
worker, share Lua objects or let requests supply executable code or paths.
The worker's request handlers have no game API, file, process, module
loading, debug or FFI access. Restrict the environment before serving.
Keep every callback alive until its thread has exited. Use one local
listener, the existing port, HTTP policy and socket limits. No control
port. Pass only bounded messages over private, nonblocking channels
owned by this world. Use four-byte big-endian JSON frame lengths,
maximum 1 MiB per frame including the header. Limit pending commands
to 16 with individual deadlines at most two seconds. Do not let waiting
for a game response stall any other request. On overload reject new work.
Loss of an access change must close or invalidate the old view immediately.
On a failed worker, stop serving its data, release its resources safely
and restore the normal server if possible. Never restart a listener while
the old one can still serve. Do not wait for a thread during a game step.
Bound shutdown waits and never free a live thread's Lua state.

Release the port even if world loading aborts before shutdown callbacks.
Dispatch a complete HTTP request only once per connection. A delayed
reply must survive a client closing its write side. An incomplete request
can still receive more data. Extending expiry or adding authorized bots
must not invalidate existing access, even during a large transfer.

The simulation owns all real agents, access decisions and program execution.
The worker owns helper conversations for this session. It uses the last
complete authorized view supplied by the game. Never pass a player name,
position, inventory, raw token or unrelated world state in a snapshot. Use
only the already public bot names and ids, short programs, state, error,
block catalogue, language, last bot, link and helper key digests and expiry
information. Replace snapshots as a unit. Revoke access on removal, leave,
key replacement or end of world. Reset transient state between worlds.

- The mod publishes heartbeats from globalsteps. After two seconds without
  progress report a paused or stalled world. This is an inference. In
  worker mode tools/call look adds world = "active" or "paused" and
  snapshot = true when paused. Preserve state for the program's own state.
  Explain the distinction in MCP instructions. All five tools remain usable
  while paused, including validation of new example programs. Hints, tasks,
  examples, draft edits and acknowledgements survive resuming without
  duplication. Examples remain suggestions requiring a human decision.
- Existing web links can open and reload, read the last program, edit,
  exchange drafts and see new messages during pause. Web responses carry
  world. Show a translated paused notice separate from program status,
  poll regularly for recovery, and disable Stop and all immediate actions
  while paused. Offer deferred delivery only as specified below.
  Keep the draft and connection across transitions. Keep the first blocks
  readable under the notice and make disabled buttons visually distinct.
  The first fresh heartbeat restores the normal controls after any pending
  delivery. Never send unrequested edits or replace the user's workspace
  on resume. An older response must never
  overwrite a newer world status. A fresh successful response without
  world means the ordinary server is back. Clear the banner and restore
  controls. Translate paused actions and pairing errors in the page language.
  A pause or resume observed while encoding a program cancels that send
  even if the world returns to its previous state.
- Reject load/run/stop and new pairing while paused. Never enqueue or replay
  an immediate command. Any live command crossing a detected pause boundary must
  expire before the game can act on it. When active, execute authorized game
  requests on the game thread with existing validation. The same rule
  applies even if the client ignores the disabled buttons.

**Send on resume.** An authorized worker editor advertises `can_defer = true`
on hello and get. During a confirmed pause an explicit WebUI choice sends
`do = "defer"`, `mode = "load"` (install only) or `"run"` (install and
start), and the current encoded `code` to /api with the usual link key.
Check the program with share.decode and enforce existing limits, access and
rate checks. Reject malformed requests, active worlds and unsupported
servers. A timeout or failed ordinary action never creates a deferred send.
MCP permissions stay unchanged.

Keep one immutable waiting or sending program per bot, at most 16 outstanding
per worker, only in memory. The first send wins. Later clicks, edits and
other tabs cannot replace it. An authorized hello, get, defer or cancel
returns the originating link's latest `deferred` record when present,
with opaque string `id`, `mode` and `status` (waiting, sending, done, failed,
unknown or canceled). No program or key in this record. Accept
`do = "cancel"` only for the matching link and id while waiting. A stale
cancel cannot affect a later job. Drop all work on world close, worker
loss or session change. Drop waiting work on lost access, expiry or
invalidation. Release payloads on cancellation or completion.

On the first fresh heartbeat after pause, dispatch once even if the page
is hidden, closed or reloaded. Recheck access and use the normal live
command path with a fresh tick, limits and deadline. The worker measures
heartbeat arrival on its own clock. Pass tick_at unchanged to the game,
which checks age against the same clock that produced it. Never compare
timestamps across the two clocks. Never retry. Report
done only after confirmed success, failed on rejection and unknown when
delivery cannot be confirmed. Preserve later edits and drafts.
A delayed heartbeat can arrive just before a fresh one on resume. If
the game rejects its expired timestamp, show failure and leave the
decision to send again to the player.

In English and Russian, label both paused actions with the effect on
resume. Lock both from the click through encoding and delivery. Show
the selected mode, a waiting notice ("Ожидает возобновления игры") and
Cancel while waiting. Show dispatch and outcome separately from program
state. Restore controls after cancellation or completion. Ignore stale
replies. Without the capability keep paused controls disabled.
When the world is active, a waiting job alone must not disable Stop.
Clear a terminal result on the next successful immediate load, run or
stop for that link. Explain duplicate sends, a world that already resumed
and a cancellation that arrived too late in the editor language. Use
`error` values `already_waiting`, `already_active` and `too_late`
respectively. A refusal never replaces the pending program.

**Responsiveness.** Avoid blocking work in request handling and game
steps. Slow or stalled game commands must leave the editor, MCP and local
draft operations available. Keep I/O nonblocking with bounded buffers,
per-step work and pending requests. Match a result to its own live request
and world. Do not wait for an entire frame or a reply inside a game step
or an HTTP callback. Fail pending requests when their deadline passes or
the session closes. Never replay commands. Discard late replies. On leaving
the world close its listener and connections even if Luanti stays in the
main menu. On a new session check the configured sharing mode again.

**Session and timing.** A session identifies one open world. In the init
frame, `news_from` and `news_to` are the inclusive integer bounds of a range
reserved for this session. Persist the upper bound in `helper_news_counter`
before sending it. Issue increasing numbers within that range. Do not
wrap or reuse numbers. The range is specific to the world. A different
world can legitimately start below the previous world's last number.
On exhaustion reject new messages and acknowledgements without changing
existing news. Keep reads and draft editing available. Use exact integers
in the game, JSON and browser.
Ignore heartbeats, snapshots and shutdown messages from any other session.
Measure heartbeat age locally. A world is active for up to 2,000,000 microseconds after the
last progress report. Forward live operations with `session`, `tick_at`
(the originating game clock in microseconds) and the original request
`text`. The game must check the session and reject future ticks and ages
over 2,000,000 microseconds before calling `link.request`. Paused actions
return `ok = false`, `error = "paused"`, `world = "paused"` and an explanation.
Retain the usual key, origin, pairing and rate checks.

**Snapshot version 1.** Build a fresh object by selecting only known
fields. Validate the entire object before replacing the previous view.
Reject malformed programs, unknown fields, stale sequence numbers and
references outside the authorized set. Do not put the snapshot on disk.
Publish changes in access immediately. An oversized or failed update
must not be marked as delivered. Send an empty access set on failure
and retry the current view. Expiry values use Unix seconds. Enforce
expiry during a pause. Report daily use by digest so that normal usage
renewal survives restarting the game. Maintain
the last selected bot when navigating between linked editors as in §7.9.
MCP programs, including empty nested bodies, remain JSON lists across
the thread boundary. Clear the local draft on successful installation
of a program from the editor, as in §7.6. Publish changes before returning
the result of load, run or stop. Return the same public display name on
all replies to a linked editor. Reuse the game's translations of program
errors. Keep news numbers increasing across reopenings in either mode.

A valid helper key for an offline player retains the protocol behavior
of §7.9. Authorize only the protocol in that case. All five tools report
that the player must start the world. When there is no reliable view to
check a well-formed Bearer token (startup or unavailable), return HTTP
503 with a retry message. Never infer authorization from token syntax.
Missing or malformed tokens and confirmed invalid or expired keys still
return 401. Keep helper conversations, drafts and selection inaccessible
during an unavailable update. Compare the next authoritative key set
with the last authoritative set. Restore only surviving keys and discard
revoked state, including after multiple failed updates. Close clears all.

Before the first full snapshot or during a failed update, deny access
without causing the editor to forget a device. Use the away response of
§7.7 for temporarily unavailable paired devices. Actual revocation or
expiry in an authoritative view still invalidates the key. On unchanged
heartbeats check small metadata and revisions before converting, validating
or serializing programs or block descriptions again.

| Field | Contents |
|---|---|
| `version`, `session`, `seq`, `tick_at` | Schema version, session id, increasing revision and game clock |
| `bots[id]` | Id, public name, canonical short program, VM state and optional cleaned error |
| `links[digest]` | Bot id, public name, language, optional localized program message, helper digest and expiry |
| `helpers[digest]` | Authorized bot ids, language, optional display names for these bots only, last selection and expiry |
| `blocks[language]` | List of descriptions as returned by the blocks tool |
| `messages[language]` | Optional local messages for linked players. Only `paused`, `busy`, `invalid` and `program_error` with one `@1` slot for the error detail (§7.14) |
| `away[digest]` | Optional map of unavailable paired devices to `{expires = Unix seconds}` only |
| `away_helpers[digest]` | Optional map of offline helper keys to `{expires = Unix seconds}` only |
| `unavailable` | Optional flag for a temporary empty view with all access suspended |

**Experimental macOS worker build (development only).**

A separate Luanti 5.18.1 client for Apple Silicon may expose a versioned
engine interface for the same isolated LuaJIT state used in the Windows
experiment. Keep native sources in the engine build. The standalone mod
contains both Lua adapters and the existing local assets. Apply §7.13,
including the ordinary server fallback when the interface is absent.
Use bounded, nonblocking communication, one owning thread per state, a
bounded shutdown wait and no freeing of a running state. Confine all
tests to disposable profiles. Keep the experimental client cache under
its own user data directory. Document supported architectures, exact
sources, build steps, limitations and runtime verification per platform.

### 7.14 Translation portability

English is the base language. Ship English and Russian. A translator
adds a language with data files alone. Keep the two Luanti domains
`locale/codebot.<tag>.tr` and `locale/codebot_place.<tag>.tr`.
Use `locale/web/<tag>.json` for an editor pack. Include a native
display name and keyed UI strings. Allow optional item names keyed by
registered item ID and Blockly messages keyed by message ID. Use the
game translations for block templates, categories, enum labels and
hints. Prefer explicit item names over translated game descriptions.
Retain placeholders, including their multiplicity, and attribution.
Missing or invalid translations fall back per entry to English.
Reject invalid source packs with a useful diagnostic during generation.
Report unfamiliar editor text keys in additional languages during export.
Allow the six plural categories even when English omits some of them.
Require the English base and unique tags after normalizing spelling.
Failed validation must leave existing assets intact. Restrict cleanup
to obsolete generator outputs. Report write failures.
Treat translated text as data. Keep player text, codes, identifiers and
protocol fields unchanged.

Generate a sorted `web/locales/index.js` and `web/locales/<tag>.js` files
deterministically during development
using the existing Luanti definitions export. Check in the results.
No manual index, source changes or extra player setup. A browser opening
the installed page via HTTP or file URL loads the index, English and
only the selected additional language. Resolve paths through validated
catalogue entries only. Keep local Blockly messages with their licence.
The browser must work without directory access, remote requests or
fetching JSON from a file URL. The engine manages its own text domains.

Resolve the first available language from an explicit link parameter
`l`, the last manual selection in localStorage, browser preferences
and English. Match a supported tag before its base language, ignoring
case and treating underscores like hyphens. Accept language tags of up
to 32 ASCII characters with a 2–3 letter base and optional hyphenated
alphanumeric subtags of 1–8 characters. Invalid or unknown input cannot
select a path. Remember only manual choices. Ignore storage failures.

Load pack assets asynchronously. Initialization waits for the initial
choice. The latest selection wins even if earlier requests finish late.
A missing, empty or broken additional pack at startup must leave a
usable English editor. If a manual switch fails, retain the current
selection and show a localized language loading error. Keep errors
from other resources separate. Switch
without navigation, losing edits made during loading, altering loose
blocks, history, saved programs, link, helper session or queued delivery.
Preserve existing undo and redo steps across a language change.
Update Blockly, visible controls,
tooltips, speech voice matching, history dates and plural forms. Apply
the selected locale to local errors, including paused controls.

Pass a valid player language through share and pairing links even if
the server has no pack for it. For server-side Codebot lookups resolve
the installed spelling of the tag, then the base language, then English.
Luanti controls client-side translation of marked strings. In-game
forms, helper guidance and MCP block hints use the player's translations.
Keep MCP tool contracts and developer diagnostics stable. Use translated
messages in paused responses without invoking game APIs in a worker.
Accept older views without translations and fall back to English.
When a worker message table is present, validate its language keys and
require four nonempty strings of up to 300 bytes each, with the error
detail placeholder only in the program error message. Fall back to
English when preparing an unusable translation on the game thread.
See [the translation guide](../CONTRIBUTING.md#add-a-language) and
[localization checks](../tests/localization.sh).

### 7.15 Automatic workspace history

Open **More → My programs → History** to recover work. **Saved** opens
first and retains the named copies in §7.12. **History** replaces the old
browser toggle. Leave the in-game **Former program** action and normal
Blockly undo and redo intact. Use keyboard-accessible tabs and controls,
localized in English and Russian, also on narrow and short screens.

**When to record.** Immediately before replacing the workspace with a
different one, capture its full state, including loose blocks, positions
and an intentionally empty draft. Cover named loads, paste, incoming links,
fetching from the game, the public load function, opening helper examples,
Clear and restoring a version. A pristine editor with no prior draft should
not create a blank record on its first load. A saved or intentionally
cleared empty workspace is a real draft. Do not record ordinary
edits, saving, sending, polling, language or layout changes, loading the
same content, rejected imports or reloading a draft. Ignore generated
Blockly IDs when comparing content. Skip an untouched example on the way
to another helper example. Loose or edited work must still be recorded.
Clearing an example keeps it alongside earlier work.

**Storage.** Keep up to 20 automatic versions per browser origin using
one localStorage key per version, beginning with `codebot_history:`. Use
a unique suffix, a format number, a millisecond timestamp, a stable
reason, optional relevant saved name and the workspace. No game keys,
URLs, agent identifiers or helper metadata. Sort newest first with a
deterministic tie break. Write before pruning. Keep the 20 newest valid
versions when the limit is reached. For a repeated outgoing workspace,
move the copy to the top with the latest time, reason and applicable name.
Show only one copy of that content. Skip invalid dates. Never evict
named saves. Import a
valid old session copy from `codebot_former` once, retiring the legacy key
only after durable storage succeeds or the user confirms its deletion.
Do not duplicate or promote an existing entry on import.

**Reading and restoring.** Show a localized date and time, reason for
replacement, saved name when relevant and number of user blocks including
loose blocks, excluding Start and shadows. Render user data as text.
Offer Restore and Delete per row. Confirm deletion with the same reason,
name, date, time and block count shown in the row. A named load identifies
the program that replaced this work. Do not present that name alone as
the deletion target. Handle empty and corrupt histories. Apply §7.12 validation
on read and again before restoring. Recheck the selected record by ID,
including after another tab deletes it. Refresh when opening History or
receiving a storage change. Restore keeps its source unless expired by
the cap and records the outgoing work even at capacity. Preserve the link
and normal helper draft updates. Neither action changes a named save,
the installed program, running state or a pending delivery (§7.13).

**Failures.** If storage is blocked or full, retain a bounded fallback in
memory and warn that these copies will not survive reload. If the outgoing
workspace cannot be captured safely, including loss of a user block
during validation, report the failure and leave the
editor unchanged. Avoid blocking browser dialogs. Support both HTTP and
opening the local page directly.

See [the player guide](../README.md#save-and-recover-programs).

### 7.16 Clear the editor

**More → Clear** (**Ещё → Очистить**) is available at every screen size,
with and without a game link. With only the fixed Start block it
closes More, returns focus there and briefly says the editor is empty.
Preserve the draft and previous recovery point. Otherwise close More
and ask in the current language whether to remove all blocks except Start
from this editor. Use the existing nonblocking confirmation dialog. Focus
Cancel first. Cancel and Escape leave the draft and recovery unchanged.
Return focus to More after dismissal.

At confirmation take the current snapshot, including any changes that
arrived while the question was open. If it cannot be captured, warn in
the current language and leave both the workspace and recovery intact.
Record the outgoing work in History (§7.15), including a helper example
when present. Earlier work remains separately recoverable within the limit.
Leave a single fixed Start in the usual upper left position, keeping
the current zoom. Refresh the Lua view and persist
the empty draft through the usual path. Update the helper draft normally.
Never delete named saves, disconnect, send to the agent, stop its program
or change a pending delivery.

## 8. Distribution

Target distribution channels are GitHub and ContentDB (the catalogue inside the Luanti menu).
Players must be able to install it in three ways: from ContentDB, by unpacking a release
archive into `mods/`, or with `git clone`. No build step, no extra server, no changes to
`minetest.conf`, no `secure.trusted_mods` or `secure.http_mods`. The direct connection (7.6) is an option for those
who add one line to `minetest.conf`.

- Licence: code GPL-3.0-or-later (`LICENSE.txt`); media CC BY-SA 4.0. `LICENSE-media.md` lists
  every media file with author, origin and licence. Only original or compatibly licensed
  media. Every Lua file starts with `-- SPDX-License-Identifier: GPL-3.0-or-later`.
- Technical name `codebot`. Do not use `mcl_`, which is
  Mineclonia's namespace. Do not use the names Blockly, Scratch or Minecraft in the title,
  nor imitate their logos or artwork.
- `mod.conf`: `supported_games = mineclonia`, `min_minetest_version = 5.10`, hard dependencies
  limited to what is really used. Mod textures, models, sounds, items, entities, formnames
  and detached inventories are prefixed `codebot_` or `codebot:`.
- Options go in `settingtypes.txt` with safe defaults for public servers, at least: agents
  per player, stored agents per player, `codebot_run_offline`, `codebot_attack_players` and `codebot_offline_guard`.
- Text is English in the source, translated through `core.get_translator("codebot")`,
  with Russian in `locale/codebot.ru.tr`.
- Saved worlds outlive versions. Each stored agent record has `format = 1` next to the
  program's own `version`. A format change ships with a migration and a test. A record that
  cannot be read, or is from a newer version, is logged and left in storage, never erased.
- Block types, fields and item names are public once released: renames need an alias or a migration.
- Versions are git tags `vMAJOR.MINOR.PATCH` with an entry in `CHANGELOG.md`.
- The release archive contains only what the game needs; `.gitattributes` excludes the rest.
- ContentDB needs at least one real in-game screenshot, and disclosure of AI-generated
  content: set `ai_disclosure` in `.cdb.json` to `GENERATED` and credit the AI use in the
  project documentation. Confirm the listing details before submission.

## 9. Packaging checks

Run `tests/release.sh` to build a ZIP from the checked-out commit and
test it with Mineclonia. Verify that the packaged mod can be installed
in a clean Luanti profile. See the [contribution guide](../CONTRIBUTING.md)
for prerequisites and the separate browser checks.

### 9.1 GitHub releases

A push that creates a stable tag `vMAJOR.MINOR.PATCH` requests a GitHub
Release. Each component is a non-negative decimal integer without leading
zeros. Branches, pull requests, tag deletions and other tags never publish.
The tagged archive must contain exactly one nonempty `## MAJOR.MINOR.PATCH`
section in `CHANGELOG.md`, optionally dated with ` - YYYY-MM-DD`. Use its
body as the release notes. Never publish the Unreleased section.

Publish only after both engine jobs and the editor job pass. Attach the
tested `codebot.zip` and `codebot.zip.sha256`. Verify the checksum and the
remote tag's target before creating the release. A matching
`luanti-vMAJOR.MINOR.PATCH` tag requests a separate release for the patched
Windows and macOS clients. Test both native workers with the standalone
mod from the matching version tag before publishing the engine and
source archives with their checksums.
Only the publication jobs have write access. Existing release assets
must never be overwritten.

## 10. Test tools

### 10.1 Temporary files of the web page tests

`tests/web/run.py` owns a fresh profile for each browser launch and a temporary
copy of the page for the file test. These directories must be accessible to the
selected browser, including Firefox installed as a snap. Only that launch may
use its profile. A requested `SHOT` outside the temporary directories survives
cleanup.

On completion, timeout, an exception or a single SIGINT or SIGTERM while waiting
for the browser or cleaning up, stop the browser process group, reap the launcher and remove the
directories created by this run. Allow at most 20 seconds for graceful termination
before forcing the remaining group to stop. A launcher that already exited does
not imply that its children stopped. A group that already exited needs no signal.

An interruption during teardown takes effect after cleanup. It ends the run
with a nonzero status before another launch.
If cleanup fails after bounded retries, report the affected path or process and
exit unsuccessfully. Preserve the cause of an earlier failure. Never sweep other
temporary directories, personal browser profiles or another run's processes.
SIGKILL of the runner and machine crashes are outside this guarantee.
