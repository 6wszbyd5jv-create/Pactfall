# Pactfall (working title)

A 2–4 player Roblox strategy game: secret simultaneous orders, open and private
negotiation, one unit per province, and support decides every fight.

Design doc: https://claude.ai/artifact/7dMEfmA6fJVc1w2DxAWf41

## Layout

```
default.project.json          Rojo project
src/shared/Core/Map.luau       The Emberreach map (pure data + builder)
src/shared/Core/Adjudicator.luau  Order resolution (hold/move/support/ferry)
src/shared/Core/Phases.luau    Retreats, stronghold ownership, builds/disbands, victory
src/shared/Core/Blitz.luau     Blitz rules: timed rounds, hidden builds, random retreats, peace switch
src/shared/Core/Narrate.luau   Turns a round's results into captioned playback scenes
src/shared/Core/OrderBuilder.luau  Drag- and click-to-order, builds and disbands (tested)
src/shared/Maps/               Playable maps (Europe1900 is the default) + Registry
src/client/BoardView.luau      3D board: province shapes, units, order arrows, move animations
src/client/Hud.luau, Ui.luau   Screen layout and shared styling
src/server/GameService.server.luau  Seats, phase loop, timers, remotes
src/server/Negotiation.luau    Council + private parley TextChannels
src/client/BoardController.client.luau   Camera, input, HUD; sends orders as you make them
src/client/NegotiationController.client.luau  Pick who you're talking to (outside the war room)
src/shared/WarRoom/Layout.luau  War room geometry: hall, conference table, rooms, doors (pure, tested)
src/shared/WarRoom/Rooms.luau   Room rules: membership, doors, moderator, kicks, knocks (pure, tested)
src/shared/WarRoom/Pacts.luau   One-tap pact cards (pure, tested)
src/server/WarRoomBuilder.luau  Builds the hall, table and rooms from parts at server start
src/server/WarRoom.server.luau  Room membership from position, doors, kicks, sealed text and voice
src/server/Pacts.server.luau    Pact card remotes
src/client/WarRoomController.client.luau  Map table prompt, room card, notices, clocks, chat target
src/client/PactController.client.luau     Pacts button, offers with Accept/Decline
src/client/Miniature.luau      The live miniature of the board on the conference table
tests/warroom.luau             War room and pact tests
tests/run.luau                 Adjudicator, rules, order-entry and map tests
tools/mapgen/europe.py         Generates the Europe 1900 map from Natural Earth outlines
tools/import_map.py            Converts a community .map (DPjudge format) file into a map module
```

## How to play (in Studio)

Open `Pactfall.rbxlx` (or `rojo serve`) and press Play. In Studio a match starts with one
player; empty seats hold their units.

- **Drag** one of your units onto a province: onto itself to hold, onto an empty or enemy
  province to move or attack, where another of your units is attacking to support it, onto
  your own unit to support its hold, or onto a far coast to ferry across your own fleets.
  If another player could also enter, a sheet asks: attack, or support one of them.
- Or **click** a unit, then a province. With a unit selected, **S** supports, **F** ferries
  (fleet at sea), **H** holds, **Esc** cancels. Click an order in the side panel to clear it.
- **Builds**: when you own more strongholds than units, press Place army / Place fleet and
  click a highlighted home stronghold. Builds are hidden and hold for the round.
  **Disbands** work the same way with Pick units to disband.
- **Retreats**: pick a highlighted province or a button in the panel within 20 seconds.
- **Ready** ends your round (5 s countdown once everyone is ready). **War/Peace** is your
  secret switch.
- After each round every player's arrows are revealed, then units move scene by scene with a
  caption and strength chip. **Only my battles**, **2x speed**, **Skip**, or **Replay** from the panel.
- On touch, the drop point floats above your finger and snaps to the nearest legal province.

Pan with WASD or right-drag, zoom with the mouse wheel. The Output window shows `[Pactfall]` debug lines.

## The war room (on by default)

The Workspace attribute `WarRoom` (set in `default.project.json`) turns avatars on and puts
the match in a council hall. Set it to false for the plain board.

- The hall is a normal-sized room (built far from the board, at x = 1500) with a conference
  table in the middle. A live miniature of the board sits on the table. Press **E** (Use the
  map) at the table: the camera zooms onto the miniature and cuts to the full board.
  **Leave table** or **Q** zooms back out. Playback takes over everyone's camera at the end of
  a round.
