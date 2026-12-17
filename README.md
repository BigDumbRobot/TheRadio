# Last Hope Radio: True Music

A Project Zomboid (Build 42.20+) add-on for **Last Hope Radio** by Guchdorg. The station on 100.4 FM plays the songs of your
True Music packs, and its DJs follow the story of Knox County. Other mods can add songs and whole DJs.

It holds no music and no recordings. You need:

- Last Hope Radio (Workshop 3857731663)
- True Music Radio (Workshop 3631572046)
- at least one True Music song pack

## What it does

- Plays every song of the installed True Music packs, albums included. Last Hope Radio's AI songs no longer play.
- Makes the DJs louder next to the music (sandbox option "DJ volume").
- Adds 86 DJ lines: the game's own news day by day from July 9, running stories, and old commercials with Milo's comments.
  They show as subtitles until Last Hope Radio ships a recording with the same id; then the recording plays.

## Add songs

```lua
if getActivatedMods():contains("\\LastHopeRadioTrueMusic") then
    require "LastHopeRadioTrueMusic/API"
    LastHopeMusic.add("MySongSound")            -- the name of a sound in your sound script
    LastHopeMusic.add({ sound = "MyOther", title = "Blue Road", artist = "The Band", tod = "night" })
end
```

More: `addMany`, `addSource`, `remove` and every field, in
[API.lua](Contents/mods/LastHopeRadioTrueMusic/42/media/lua/shared/LastHopeRadioTrueMusic/API.lua).

## Add your own DJ

A DJ has a name, a location, hours, a personality (how much they talk, the music they like), lines for any mood, weather or day,
reactions to events such as the power going out, and a story told one part a day. Recordings are optional.

```lua
LastHopeDJ.add({
    id = "roxy", name = "Roxy Vance", location = "the Rusty Rifle in Muldraugh",
    hours = { 21, 1 },
    personality = { talk = 0.7, favorites = { "johnny cash" } },
    lines = { signon = { "Evening, Knox. {name}, live from {location}." }, banter = { "Eleven stools and no customers." } },
    story = { "There's a man on the motel roof. He waved.", "He held up a sign. It says, do you have salt." },
})
```

Start from [examples/ExampleDJ.lua](examples/ExampleDJ.lua). Every field is explained in
[DJs.lua](Contents/mods/LastHopeRadioTrueMusic/42/media/lua/shared/LastHopeRadioTrueMusic/DJs.lua). Put the file in your mod's
`media/lua/shared` folder, so the server and all players have it.

## For developers

- `42/media/lua/*/LastHopeRadio/*.lua` replace the files with the same path in Last Hope Radio. When that mod updates them,
  compare and carry the changes over.
- New lines: edit `dev/scripts/*.txt` (the format of Last Hope Radio's `content/dj`), then `python3 -I dev/build_scripts.py`.
- Offline test: `bash dev/tests/run.sh [Last Hope Radio mod folder]` (needs lua and ffmpeg).
- A song's length is read from its .ogg once and kept in `LastHopeRadio_songs.txt` in the mod's `mod_storage` folder.

Tested on 42.23.0: in single player (songs, voices, subtitles, radios in hand, on the ground and in cars, added songs and DJs), and
on a dedicated server without players. Not yet tested with players on a server.

## License

Code: MIT, see [LICENSE](LICENSE). The DJ lines (`dev/scripts`, `Scripts.lua`): CC BY-NC 4.0, like the Last Hope Radio scripts they
continue. Milo Pratt, Hal Whitaker, the station and all recordings are Guchdorg's. By lilBubby.
