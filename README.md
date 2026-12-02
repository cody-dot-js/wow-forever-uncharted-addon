# Uncharted

A World of Warcraft add-on for the **WoW Forever** client. It shows each area of a zone that you have not discovered, on the world map.

![The world map of The Hinterlands with a dotted outline around each of three undiscovered areas](docs/outlines.png)

*The Hinterlands with three areas left to discover. Each one has a dotted outline in its own colour.*

![The same map with the cursor on one area: the area is filled, and a tooltip shows its name and distance](docs/hover.png)

*Hover an area to fill it and to see its name, its distance, and the waypoint hint.*

![A TomTom waypoint in the middle of an area, with the TomTom tooltip and the area tooltip](docs/waypoint.png)

*Shift + right-click an area to set a TomTom waypoint in its middle. Do it again to remove it. (The screenshot is from a version that used a plain right-click.)*

## What it does

- **Dotted outlines.** Each undiscovered area has a dotted outline in its own colour. Areas that touch have colours that are far apart.
- **Hover.** The area below the cursor fills with its map art and gets a solid outline. The other outlines go faint.
- **Tooltip.** The area name and the approximate distance from you to its edge, in yards. With the [Bracket](https://github.com/cody-dot-js/wow-forever-bracket-addon) add-on, also the level of the area. Bracket is optional.
- **Shift + right-click.** Sets a [TomTom](https://www.curseforge.com/wow/addons/tomtom) waypoint at the middle of the area. A second one removes it. TomTom is optional.
- **Does not compete with the map.** A quest pin or another marker under the cursor wins: the add-on shows no fill and no tooltip. A right-click without Shift zooms the map out, as usual.
- **Counter.** The top left of the map shows `9 / 14 areas discovered (64%)`. The map of a continent, or of the world, shows the total of its zones. Hover a zone there to see its numbers below its name: `5 / 9 areas discovered (55%)`.
- **Discovery message.** Chat shows `Seradane discovered. 4 left in The Hinterlands.` The waypoint for that area goes away.
- **Toggle.** `/uncharted` hides or shows the outlines.

## Install

The add-on folder must have the name `Uncharted`.

### With the script (macOS, Linux)

```sh
curl -fsSL https://raw.githubusercontent.com/cody-dot-js/wow-forever-uncharted-addon/main/install.sh | sh
```

If the game is not in `/Applications/World of Warcraft`, clone the repository and give the path:

```sh
./install.sh "/path/to/World of Warcraft"
```

Run the script again to update.

### With git

macOS:

```sh
git clone https://github.com/cody-dot-js/wow-forever-uncharted-addon.git \
  "/Applications/World of Warcraft/_forever_/Interface/AddOns/Uncharted"
```

Windows (PowerShell):

```powershell
git clone https://github.com/cody-dot-js/wow-forever-uncharted-addon.git `
  "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\Uncharted"
```

To update, run `git pull` in that folder.

### By hand

1. On GitHub, select **Code**, then **Download ZIP**.
2. Extract the ZIP.
3. Rename the folder from `wow-forever-uncharted-addon-main` to `Uncharted`.
4. Move it into `World of Warcraft/_forever_/Interface/AddOns/`.

### Then

1. Start the game, or type `/reload`.
2. In the add-on list, enable **Uncharted**.
3. Open the world map in a zone.

Coding agents: see [AGENTS.md](AGENTS.md).

## Limits

- **The outlines are approximate.** They come from the map art. The game does not give the true border that triggers a discovery. If you are inside an outline and the area is not discovered, go farther in.
- **Zones.** 45 zones have areas. Cities and battlegrounds have none. Eight areas without map art are not included.
- **Client.** The data is for build 1.60.1.71139. After a patch that changes the maps, build the data again.

## How it works

The game reports only the areas a character has discovered (`C_MapExplorationInfo.GetExploredMapTextures`). `Data.lua` has all areas of each zone. An area that the game does not report is undiscovered.

| File | Purpose |
| --- | --- |
| `Uncharted.toc` | The add-on manifest. |
| `Core.lua` | The pure core: geometry, colours, discovery logic, text. It does not touch the game API. |
| `Uncharted.lua` | The edges: reads the game API, owns the frames, draws. |
| `Data.lua` | Generated. The outline, centre, colour, and map art of each area. |
| `dot.tga` | Generated. The texture of one dot. |
| `tools/build_data.py` | Builds `Data.lua` and `dot.tga`. |
| `tools/package.sh` | Builds and validates the release zip. |
| `tests/` | The tests. Not part of the release zip. |

The cost at run time is small. The add-on does no work while the map is closed. It draws the outlines one time when the map changes. While the map is open, it does one point-in-polygon check for each undiscovered area for each frame. On a continent map, it asks the game one time for each frame which zone is under the cursor.

## Validation

The add-on checks its inputs where they enter:

- **Game API.** A result from the game that does not have the expected shape is ignored. An error from the game API does not stop the add-on.
- **Game version.** If the game reports discovered areas that the data does not have, the data is for a different game version. The map then shows a warning, and no wrong outlines.
- **Saved variables.** A saved setting with a wrong shape is replaced with the default.

## Tests

```sh
luajit tests/run.lua
```

This needs [LuaJIT](https://luajit.org/) or Lua 5.1. There are three test files:

| File | What it proves |
| --- | --- |
| `tests/core_test.lua` | The pure functions give correct results, with edge cases. |
| `tests/data_test.lua` | Each of the 572 areas in `Data.lua` is valid: unique identity, an outline on the map, a waypoint inside its outline and in no other area, one texture for each tile. |
| `tests/addon_test.lua` | The full add-on runs on a fake game API (`tests/fake_game.lua`). It checks what a player sees: the counter, the dots, the tooltip, the waypoint, the chat line. |

The fake game API uses strict globals: a read or a write of an undefined global is an error. This catches a wrong API name and a leaked local on each path the tests run.

The tests cannot prove that the real game draws correctly. A check in the game is still necessary after a change to the drawing.

CI runs the tests and builds the release zip for each push.

## Release

```sh
tools/package.sh
```

This writes `dist/Uncharted-<version>.zip` from the last commit. The zip has one folder, `Uncharted`, with only the files the game needs: no tests, no tools, no docs. The script fails if the zip has an unexpected file, or if a file from `Uncharted.toc` is missing.

To publish a release, set `## Version:` in `Uncharted.toc`, commit, and push a tag `v<version>`. The release workflow runs the tests, builds the zip, and attaches it to a GitHub release.

## Build the data again

```sh
pip install pillow numpy scipy
python tools/build_data.py --preview 1425
luajit tests/run.lua
```

The tool downloads the client tables and the map art from [wago.tools](https://wago.tools) into `tools/.cache/`. For each zone, it gives each map pixel to the area with the most opaque art there, traces each region, and makes the outline simpler. `--preview` writes a picture of one zone. Run the tests after each build: `tests/data_test.lua` validates the result.

## Design rules

- **Pure core, effects at the edges.** Logic is in `Core.lua` as functions of their arguments. `Uncharted.lua` calls them.
- **Validate at the boundary.** Data from the game, from disk, and from the build tool is checked one time, where it enters.
- **Derive, do not sync.** The add-on stores no list of discovered areas. It asks the game each time.
- **Keep the hot path lean.** No work while the map is closed. One redraw for each map change.
- **Write less code.** No libraries, no options panel, one slash command.
- **Prove it works.** Tests check what a player sees, and each test can fail.

## Legal

The code has the MIT license. World of Warcraft and its map data are the property of Blizzard Entertainment. This add-on is not affiliated with Blizzard Entertainment.