- Four meeting rooms open off the walls, each about 2 seconds' walk from the table. Entering
  puts your flag over the door. Inside, voice and text reach only the people in that room;
  in the hall they reach everyone in the hall. The chat bar always types into the channel
  for where you stand.
- The first person in moderates the room (the role passes to whoever has been inside longest,
  and resets when it empties). Anyone inside can shut the door with the lever; a red
  IN SESSION lamp lights outside. The moderator can kick: the kicked player is put outside
  and can't re-enter for 30 seconds. Outside, **Knock** pings everyone inside and the
  moderator can let you in, even past a shut door or a kick block.
- The server decides who is in a room from each player's position several times a second.
  Anyone found inside a room they weren't let into is put back outside; spectators can't
  enter rooms.
- **Pacts** (bottom left): pick a power and a template (peace, support me into X, let's both
  attack X, bounce in X, stay out of X, ally against a power). The other player gets Accept or
  Decline. Nothing is typed, so it works for players who can't chat. Unanswered cards lapse
  at the next round. Pacts don't bind orders.
- Voice routing needs `VoiceChatService.UseAudioApi = Enabled` (set in the project) and
  voice enabled for the place and the players.
- In gunboat games (Workspace attribute `Press` false) room text and voice stay off while a
  game runs; the rooms still work as places to stand.
- Tests for room rules, layout and pact cards: `luau tests/warroom.luau`.

## Blitz mode (default)

Set the Workspace attribute `Mode` to `classic` for Spring/Autumn turns instead.

- 10 rounds, each a year: talks and orders share one 5-minute round. When every surviving
  player is ready, a 5-second countdown ends it early; changing orders clears your ready.
- Builds and disbands are hidden orders inside the round. Builds land first, on owned home
  strongholds that were empty when the round started (any owned one with `buildAnywhere`).
  A new unit holds that round; others may support it, and a supported attack can dislodge it.
  Missed builds become armies in free homes; missed disbands remove the units farthest from home.
- Ferries run along any chain of your own fleets. No split coasts.
- Dislodged units get 20 seconds to pick a retreat, then the server picks one at random.
- Strongholds change hands after every round.
- Each player has a hidden peace/war switch (`SetPeace` remote). The game ends when more than
  half of the surviving players are on peace, when one player is left, or after round 10.
  Most strongholds wins; ties share the win.
- Every resolution carries `explain`: each contested province with attackers, defender,
  strengths and the supports that counted, every support's status (counted, cut, dislodged,
  void, unused) with who cut it, and whether each ferry route held. Playback narrates from it.

## Maps

- `Europe1900`: an original layout of 81 land and 26 sea provinces over real geography, 7 powers,
  37 strongholds (19 to win). Rebuild it with `tools/mapgen/europe.py`.
- To play a community map whose author allows reuse:
  `python tools/import_map.py variant.map src/shared/Maps/MyMap.luau`, then set the
  Workspace attribute `Map` to `MyMap`. Split coasts are merged into one province.

`src/shared/Core` has no `require`s and no Roblox APIs, so the rules run the same in
Studio and in the standalone `luau` CLI.

## Run the tests

Install the [Luau CLI](https://github.com/luau-lang/luau/releases), then from the repo root:

```
luau tests/run.luau
```

## Open in Studio

1. Install [Rokit](https://github.com/rojo-rbx/rokit), then `rokit install` (installs Rojo).
2. Install the Rojo Studio plugin (`rojo plugin install`).
3. `rojo serve`, open a new Baseplate in Studio, and connect from the Rojo plugin.
4. Use Test > Clients and Servers with 2+ players. Chat must be TextChatService (the default).

## Status

- Rules engine, blitz rules, order entry, narration and maps: tested outside Roblox (76 tests + importer round-trip).
- Client blitz controls (drag, builds, disbands, retreats, ready, peace, playback) type-check
  but are not yet confirmed in Studio.
- Server loop, chat channels and the 3D board: not yet confirmed in Studio.
- War room: room rules, layout and pacts tested outside Roblox (37 tests); the builder runs
  under Lune. Doors, voice routing and sealed chat need a multi-client Studio test.
