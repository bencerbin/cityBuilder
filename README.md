# StreetLab

StreetLab is a native visionOS spatial sketchbook for exploring how street proportions affect the pedestrian experience.

## Release objective

Publish StreetLab on the visionOS App Store as a spatial street design tool. A user should be able to start a project, redesign a street in plan and 3D, save it, and reopen it without losing edits. Keep the core workflow available offline.

1. Maintain versioned project persistence for the complete site, migration tests, autosave and recovery.
2. Establish terrain coordinates, asset ownership and map calibration conventions before adding terrain and map imports.
3. Verify editing, placement, undo, accessibility and performance on Apple Vision Pro through TestFlight.
4. Verify asset rights, privacy disclosures, signing, support information and App Store metadata before submission.

Terrain sculpting, map importing and AI reconstruction can ship after 1.0.

## Original prototype

The first milestone contains a metre-based canonical scene model and a RealityKit builder that renders:

- a 28 m street with two vehicle lanes, parking, bike lanes and sidewalks;
- two simple buildings;
- two trees and two benches;
- independently named RealityKit entities for each street element.

Build the simulator target with:

```sh
xcodebuild -project StreetLab.xcodeproj \
  -scheme StreetLab \
  -sdk xrsimulator \
  -configuration Debug \
  -derivedDataPath /private/tmp/StreetLabDerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

Open the app in the visionOS simulator, press **Enter street**, and inspect the generated scene in the immersive space.

## Architecture notes

`SceneStore` owns the original and proposed `SiteScene` values. The site holds the boundary, roads, road network, terrain and an embedded `UrbanScene` for objects and legacy street compatibility. The site plan and RealityKit render the same site. Selection, gestures and loaded entities are transient.

`StreetLabDocument` v2 saves original and proposed sites in Application Support under `StreetLab/<UUID>.streetlab/project.json`. The library retains one verified previous snapshot. Save manually or pause after editing to autosave. Use Projects to reopen a local project, create one from the sample or import JSON. Importing a legacy `SceneDocument` v1 seeds both sites from its single street. JSON import supports self-contained scenes. Project-relative resources live under `Resources/` and require their files alongside the document.

The coordinate convention is: `x` across the street, `y` up, and `z` along the street. The street cross-section is assembled from left to right using the layout widths, so a later editor can change widths while preserving `totalWidth`.

## Two-day MVP sequence

1. Procedural scene — current checkpoint; verify visual scale and named entity hierarchy.
2. Canonical editing state — introduce original/proposed snapshots and a small `StreetLayout` constraint solver with clamping and validation.
3. Tabletop presentation — add a root transform for miniature scale and prove that both presentations read from the same model.
4. Spatial manipulation — add collision shapes, targeted gestures, selection highlighting and a focused object inspector.
5. Street redesign UI — add width controls, measurements and a small set of planning metrics; update the scene incrementally.
6. Polish — add undo/redo if time remains, improve materials and prepare a short simulator demo path.

Each phase should build against `xrsimulator` before the next one begins.

## Post-MVP TODO

- Add an explicit rotation-snap control to the contextual editing UI. Support free rotation plus selectable 15°, 45° and 90° increments so snapping is user-controlled rather than implicit.
- Add a toolbar placement preference: choose between a completely free-floating toolbar and a toolbar that automatically appears next to the selected object.
- Normalize imported USDZ visual bounds and pivots before caching templates, while keeping canonical object position, size, rotation, and plan footprint independent of asset-internal empty space.
- Preserve and expose road elevation metadata in the plan projection and future 3D road rendering, including slope-aware geometry and annotations.
