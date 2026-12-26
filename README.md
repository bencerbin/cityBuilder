# StreetLab

StreetLab is a native visionOS spatial sketchbook for exploring how street proportions affect the pedestrian experience.

## Release objective

Publish StreetLab on the visionOS App Store as a spatial street design tool. A user should be able to start a project, redesign a street in plan and 3D, save it, and reopen it without losing edits. Keep the core workflow available offline.

1. Maintain versioned project persistence for the complete site, migration tests, autosave and recovery.
2. Establish terrain coordinates, asset ownership and map calibration conventions before adding terrain and map imports.
3. Verify editing, placement, undo, accessibility and performance on Apple Vision Pro through TestFlight.
4. Verify asset rights, privacy disclosures, signing, support information and App Store metadata before submission.

Map importing and AI reconstruction can ship after 1.0.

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

`StreetLabDocument` v3 reads v1 and v2 projects and saves original and proposed sites in Application Support under `StreetLab/<UUID>.streetlab/project.json`. The library retains one verified previous snapshot. Save manually or pause after editing to autosave. Use Projects to reopen a local project, create one from the sample or import JSON. Importing a legacy `SceneDocument` v1 seeds both sites from its single street. JSON import supports self-contained scenes. Project-relative resources live under `Resources/` and require their files alongside the document.

## Site coordinates and elevation

Store site-local metres in X/Z with Y up. Positive yaw in radians turns an unrotated road's +Z toward +X. The plan shows +X right and +Z up. Geographic north requires calibration. Keep presentation scale on the RealityKit root. Subtract a common external elevation reference in Double precision before converting to local Float metres.

Local Y zero is the flat terrain datum. Legacy road elevation zero is eligible for terrain following and ground connections. Preserve every nonzero road elevation as a fixed reference Y. Existing survey points remain annotations. Optional heightfields hold up to 4,194,304 finite row-major Float samples. Each cell uses the minimum X/Z to maximum X/Z diagonal. On the diagonal, the triangle containing the positive X corner supplies the normal. Slopes are in radians. Outside coverage or without a field, sample(at:) returns nil and convenience queries return datum zero, up and zero slope. Nonzero fields render as clipped triangle tiles with matching collision surfaces. Missing or all-zero fields keep the original flat plate.

Road surface tops relative to the road reference are +0.09 m for sidewalks, −0.04 m for vehicle lanes, −0.05 m for bike lanes and −0.03 m for parking. The legacy plate top is −0.14 m. The selection proxy is centred at −0.12 m and serves input only. Preserve authored object pivots and heights.

Terrain grids start at the minimum X/Z sample. Columns increase along +X and rows along +Z. N samples span N−1 intervals. Image UVs start at the top left and invert the row axis. Use the fixed reference extent for UVs, independent of site boundary resizing and viewport changes. Outside that extent, image UVs are absent.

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


## Terrain sculpting in the simulator

1. Open **Projects → New terrain demo** in Debug for an empty landscape, or use a sample street to check that other edits survive.
2. Open **Site Plan → Terrain** and **Enter street**. Drag in the plan. Orange shows positive elevation and cyan shows negative elevation. The overview subsamples large grids and saturates at high elevations.
3. Raise and Lower change the centre by up to one metre per stroke. Strength scales the change. Smooth blends toward the original neighbourhood mean. Flatten blends toward the sampled starting height. Repeated passes within one stroke use the strongest influence. Lift and repeat to build up more height.
4. Release to commit and refresh 3D. Use **Open street tools** for undo and redo. One undo should remove the entire stroke. Save and reopen to check the committed surface.

A flat site receives a fixed grid on the first effective edit. Spacing starts at one metre and increases on sites longer than 512 metres. Brush radius has a minimum of one grid spacing. Enlarging the boundary later exposes flat ground outside the grid. Editing there requires future grid expansion. The brush edits terrain only. Roads and objects keep their elevations until grading and grounding are implemented.
