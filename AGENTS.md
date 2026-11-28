# Agent guide

Uncharted is a World of Warcraft add-on for the WoW Forever client (`_forever_`, interface 16001). [README.md](README.md) describes the features and the files.

## Install it for a user

1. Find the game folder. Defaults:
   - macOS: `/Applications/World of Warcraft`
   - Windows: `C:\Program Files (x86)\World of Warcraft`
   If it is not there, ask the user for the path. Do not search the full disk.
2. Make sure that `<game>/_forever_` exists. If it does not, stop and tell the user: this add-on is only for WoW Forever.
3. Look at `<game>/_forever_/Interface/AddOns/Uncharted`.
   - It does not exist: `git clone --depth 1 https://github.com/cody-dot-js/wow-forever-uncharted-addon.git "<game>/_forever_/Interface/AddOns/Uncharted"`
   - It is a git clone of this repository: `git -C "<that folder>" pull --ff-only`
   - It is something else: stop and ask the user. Do not delete it.
4. Make sure that `<game>/_forever_/Interface/AddOns/Uncharted/Uncharted.toc` exists. The folder name must be `Uncharted`.
5. Tell the user to type `/reload` in the game, or to start the game again, and to enable **Uncharted** in the add-on list. You cannot do this step.

On macOS and Linux, `./install.sh ["<game>"]` does steps 2 to 4.

Do not change other add-ons, the `WTF` folder, or game files. TomTom is optional; do not install it unless the user asks.

## Change the code

- `Data.lua` and `dot.tga` are generated. Do not edit them. Change `tools/build_data.py` and run it.
- Run `luajit tests/geometry_test.lua` after each change. It must print `ok`.
- You cannot run the game. Tell the user which behaviour is not tested in the game.
- Keep the add-on idle while the map is closed, and keep work out of `OnUpdate`.
- Do not copy code from other add-ons.
