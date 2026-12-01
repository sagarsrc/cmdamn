# Cmdamn icon assets

The selected identity is the supplied clay/berry stacked-window logo.

- `Cmdamn.svg`: editable vector source, copied unchanged from icon-clay-berry.svg.
- `Cmdamn.png`: supplied 1024×1024 RGBA artwork, copied unchanged from icon-clay-berry.png.
- `Alternates/icon-pop.svg`: supplied alternate, retained for future use.

`scripts/build-local-app.sh` derives every iconset size and Cmdamn.icns from Cmdamn.png. `CmdamnBrand.image` loads the bundled icon with the same PNG as its development fallback. Startup, the navigation sidebar, and onboarding share that identity. `CmdamnBrand.menuBarImage` draws a simple monochrome template of two overlapping window outlines with a small Command glyph centered in the front window for legibility and automatic system contrast at menu-bar size.

The old mint Command artwork and its generator are removed so a rebuild cannot restore the previous logo. Supplied source artwork is preserved without alteration.
