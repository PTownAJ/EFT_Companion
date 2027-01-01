# Tarkov tracker

A fan-made companion app for Escape from Tarkov. It runs in the browser and can be installed like a normal app (Chrome or Edge: **Install app** button, or the install icon in the address bar). It works offline after the first visit and updates itself whenever this repository changes.

**Not affiliated with or endorsed by Battlestate Games.**

## What it does

- **Needed items**: one list of what to keep for open tasks, hideout upgrades and your own story steps, with counters.
- **Tasks**: every trader task, what unlocks it, and your loyalty level with each trader to hide what you can't take yet. Ticking a task ticks everything before it. What each task needs first is checked against tarkov.dev every few hours, with a separate list for PvP, PvE and Seasonal.
- **Hideout**: station levels and what the next level needs.
- **Raid planner**: available tasks on a map, plus what to bring. Pins show where each task is done; click a task to go to its pin, and a pin for what to do there, with the guide text and photos from the community wiki.
- **Story**: all 10 story chapters, step by step, with the choices that change them and what each one needs before it can start. Tour unlocks most traders, and a trader's tasks stay hidden until then. Below them is room for steps of your own.
- **Ammo**: every round graded against armor classes, with keep / use on scavs / sell advice.
- **Maps**: zoomable maps with filterable markers (extracts, spawns, bosses, locked doors, keys for your tasks, hidden stashes, loot containers by type, switches, hazards) and floor switching. The filter list can be folded away. Caches, extracts and transits open with a photo of the spot, and other loot with a picture of the container. Ground Zero and Ground Zero 21+ are one map, and so are The Lab and its dark version, with a note on what differs.
- **Stash scanner**: press **Scan a screenshot** in My stash and paste or choose a stash screenshot; the app recognises items by the name printed on each tile and by picture, and updates your counts after you check them. Screenshots never leave your device.
- **My stash**: everything you've scanned or counted, with keep, use or sell suggestions based on your open tasks, hideout and story steps. Sell prices load live from tarkov.dev.

The navigation is on the left and can be hidden with the menu button. Wide windows show more side by side; phones keep a single column, with each map above its filters or tasks.

PvP, PvE and Seasonal each keep their own progress, item counts and stash scans. Switch between them at the top of the page.

Progress is saved on each person's own device. **Back up / move** copies it to another browser or PC. **Reset…** clears the parts you tick (stash, tasks, hideout, story steps, level, scanner teaching, filters) for one character or all of them, and keeps the last three resets so you can put them back.

## How the repository is laid out

| Path | What it is |
|---|---|
| `public/` | The website itself. Everything here is served as-is. |
| `public/index.html` | The app. |
| `public/data.json` | Game data (tasks, hideout, items, ammo, maps), built from tarkov.dev. |
| `public/story.json` | Story chapters, what unlocks each trader, task requirements tarkov.dev is missing (`needs`, used only until it has them), and tasks tarkov.dev doesn't have (To the Light, The Guiding Hand and the seasonal ones), written from the wiki. Edit it by hand. Keep the `id`s, because saved progress uses them. |
| `public/fingerprints.json` | Numbers the stash scanner compares screenshots against (no pictures). |
| `public/photos.json` | Which wiki photo shows which cache, extract or transit (names only, no pictures). |
| `public/teaching.json` | Shared scanner teaching: corrections everyone gets. |
| `public/sw.js`, `manifest.webmanifest`, `icons/` | Offline support and installing. |
| `scripts/` | PowerShell scripts that rebuild the data (Windows). |
| `teaching-inbox/` | Drop teaching files people send you here before merging (not committed). |
| `wrangler.jsonc` | Cloudflare Workers settings. |

## Hosting on Cloudflare Workers

The site is static files, so no build step is needed. In the Cloudflare dashboard: **Workers & Pages → Create → Import a repository**, pick this repository, leave the build command empty and use `npx wrangler deploy` as the deploy command. Every push to the main branch then redeploys the site, and installed copies pick up the change the next time they open.

## Keeping it up to date

Task requirements update by themselves. New tasks, items and maps need a rebuild after a game patch (PowerShell, from the `scripts` folder; `build-data.ps1` also runs in PowerShell 7 on Mac and Linux):

```powershell
.\build-data.ps1
.\build-fingerprints.ps1
```

If the patch moved caches or extracts, also run `python scripts/build-photos.py` (needs Python with numpy and scipy).

Then commit the changed files in `public/`. The fingerprint script downloads each item picture once into a temporary cache on your PC and keeps only numbers; no pictures are added to the repository.

## Shared scanner teaching

When the scanner gets an item wrong, correcting it (**Wrong item?**, or clicking an item it missed) teaches it. That teaching is saved on the device that made it. To share it with everyone:

1. In the app, **My stash → Scan a screenshot → Export my teaching** (shown once a screenshot is open) saves a `tarkov-teaching-….json` file.
2. Put the file in `teaching-inbox/` (yours, or ones other people send you).
3. Run `scripts\merge-teaching.ps1`. It checks each example, skips duplicates and anything invalid, and adds the rest to `public/teaching.json`.
4. Commit `public/teaching.json`. Everyone's app gets it on next open.

## Optional: a single offline file

`scripts\build-offline.ps1` writes `offline\Tarkov tracker.html` with all the data built in, for sharing as one file without the website.

## Credits

- Game data, item pictures and map images come from the community project [tarkov.dev](https://tarkov.dev) and are loaded from their servers while the app runs; none of their images are stored here. Map images are by the authors credited under each map in the app.
- Quest guide text and photos in the map pop-ups (quests, caches, loot, extracts) are loaded from the [Escape from Tarkov Wiki](https://escapefromtarkov.fandom.com) when you open a pin, under [CC BY-NC-SA](https://www.fandom.com/licensing). None of it is stored here.
- Maps use [Leaflet](https://leafletjs.com).
- Ammo grades are this app's own rule of thumb from each round's stats.
- Map and item-type icons and the app icon are original to this project.
