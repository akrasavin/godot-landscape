# Landscape

Terrain creation and editing for Godot 4.8 (Windows, 64-bit), modelled on Unreal
Engine's Landscape mode. The core is C++, the editor tools are GDScript.

## Start

1. Copy the `addons` folder into your project folder, next to `project.godot`, and open
   the project.
2. Enable **Landscape** in Project Settings → Plugins.
3. Add a `Landscape` node to a scene and select it. The **Landscape** panel opens. Later the panel finds the node by itself when the scene has only one: just pick a tool.
4. In **Manage**, create the terrain. Then sculpt, paint and draw paths.

The terrain starts at the node's position and grows towards +X and +Z.

To update the plugin, close Godot and replace the `addons/landscape` folder. Terrain is
stored with your scenes, so it is not affected.

## Shortcuts

| Key | Does |
| --- | --- |
| Ctrl | Opposite of the brush: lower, erase, close a hole, remove a chunk |
| Shift | Smooths (Sculpt) or blends edges (Paint) while held |
| `[` `]` | Smaller or larger brush |
| Enter | Applies a ramp or mirror, or builds the path |
| R | Turns the copied piece |
| Delete | Removes the selected path point or mesh piece |
| Esc | Takes back the last step of a tool, then puts the tool away |

Every stroke and every change can be undone.

## Tabs

**Manage** – new terrain, chunk size and point spacing, adding and removing chunks,
import and export of heightmaps (PNG, EXR, R16, RAW) and of one layer as a PNG. Use
16-bit files for heights: 8-bit ones leave steps on slopes.

**Sculpt** – brushes: Sculpt, Smooth, Flatten, Noise, Erosion, Hydro Erosion, Holes.
Shapes: Ramp, Mirror, Copy/Paste.

New terrain starts with a ready-made ground: Grass, Rock (on steep slopes by itself), Dry
earth, Sand, Gravel, Mud, Forest floor and Snow. Turn off **Ready-made ground** in the New
Landscape window to start without layers. A terrain you already have can use a copy of
`materials/ground_material.tres`.

**Paint** – up to 8 layers; the first one covers all unpainted ground. Tools: Paint
(with a maximum coverage), Blend Edges, Patches. A layer can also place itself by
slope or height, but only on unpainted ground.

**Splines** – roads and paths. Click a road anywhere on its width to select it, with or
without the tool. While a path is being edited, Ctrl+click places a point on another road
instead of selecting that one. Each path is a `LandscapeSpline` node below the
Landscape. It shapes the ground when it is built in the editor and does nothing in
the game. When a path is moved, its old road is taken back first, except where the
ground was changed after it was built. After a change of the resolution or added
chunks the old road stays. Where two paths cross, the one with the higher **weight** is
on top; with equal weights it is the later one in the scene tree. A changed weight
counts from the next build. A path narrower than 1.5 times the point spacing is built
that wide, because the ground cannot hold a narrower one without gaps. Where a path
crosses itself, both parts meet at the height halfway between them, with a ramp on each
side. Paths built with an older version have a pit there instead: **Rebuild Crossings**
appears in the Splines tab then and evens them all out.

Every path is outlined in the editor. While the Splines tab is open the lines show through
hills and objects; otherwise they are hidden behind them.

**River** and **Tunnel** in the same tab are drawn, selected and edited like a path, and
follow the same weights.

- A river (`LandscapeRiver`) digs a bed of the given depth and fills it with water.
  **Water level** is how far the water lies below the points. With **Flow downhill** the
  water never rises on its way; it runs from the higher end to the lower one. The water
  is only a picture: it has no collision and no swimming. A path across a river with a
  higher weight makes a dam, not a bridge.
- A tunnel (`LandscapeTunnel`) starts at its first point, ends at its last and finds its
  own depth: straight through a hill that lies between them, otherwise down below the
  ground and up again. Points in between only steer it to the side: drag a small dot, or
  click anywhere on the ground above the tunnel, to bend it there. **Tunnel height** is
  the room inside; with **Same along the path** off it changes only at the selected
  point (`heights`). If the ends are too close together to get deep enough, it is an
  open road and the panel says so. With **Automatic depth** off it goes through the
  height of every point, and is a tunnel wherever the ground is more than about 0.4 m
  higher than its roof. In a bend that is tighter than the tunnel is wide, the inner
  side gets narrower. The hillside at both ends is cut to the shape of the arch. While
  you drag a point the tunnel stays as it was, and is built again when you let go.
  **Delete Tunnel** gives the ground its old shape back, except where it has been changed
  since; deleting the node in the Scene tab only closes the openings. Walls, floor and roof have collision and use a layer of the
  terrain or a material of your own. It is dark inside, so add lights.
- The water and the tunnel mesh are made when the scene is loaded and are not saved in it.
- `get_height()` is NAN over the opening of a tunnel, as it is over a hole.

## Files

The terrain is a `LandscapeData` resource. A scene `scenes/level.tscn` keeps it in
`scenes/level_landscape/data.res`, which is written when the scene is saved. **Save
Scene As** gives the copy its own terrain file. The ground material stays shared.
Two Landscape nodes in one scene share their terrain after Ctrl+D; use **Make Unique**
on `data` in the inspector to separate them.

