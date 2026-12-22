# Where the textures come from

All sets were made by [ambientCG](https://ambientcg.com) and are free to use, change and
share, also commercially, under the
[Creative Commons CC0 1.0 Universal licence](https://creativecommons.org/publicdomain/zero/1.0/)
([ambientCG's licence page](https://docs.ambientcg.com/license/)). Credit is not required.

| Files | Source |
| --- | --- |
| `grass_albedo_height.webp`, `grass_normal_roughness.webp` | [Ground037](https://ambientcg.com/view?id=Ground037) |
| `rock_albedo_height.webp`, `rock_normal_roughness.webp` | [Rock023](https://ambientcg.com/view?id=Rock023) |
| `sand_albedo_height.webp`, `sand_normal_roughness.webp` | [Ground080](https://ambientcg.com/view?id=Ground080) |
| `gravel_albedo_height.webp`, `gravel_normal_roughness.webp` | [Gravel022](https://ambientcg.com/view?id=Gravel022) |
| `mud_albedo_height.webp`, `mud_normal_roughness.webp` | [Ground036](https://ambientcg.com/view?id=Ground036) |
| `forest_floor_albedo_height.webp`, `forest_floor_normal_roughness.webp` | [Ground023](https://ambientcg.com/view?id=Ground023) |
| `snow_albedo_height.webp`, `snow_normal_roughness.webp` | [Snow010A](https://ambientcg.com/view?id=Snow010A) |

Each file here holds two maps: colour with height in the alpha channel, or normals (OpenGL
style) with roughness in the alpha channel. Grass and Rock came packed that way from the demo
of [Terrain3D](https://github.com/TokisanGames/Terrain3D); the others were packed for this
plugin from ambientCG's 1K JPG downloads. All were renamed and saved as WebP to keep the
plugin small, with normals and roughness rounded slightly. The Dry earth layer uses the Mud
set with another tint.
