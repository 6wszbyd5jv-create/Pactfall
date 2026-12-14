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
src/shared/Core/OrderBuilder.luau  Click-to-order logic used by the client (tested)
src/shared/Maps/               Playable maps (Europe1900 is the default) + Registry
src/client/BoardView.luau      3D board: province shapes, units, order arrows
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
player; empty seats hold their units. Click one of your units, then:

- click a neighbouring province to **move** (click the unit itself to **hold**),
- press **S** (or the Support button), click the unit to support, then its destination
  (click that unit again to support it holding),
- for a fleet at sea press **F**, click the army, then where it is going.

Orders are sent as you make them. Press **Ready** to end the turn early. Pan with WASD or
right-drag, zoom with the mouse wheel. The Output window shows `[Pactfall]` debug lines.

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

- Rules engine, order entry and maps: tested outside Roblox (47 tests + importer round-trip).
- Server loop, chat channels and the 3D board: not yet confirmed in Studio.
