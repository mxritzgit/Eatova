# Atlas workout animations

[Puls uses 30 offline demonstrations](../assets/training/motion/index.json).
Each exercise has two WebP sheets with one shared timeline. The thumbnail
grid is the initial frame while loading and the fallback for reduced motion.
The app bundles 28,610,449 bytes of motion assets. The largest single
decoded view uses 60.03 MiB at four bytes per pixel, before GPU overhead.

The sculpt, hair and fitted shorts use the pinned Microsoft Rocketbox
Sports Male 04 mesh as a base. The jumping jack adapts CMU trial 22/16.
Retain the [model license](../assets/training/ROCKETBOX-LICENSE.txt)
and [movement credits](../assets/training/MOTION-CREDITS.txt).

## Rebuild

The checked-in assets are sufficient for normal Flutter builds. For artwork
changes use Blender 5.2.1, Python 3.13, NumPy 2.6.0, ModernGL 5.13.0,
Pillow 13.0.0 and an OpenGL 3.3 desktop context. Run from the repository root
with fresh output directories. Only the source download needs the network.

```sh
python tool/training/source.py build/atlas-source
blender --background --factory-startup --python-exit-code 1 --python tool/training/export.py -- build/atlas-source build/atlas-poses
python tool/training/render.py build/atlas-source build/atlas-poses build/atlas-motion
python tool/training/audit.py build/atlas-motion
```

The renderer applies the higher resolution and push-up shadow profiles
automatically. It encodes the poster sheet in one pass. Its bytes may differ
from the approved composite poster, which went through two WebP encodes.
Drivers can also change the rendering. Review both angles before copying
the 60 views, poster sheet and index together into `assets/training/motion`.
Keep source models, render caches and review files outside the app bundle.

## Editing

- [Movement timings and poses](../tool/training/movements.py) use metres
  and seconds. Keep the exercise IDs in catalog order.
- [Camera settings](../tool/training/cameras.json) give azimuth and elevation
  in degrees per view. Poster and highlight peaks are fractions of a cycle.
  An empty peak list keeps the highlight steady for a hold.
- [Muscle targets](../tool/training/targets.json) associate each movement
  with red primary and pale coral supporting muscle regions. The animated
  emphasis is illustrative. It does not measure effort or muscle activity.
  Keep the localized labels aligned with this mapping. See the
  [movement references](TRAINING_EXERCISES.md#movement-references).

The audit checks every tile and poster crop for clipping and visible primary
color and compares the seam to within-cycle movement. Review contacts, grips
and the orientation of each highlighted region visually as well.
