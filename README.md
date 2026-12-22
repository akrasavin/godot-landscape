# Landscape for Godot

Terrain creation and editing inside the Godot editor, modelled on Unreal Engine's Landscape
mode. For **Godot 4.8 or newer on 64-bit Windows**.

- **Manage**: new terrain, chunks, heightmap import and export
- **Sculpt**: brushes, erosion, ramps, mirror, copy and paste, holes
- **Paint**: up to 8 layers, with a ready-made ground of eight materials
- **Splines**: roads, rivers and tunnels that shape the ground under them
- **Mesh**: caves, cliffs, arches and your own models as sculptable ground

## Install

1. Copy `addons/landscape` into the `addons` folder of your project. No compiler is needed.
2. Enable **Landscape** in Project Settings → Plugins.
3. In the **Landscape** panel, open **Manage** and press **New Landscape…**.

See the [plugin's README](addons/landscape/README.md) and the
[user guide](docs/Landscape%20User%20Guide.pdf).

## This repository

It is a Godot project itself: open it to work on the plugin. The C++ source is in
`addons/landscape/src`, with a copy of godot-cpp for Godot 4.8. `addons/landscape/build.ps1`
builds it with the Visual Studio C++ tools, Python and SCons. Run the tests with

```
godot --headless --path . -s res://tests/landscape/run_tests.gd
```

It has not been tested in an exported game, and there are no Linux or macOS builds yet.

## Licence

[MIT](LICENSE.md). godot-cpp is under the MIT licence too
([notice](addons/landscape/THIRD_PARTY_NOTICES.md)). The ground textures are by
[ambientCG](https://ambientcg.com) under CC0
([sources](addons/landscape/materials/textures/SOURCES.md)).