## Mesh pieces

The ground of a landscape has one height per point, so it cannot fold over itself.
For caves, overhangs, arches and imported rocks, the **Mesh** tab replaces a part of
it by a mesh piece: a block of ground that can take any shape. It has the terrain's
layers and joins it without a seam.

- **New Piece**: drag over the ground. Start with a plain block, a cave, an overhang,
  an arch, a pit, a floating island or a mesh of your own (`.glb`, `.fbx`, `.obj`, a
  scene or a Mesh resource).
- **Select**: click a piece, then drag its arrows or its green ring. The up arrow lifts
  it, or sinks it into the ground. Ctrl+C and Ctrl+V put a copy on the nearest free
  ground. Delete removes a piece and closes the ground.
- The selected piece's **Height**, **Size**, **Turn**, **Weight**, **Soft edge** and
  **Material** are in the panel. **Paint all with** covers the shape with one layer.
- **Sculpt, Smooth, Flatten, Roughen, Paint**: work from any side. Ctrl digs.

Good to know:

- Pieces are `LandscapeMeshPiece` nodes directly below the Landscape. They stay upright
  and have one size for all directions. Their shape follows the ground, so it changes
  on a slope.
- Height and size are only applied when the piece is placed: its stored shape never
  wears off. The height is measured from the ground (`lift`).
- A material of your own replaces the layers on the shape, not on the plain ground
  around it. Its textures are projected from three sides.
- They cannot overlap. A warning in the scene tree shows pieces that do.
- A hidden piece closes the ground, also when a script hides it.
- Each piece has its own file, `<scene>_landscape/piece_N.res`. Save As and pasting
  into another scene make new files.
- Changing the point spacing of the terrain also converts the pieces. A piece that
  would get too many points stops the change with a message.
- `get_height()` is NAN over a piece. Use a physics ray, or `raycast_piece()`.
- The Sculpt tab changes the ground around and below a piece, not its shape.
- Where a path crosses a piece, the higher **weight** is on top. Paths start with 1 and
  pieces with 0.5; with equal weights the path wins. It then cuts a gap through the
  piece, or bridges a pit; the rest of the shape is not changed. The stored shape stays whole.
- Work is quickest up to about 64 × 64 m with Normal detail. With more than 32 pieces on
  one landscape, thin gaps can show around some of them from far away.

Changing a piece from a script:

```gdscript
var hit: Dictionary = piece.raycast_piece(from, direction, 100.0)
if hit["hit"]:
	piece.data.sculpt(hit["local"], 3.0, 0.5, -1.0)  # radius, falloff, metres; digs
	piece.refresh()  # now, instead of in the next frame
```

## In the game

Positions are world positions.

```gdscript
var height: float = landscape.get_height(position)  # NAN in holes and outside
var normal: Vector3 = landscape.get_normal(position)
var layers: PackedFloat32Array = landscape.get_layer_weights(position)  # e.g. for footsteps
var hit: Dictionary = landscape.raycast_terrain(from, direction, 500.0)  # "hit", "position"
```

The terrain has its own collision body, on the `collision_layer` and
`collision_mask` of the node, and is used when a navigation mesh is baked.

If the game changes `landscape.data` itself, for example with `LandscapeOps`, call
`landscape.rebuild_collision(chunks)` afterwards.

The addon needs no other plugin. When the `ps_process` plugin is in the project too,
the terrain follows its lighting mode, vertex snapping and other settings by itself.

## Building the C++ part

The shared zip holds the finished plugin only: no `src/`, `build.ps1` or tests.

Only needed after a change in `src/`. Requires Visual Studio's C++ build tools,
Python and SCons. Close the Godot editor first, because Windows locks a loaded DLL.

```powershell
powershell -File addons/landscape/build.ps1 -Target both
```

## Tests

```
godot --headless --path . -s res://tests/landscape/run_tests.gd
```

## Limits

- Windows only so far. For Linux, build `src/` there and add the file to
  `landscape.gdextension`.
- Not tested in an exported game yet.
- No edit layers: strokes change the terrain directly.
- No meshes along paths, and no streaming of very large worlds.
- At most 8192 × 8192 points, 2048 chunks and 8 layers.

## Licence

MIT, see `LICENSE.md`. The plugin is built with godot-cpp, which is also under the MIT
licence (`THIRD_PARTY_NOTICES.md`).

The ground textures are by [ambientCG](https://ambientcg.com), free under CC0:
[Ground037](https://ambientcg.com/view?id=Ground037) (Grass),
[Rock023](https://ambientcg.com/view?id=Rock023) (Rock),
[Ground036](https://ambientcg.com/view?id=Ground036) (Mud, Dry earth),
[Ground080](https://ambientcg.com/view?id=Ground080) (Sand),
[Gravel022](https://ambientcg.com/view?id=Gravel022) (Gravel),
[Ground023](https://ambientcg.com/view?id=Ground023) (Forest floor) and
[Snow010A](https://ambientcg.com/view?id=Snow010A) (Snow). See
`materials/textures/SOURCES.md`.
