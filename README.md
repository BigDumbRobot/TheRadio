# The Radio

By lilBubby, for Project Zomboid Build 42.20+. An independent add-on for **Last Hope Radio** by Guchdorg, not an official
part of it. The station on 100.4 FM plays the songs of your True Music packs, and other mods can add songs and whole DJs.

It holds no music and no recordings. You need:

- Last Hope Radio (Workshop 3857731663)
- True Music Radio (Workshop 3631572046)
- at least one True Music song pack

## What it does

- Plays every song of the installed True Music packs, albums included. Last Hope Radio's AI songs, its sung jingles and
  the intros that name those songs stay off the air. Its DJs, their stories and their schedule are unchanged.
- Makes the DJs louder next to the music (sandbox option "DJ volume", on The Radio's page).
- Now and then a DJ gives a shout-out to lilBubby.
- Is light: radios are found through the game's own list of loaded devices, only on the player's floor and within
  hearing. A song's length is read from its .ogg once and kept in `TheRadio_songs.txt` in the mod's `mod_storage` folder.

## Add songs

```lua
if getActivatedMods():contains("\\TheRadio") then
    require "TheRadio/API"
    TheRadioMusic.add("MySongSound")            -- the name of a sound in your sound script
    TheRadioMusic.add({ sound = "MyOther", title = "Blue Road", artist = "The Band", tod = "night" })
end
```

More: `addMany`, `addSource`, `remove` and every field, in
[API.lua](Contents/mods/TheRadio/42/media/lua/shared/TheRadio/API.lua).

## Add your own DJ

A DJ has a name, a location, hours, a personality (how much they talk, the music they like), lines for any mood, weather or day,
reactions to events such as the power going out, and a story told one part a day. Recordings are optional.

```lua
TheRadioDJ.add({
    id = "roxy", name = "Roxy Vance", location = "the Rusty Rifle in Muldraugh",
    hours = { 21, 1 },
    personality = { talk = 0.7, favorites = { "johnny cash" } },
    lines = { signon = { "Evening, Knox. {name}, live from {location}." }, banter = { "Eleven stools and no customers." } },
    story = { "There's a man on the motel roof. He waved.", "He held up a sign. It says, do you have salt." },
})
```

Start from [examples/ExampleDJ.lua](examples/ExampleDJ.lua). Every field is explained in
[DJs.lua](Contents/mods/TheRadio/42/media/lua/shared/TheRadio/DJs.lua). Put the file in your mod's `media/lua/shared`
folder, so the server and all players have it.

## How it fits into Last Hope Radio

- [Station.lua](Contents/mods/TheRadio/42/media/lua/server/TheRadio/Station.lua) wraps three of Last Hope Radio's global
  functions: `SRS_Scheduler.new` (swaps the AI songs for the packs' songs), `SRS_Scheduler:next` (real song lengths,
  shout-outs, added DJs) and `SRS_Station.snapshot` (song titles). Nothing else of the station changes.
- The one file it replaces is the player, `client/LastHopeRadio/SRS_Player.lua`: Last Hope Radio's own searches the 625 map
  squares around the player, 125 every tick, and plays songs in 30-second pieces. When Last Hope Radio updates that file, compare and carry the changes over.
- Offline test: `bash dev/tests/run.sh [Last Hope Radio mod folder]` (needs lua and ffmpeg).
- Preview and poster: `bash dev/preview/make.sh` (needs Blender and the Zomboid Workshop Manager source).

Tested on 42.23.0 before the move to hooks: single player (songs, voices, subtitles, radios in hand, on the ground and in
cars, added songs and DJs) and a dedicated server without players. The hook version passes the offline test, in plain Lua
and in the game's own Lua engine; it has not been run in the game yet, and nobody has listened with players on a server.

## License

MIT, see [LICENSE](LICENSE). Milo Pratt, Hal Whitaker, the station and all recordings are Guchdorg's.
