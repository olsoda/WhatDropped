# What Dropped (Raid Loot Tracker)

A small window for raids that hand out loot at the end. It remembers everything that dropped, shows what your class can use, and lets you rank what you want to roll on. It only tracks loot. Rolling and awarding stay with whatever your raid uses, such as Gargul.

For World of Warcraft: Forever (1.60).

## Using it

The window appears when something drops.

- **Right-click** an item to add it to your list, reorder, hide it, or (master looter) remove something that isn't raid loot. Your list is ranked and private.
- **"Share that I'm interested"** in the same menu shows other people with the addon that you may roll on it, and puts it on your list. It syncs silently (no chat or whispers) and isn't binding. A person icon shows how many people are interested (gold if you're one). Hover to see who.
- **Sort** at the bottom of the window: by what you can use, by boss (latest kill first), or newest first.
- **Hover** for the item tooltip, the boss it came from, who holds it and its trade timer. Hold Shift to compare.
- **Shift-click** to link an item, **Ctrl-click** to try it on.
- The **gear** menu has the quality filter (rare and better by default), window lock and other options.

| Command | |
| --- | --- |
| `/wd` | Show or hide the window |
| `/wd test` | Try it with made-up loot |
| `/wd scan` | Master looter: add tradeable items already in your bags |
| `/wd post` | Post the list to group chat |
| `/wd new` | Start a new list |
| `/wd reset` | Move the window back to its default place |

## Who needs it

If the **master looter** has What Dropped, everyone else with it sees an exact list: duplicates, trade timers, and who each item was traded to.

If they don't, What Dropped still works alone. It uses the corpses you open, loot messages, and items the master looter links in raid chat. It may miss drops or duplicates, and can't tell when an item is traded away.

"You can use" means your class can equip or learn it. It ignores level and doesn't mean it's an upgrade.

## Development

`lua tests/run.lua` (Lua 5.1) runs several copies of the addon against a fake game client. `python3 tools/make_art.py` (needs Pillow) redraws the textures in `Art/`.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
