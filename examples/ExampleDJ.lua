-- An example DJ. Copy it to your mod's media/lua/shared folder, rename it and make it yours.
-- Every field is explained in LastHopeRadioTrueMusic/DJs.lua.
if getActivatedMods():contains("\\LastHopeRadioTrueMusic") then
    require "LastHopeRadioTrueMusic/DJs"

    LastHopeDJ.add({
        id = "roxy",
        name = "Roxy Vance",
        location = "the Rusty Rifle in Muldraugh",
        hours = { 21, 1 },
        days = { min = 4 },
        personality = { talk = 0.7, favorites = { "outlaw", "highway", "johnny cash" } },
        lines = {
            handover = { "Roxy's on next. She runs a wire from {location}. Don't ask her about the wire." },
            signon = { "Evening, Knox. {name}, live from {location}. Bar's closed. Radio's open.",
                       "It's dark out, so it's my turn. This is {name}." },
            signoff = { "Last call was an hour ago. Goodnight.", "I'm out of candle. Milo, it's all yours." },
            intro = { "This one's for whoever keeps ringing my doorbell.", "Turn it down a little. They've got ears." },
            banter = {
                "I've got eleven stools and no customers. Pick any one you like.",
                { "Somebody left a tab open in here. Forty dollars.", "I think about them more than I should." },
                { text = "Rain on a tin roof. Best sound system I ever had.", weather = { "rain", "storm" } },
                { text = "Power's still on in here. I don't know who to thank.", power = "on" },
            },
            lore = {
                { text = { "The army came in here the week before. Boys, really.", "They tipped like they knew." }, once = true },
                { text = "The bridges are gone. A trucker told me, before he stopped telling me things.", days = { min = 7 }, once = true },
            },
        },
        story = {
            { "There's a man across the road, up on the motel roof.", "He waved. I waved. That's the news." },
            "The man on the roof held up a sign. It says, do you have salt.",
            { "I threw him some salt. I've got a good arm.", "He threw back a can of peaches." },
            "New sign. It says, I used to listen to you. I only started this week, so that was nice of him.",
            { "He's gone today. The ladder's down, so I think he left on purpose.", "There's a can of peaches on my step." },
        },
        events = { power_off = { "There go the lights. Good thing I sell candles. Sold candles." } },
    })
end
