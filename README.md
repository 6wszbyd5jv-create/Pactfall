# Pactfall (working title)

A 5-player (blitz) Roblox strategy game: secret simultaneous orders, open and private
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
src/shared/Core/Balance.luau   Balance card: per-power structure measured against the design targets
src/shared/Core/Bot.luau       No-chat bots with pacts and chosen enemies, and a headless game runner
src/shared/Core/OrderBuilder.luau  Drag- and click-to-order, builds and disbands, asking other powers' units (tested)
src/shared/Core/Requests.luau  Unit requests: ask another power's unit, promises kept/broken, the tally (tested)
src/shared/Core/Favors.luau    How bots deal in requests: trust, favors owed, answering, lying, asking (tested)
src/shared/Maps/               Playable maps (Europe1900 is the default) + Registry
src/client/BoardView.luau      3D board: province shapes, units, order arrows, move animations
src/client/Hud.luau, Ui.luau   Screen layout and shared styling
src/server/GameService.server.luau  Seats, phase loop, timers, remotes
src/server/Negotiation.luau    Council + private parley TextChannels
src/client/BoardController.client.luau   Camera, input, HUD; sends orders as you make them
src/client/NegotiationController.client.luau  Pick who you're talking to (outside the war room)
src/shared/WarRoom/Layout.luau  War room geometry: hall, conference table, rooms, doors (pure, tested)
src/shared/WarRoom/Rooms.luau   Room rules: membership, doors, moderator, kicks, knocks (pure, tested)
src/server/WarRoomBuilder.luau  Builds the hall, table and rooms from parts at server start
src/server/WarRoom.server.luau  Room membership from position, doors, kicks, sealed text and voice
src/server/RequestService.luau  Request remotes, bots answering and asking, judging promises
src/client/WarRoomController.client.luau  Map table prompt, room card, notices, clocks, chat target
src/client/RequestsUi.luau     Request chips (click to preview on the board, Yes/No), request arrows, tally card
src/client/Miniature.luau      The live miniature of the board on the conference table
tests/warroom.luau             War room tests
tests/requests.luau            Requests, promises, bot favors and drag-to-ask tests
tests/run.luau                 Adjudicator, rules, order-entry and map tests
src/shared/Launch/             Seats (people and bots), BotSeats, Matchmaker, Rating (pure, tested)
src/server/Launch/             Matchmaking (MemoryStore + teleports) and Leaderboards (DataStores)
tests/launch.luau              Seats, bots in live games, matchmaking, ratings, leaderboards
tests/sim/                     Runs the real GameService headless on a Roblox mock (sh tests/sim/run.sh)
tools/mapgen/fivefold.py       Generates the Fivefold blitz map (shapes and adjacency) from one seed list
tools/card.luau                Prints a map's balance card
tools/simulate.luau            Plays bot-only blitz games and prints per-power win rates
tools/withdraw.luau            What a dropped power looks like under a full bot, a caretaker and holds
tools/calibrate.luau           Bot results on a map next to human results on the classic board
tools/mapgen/europe.py         Generates the Europe 1900 map from Natural Earth outlines
tools/import_map.py            Converts a community .map (DPjudge format) file into a map module
```

## How to play (in Studio)

Open `Pactfall.rbxlx` (or `rojo serve`) and press Play. In Studio a match starts 3 seconds
after you arrive, and bots play every empty seat.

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

The look is a WW1-era cabinet room to match the hats and units: oak-panelled walls with
plaster above, plank floor, oxblood carpet, beamed ceiling, a brass chandelier, framed maps,
and oak doors with brass handles, knockers and levers.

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
  IN SESSION lamp lights outside.
- Each room has a **map panel** on the wall: one framed locator map per power. Anyone inside
  can click a power's map to invite its player, wherever they are ("Aurelia wants to speak
  with you in the North Room"); **Go there** on that notice moves them straight into the room. If that player is already inside, the moderator's click shows
  them out; they can walk back in while the door is open. **Show out** on the room card does
  the same. Outside, **Knock** pings everyone inside and the moderator can let you in past a
  shut door; an invited player's knock lets them straight in.
- The server decides who is in a room from each player's position several times a second.
  Anyone found inside a room they weren't let into is put back outside; spectators can't
  enter rooms.
- Deals are made by talking. The one deal the game tracks is a **unit request** (see below).
- Voice routing needs `VoiceChatService.UseAudioApi = Enabled` (set in the project) and
  voice enabled for the place and the players.
- In gunboat games (Workspace attribute `Press` false) room text and voice stay off while a
  game runs; the rooms still work as places to stand.
- Tests for room rules and layout: `luau tests/warroom.luau`.
- Silent (gunboat) games skip the war room: GameService turns the Workspace attribute
  `WarRoom` off and stops loading avatars, so the whole game happens on the map.
- Bot test of the real server script (`tests/sim/warroom_scenario.luau`, part of
  `sh tests/sim/run.sh`): bots walk in, shut the door, get refused, click the wall maps to
  show out and invite, knock and get let in, and it checks who can read and hear whom, including gunboat.

## Blitz mode (default)

Set the Workspace attribute `Mode` to `classic` for Spring/Autumn turns instead. Blitz plays the
Fivefold unless the Workspace attribute `Map` names another map; classic plays Europe1900.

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

## Launch: bots, queues, matchmaking, leaderboards

**Lobby.** Live public servers are lobbies; games run on servers reserved by matchmaking (and
on private servers friends own). Players land in a grand palace entrance hall: a marble
floor and columns, chandeliers, a big painted map of the Fivefold on the far wall (whole
countries only, no provinces), and along both walls a life-size soldier of each power in its
uniform and hat, with its banner and a plaque telling its story. Two doors flank the painting:
**TALK** (players talk: voice and chat) and **SILENT** (no talking, orders only). Walking into
a booth starts a 10-second countdown; everyone standing in the booth when it ends (or when it
fills up) searches together as one party, so friends always land in the same game. Walking
out of a searching booth takes you out of the search; the rest keep searching. The Play card
on screen queues you on your own. The Hall of Victors shows this week's top winners. After a
game, the results card offers a **Lobby** button (`ReturnToLobby`). To try the lobby in
Studio, set the Workspace attribute `ServerRole` to `lobby` (matchmaking itself only runs on
live servers, so in Studio the booths count down and then say so). Code: `Lobby.server`,
`Launch/LobbyBuilder` (the hall), `Launch/Painting` (the wall map, drawn from
`Maps/FivefoldPainting`, which `tools/mapgen/painting.py` generates from the map),
`Launch/Exhibits` (soldiers and plaques; story text in `shared/Lore`), `Launch/Booths`
(tested), `Launch/Role` (which kind of server this is).

Nobody waits. Every server runs game after game:

- **Lobby**: once someone is here, a 20-second countdown (3 s in Studio) starts the game; it
  starts at once if every seat is taken. People get random powers; **bots take every empty
  seat**. Bots are the pact-keeping bots from `Core/Bot`. They make pacts only with each other
  (a person can't see a bot's pact) and switch to peace when most surviving people are on peace.
- **Joining mid-game**: a newcomer takes over the bot with the most strongholds among the
  powers still alive, and the bot plays the rest of that round for them. With no bot seat
  left, they spectate and take the next seat that opens.
- **Leaving**: the power **withdraws from negotiations**. Everyone sees "Meridia has withdrawn
  from negotiations" (a card under the top bar and a chat line, `client/Envoys`), its chip
  shows 🏳, it has no avatar in the hall and takes no pacts, but its units still move. A
  **caretaker** bot plays it (`Launch/BotSeats`): it starts no wars, grabs free strongholds,
  guards and wins back its own homes, and fights back only against powers that attacked it,
  until they have left it alone for 2 rounds (`Bot.forgiveAfter`). A player it fights is told
  so, and told again when it stops. The seat is held for 2 minutes; coming back within that
  gives it back ("Meridia returns to the table"), after that it opens to newcomers (the
  caretaker keeps playing until someone sits down). Powers nobody played this game get full
  bots that play to win ("No envoy from ..."; chip 🔇). `luau tools/withdraw.luau -a Fivefold`
  compares a dropped power under a full bot, a caretaker and plain holds.
- **Idle players**: after 2 rounds with no orders a player goes on **autopilot** (a caretaker
  plays for them, and they no longer hold up the round's ready; only they see it). Any order or Ready takes them off.
  A single silent round just holds, as in the board game.
- **After the game**: results (places, rating changes) show for 30 s, then a new game starts
  with everyone still here on fresh powers.
- **Queues**: `press` (talking) or `gunboat` (no talking: no Council or parley channels, and the
  server's general chat only delivers between games). Public servers play the Workspace
  attribute `Queue` (default `press`). The Workspace attribute `Press` (true/false) tells the
  client and war room which kind of game it is.
- **Matchmaking across servers** (live servers only): `JoinQueue(queue?)` puts a player in a
  shared MemoryStore queue. One server at a time forms matches: a full match goes at once;
  otherwise, after 15 s, bots fill the empty seats. Parties are never split, and ratings must
  be close (the window widens while you wait). Players get teleported to a reserved server,
  which waits up to 30 s for everyone matched and then starts after 5 s. Without `queue`,
  players who can't use chat go to gunboat.
- **Leaderboards** (live servers only): every game counts toward a player's games played
  (the `GamesPlayed` player attribute is 0 in their first game, so the client can show tips).
  Wins and Elo rating (separate for press and gunboat; bots play at a fixed 1000) count only
  in **ranked** games, which need 2 or more people, so wins can't be farmed against bots.
  Boards: `Wins`, `WeeklyWins` (resets Mondays, UTC), `Rating_press`, `Rating_gunboat`.

Remotes for the client (in `ReplicatedStorage.Remotes`):

| Remote | Call | Returns |
|---|---|---|
| `JoinQueue` | `(queue?: "press" \| "gunboat")` | `{ ok, queue?, eta?, error? }` |
| `LeaveQueue` | `()` | `true` |
| `GetLeaderboard` | `(board, count?)` | `{ { rank, userId, name, score } }` |
| `GetProfile` | `()` | `{ games, wins, rating = { press, gunboat }, best }` or nil in Studio |

New state fields: `queue`, `press`, `gameNumber`, `seatInfo` (faction -> `{ userId?, bot, away,
autopilot, withdrawn, fighting? }`, `fighting` = powers a withdrawn power is fighting back), `results` (`{ places, changes, ranked, queue }` after a game) and, from
`GetState`, `inQueue`. Workspace attribute `Withdrawn`: comma-separated powers with no envoy
because their player left (for the hall). Player attributes: `CanChat`, `GamesPlayed`, `Wins`, `Rating`.

Before publishing: enable **Studio Access to API Services** for DataStores in Studio tests, and
set the place's **max players** to the map's seat count (5 for the Fivefold).

## Maps

- `Fivefold` (default in blitz): an original 5-power map of 56 provinces (43 land, 13 sea),
  26 strongholds, on one continent ringed by open ocean.
  - Geology, to explain the shapes: an old core craton in the east (Meridia, Zahrani) with
    a straight, faulted east coast; the Ember Sea is a pull-apart basin on that fault. The
    western terranes (Ostra, Eskdale, Westmarch) docked against the core later, and the one
    massif marks that suture: a packed range whose crest runs along the seam. The Norhaven isles rifted away from the west, leaving The
    Sound as a drowned rift. The southern coast is drowned river valleys (Ostra Bay, the
    Middle Sea), so it is deeply indented. The north and east coasts sit well in from the board edge.
  - The board is drawn 15% bigger than the generator's units (SCALE), so names, forts and
    tokens have room; the generator moves a name or fort off its default spot when it would
    spill over a border (labelAt / fortAt).
  - Borders come from a warped Voronoi diagram; coasts get an extra fractal field so they
    are rough like real ones. Every pair of provinces that touch shares a real border of
    at least 7 studs, and no two non-neighbours come within 4 studs (no corner points).
  - Open ocean links the outer seas: the Frost Sea runs down the east coast, and the
    Sunset Sea, Middle Sea and Ilvar Bay meet in the south; the Ember Sea opens into Ilvar Bay.
  - Every opening is a race: each neutral stronghold is reached first by two or more powers
    in the same number of moves (a test checks it), so players either talk or guess. The
    only exceptions are two backyards out of the way, Solenne (Aurelia) and Kirkby
    (Norhaven): taking one costs tempo away from the front.
    - Norhaven and Aurelia race for Eskdale; Norhaven and Volskaya for Ostra.
    - Aurelia and Volskaya race for Thornwick; Aurelia and Zahrani for Glenmouth.
    - Meridia and Volskaya race for Kesra and Eastmark; Meridia and Zahrani for Harim.
    - Ilvar is a three-way race: Meridia, Zahrani and Volskaya.
  - Norhaven, isles in the north-west: three homes that touch, three fleets, no armies.
  - Aurelia, a peninsula in the south-west joined to the continent by one neck (Brenmoor);
    two of its three units are fleets.
  - Volskaya, landlocked in the heart of the continent: armies only, borders everyone's sphere.
  - Meridia, the hinge: a long empire down the east with 4 homes and 4 units, ports on the
    Frost Sea and the Ember Sea.
  - Zahrani, the safe corner in the south-east behind the Ember Sea; two fleets and an army.
  Rebuild it with `python tools/mapgen/fivefold.py` (needs shapely 2.1+; `--preview out.png`
  draws it with matplotlib).

- `Europe1900`: an original layout of 81 land and 26 sea provinces over real geography, 7 powers,
  37 strongholds (19 to win). Rebuild it with `tools/mapgen/europe.py`.
- To play a community map whose author allows reuse:
  `python tools/import_map.py variant.map src/shared/Maps/MyMap.luau`, then set the
  Workspace attribute `Map` to `MyMap`. Split coasts are merged into one province.

`src/shared/Core` has no `require`s and no Roblox APIs, so the rules run the same in
Studio and in the standalone `luau` CLI.

## Check a map's balance

```
luau tools/card.luau -a Fivefold            # structure vs the design targets
luau tools/simulate.luau -a Fivefold 5000   # bot games: win, survival, strongholds per power
```

Both take a map name from `src/shared/Maps`, `Emberreach`, or a path from the repo root.
On the Fivefold, 5,000 bot games over 10 rounds (builds on any owned fort, three fresh seeds)
give Norhaven 19 to 21%, Aurelia 17%, Meridia 27 to 28%, Zahrani 18% and Volskaya 17 to 18%
(largest gap from the 20% average: about 40%; the hinge is strongest in short games; target 50% or less). It also prints wasted orders per power: failed
moves, moves blocked by the mover's own unit (0 since the build fix) and idle holds (a unit
holding with no enemy next to it). The island idles most, so the bots likely undersell Norhaven.
The card misses some design targets on purpose: an island and a peninsula have no strong
neighbours, and the safe corner sees one enemy unit.

`simulate.luau` also lists the least used regions: the share of games in which a unit starts
in, moves into, retreats to, is built in or is ferried through each one. Every region should
see play in at least 15% of games (a test checks the Fivefold). Outer oceans and homeland
back-country see the least: The Deep and the Cold Sea about 20%.

### How far to trust the bots

The bots don't talk, but they keep pacts (no attacks on a partner, shared neutrals, they see
and support each other's attacks), fight one chosen enemy at a time, pick a new one when
nothing is left in reach, break pacts now and then, and gang up on a runaway leader. Their
settings were calibrated on the classic board against human games: with no-press human
games as the target (France 22% of wins, Turkey and Germany 17%, Italy 9%), the bots land
within about 2 to 4 points per power on blitz timing (3,000 games: AUS 13, ENG 8, FRA 23,
GER 14, ITA 12, RUS 13, TUR 18). The older greedy bots, which fought everyone at once,
gave France and Turkey 27% and 29% and missed by up to 12 points.

```
luau tools/calibrate.luau -a path/to/Classic 3000 blitz     # or: classic, for spring+autumn moves
```

The classic board isn't in the repo; convert a `.map` file you have with the importer. Remaining
known gaps: on classic timing the bots overrate Italy (about 21% against 9 to 11% for humans)
and underrate Germany (about 8% against 13 to 17%). Human games with negotiation are less
lopsided than no-press ones (largest gap about 30% against 56%), so treat bot balance as an
upper bound on how uneven the map is and confirm it with playtests.

## Run the tests

Install the [Luau CLI](https://github.com/luau-lang/luau/releases), then from the repo root:

```
luau tests/run.luau
luau tests/launch.luau
sh tests/sim/run.sh            # needs python3; runs the real server loop on a virtual clock
```

## Open in Studio

1. Install [Rokit](https://github.com/rojo-rbx/rokit), then `rokit install` (installs Rojo).
2. Install the Rojo Studio plugin (`rojo plugin install`).
3. `rojo serve`, open a new Baseplate in Studio, and connect from the Rojo plugin.
4. Use Test > Clients and Servers with 2+ players. Chat must be TextChatService (the default).

## Unit requests

Drag another power's unit as if it were yours: instead of moving it, that asks its owner for
the move. Same drop rules as your own units; drop it where one of your units is attacking and
you ask for support. No ferries.

- Your request shows as a grey, see-through arrow with a **?** over the unit. A Yes turns it
  solid with a 🤝; a No makes it disappear; no answer keeps it grey until the round ends. Tap
  the unit to take the request back.
- Requests you receive are small chips at the top right ("Meridia asks"), with no sound and no
  camera jump. Click one to look: the camera goes there and the board shows what they want;
  then Yes or No. Yes fills in that order for your unit. Order the unit differently and the
  promise stays on the board as a grey ghost with a **!**, and READY reminds you.
- After the round each accepted request is judged on orders, not results: kept or broken.
  Denied and unanswered requests count for nothing. A broken promise gets a replay scene shown
  only to the two powers. A power whose player wasn't really playing (a bot stood in) has its
  promises voided.
- Click a power's flag on the scoreboard for your private tally with it (kept, broken, who owes
  whom). The end screen names who kept and who broke the most promises.
- Bots (`Core/Favors`): trust per player (starts 0.5, +0.1 per promise kept to it, -0.3 per
  promise broken, drifts back), plus favors owed from the tally. Free asks get a Yes; costly
  ones need trust or favors; outrageous ones (attack itself or its ally, leave its stronghold
  open to you, help the leader) always get a No. A bot that dislikes you may say a false Yes.
  An honest Yes is pinned into its orders. Bots ask people for support at most once per person
  per round, and stop asking people who keep saying No. Bots never send requests to each
  other, so the bot balance simulations are unchanged.

## Status

- Rules engine, blitz rules, order entry, narration and maps: tested outside Roblox (76 tests + importer round-trip).
- Client blitz controls (drag, builds, disbands, retreats, ready, peace, playback) type-check
  but are not yet confirmed in Studio.
- Server loop, chat channels and the 3D board: not yet confirmed in Studio.
- War room: room rules and layout tested outside Roblox; the builder runs
  under Lune; the server script passes a 57-check bot scenario on the Roblox mock. Real
  voice and the chat UI still need a multi-client Studio test.
