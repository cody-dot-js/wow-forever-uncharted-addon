# Uncharted

A World of Warcraft add-on for the **WoW Forever** client. It shows each area of a zone that you have not discovered, on the world map.

![Dotted outlines of the areas of The Hinterlands](docs/hinterlands.png)

*A render of the outline data for The Hinterlands. In the game, the outlines are on the world map.*

## What it does

- **Dotted outlines.** Each undiscovered area has a dotted outline in its own colour. Areas that touch have colours that are far apart.
- **Hover.** The area below the cursor fills with its map art and gets a solid outline. The other outlines go faint.
- **Tooltip.** The area name and the approximate distance from you to its edge, in yards.
- **Right-click.** Sets a [TomTom](https://www.curseforge.com/wow/addons/tomtom) waypoint at the middle of the area. A second right-click removes it. TomTom is optional.
- **Counter.** The bottom left of the map shows `9 / 14 areas discovered`.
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
| `Uncharted.lua` | All run-time code: geometry, drawing, hover, waypoints, messages. |
| `Data.lua` | Generated. The outline, centre, colour, and map art of each area. |
| `dot.tga` | Generated. The texture of one dot. |
| `tools/build_data.py` | Builds `Data.lua` and `dot.tga`. |
| `tests/geometry_test.lua` | Tests for the geometry functions and the data. |

The cost at run time is small. The add-on does no work while the map is closed. It draws the outlines one time when the map changes. While the map is open, it does one point-in-polygon check for each undiscovered area for each frame.

## Development

Run the tests (needs [LuaJIT](https://luajit.org/) or Lua 5.1):

```sh
luajit tests/geometry_test.lua
```

Build the data again:

```sh
pip install pillow numpy scipy
python tools/build_data.py --preview 1425
```

The tool downloads the client tables and the map art from [wago.tools](https://wago.tools) into `tools/.cache/`. For each zone, it gives each map pixel to the area with the most opaque art there, traces each region, and makes the outline simpler. `--preview` writes a picture of one zone.

## Legal

The code has the MIT license. World of Warcraft and its map data are the property of Blizzard Entertainment. This add-on is not affiliated with Blizzard Entertainment.
