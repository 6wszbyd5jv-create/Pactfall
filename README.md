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
src/client/NegotiationController.client.luau  Pick who you're talking to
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
