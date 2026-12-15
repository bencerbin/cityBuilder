# StreetLab

StreetLab is a native visionOS spatial sketchbook for exploring how street proportions affect the pedestrian experience.

## Current checkpoint: procedural street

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

`UrbanScene` is the source of truth. It contains only Swift value types, dimensions in metres, and SIMD positions; it does not know about RealityKit or SwiftUI. `SceneStore` owns the original and proposed scene states plus the selected model ID. `EntityRegistry` and `SceneObjectComponent` provide an explicit model-ID-to-RealityKit-entity mapping. `StreetSceneBuilder` is a one-way projection from that model into an entity hierarchy, while `SceneRuntime` synchronizes model transforms back onto the projection. This separation lets tabletop and life-size presentations share state later without maintaining two copies of the urban environment.

`SceneDocument` wraps the model in a versioned, `Codable` envelope with metre units and an explicit coordinate convention. Use `try SceneDocument(scene: scene).jsonData()` to export portable JSON for a future web renderer; no RealityKit entities are part of that document.

The coordinate convention is: `x` across the street, `y` up, and `z` along the street. The street cross-section is assembled from left to right using the layout widths, so a later editor can change widths while preserving `totalWidth`.

## Two-day MVP sequence

1. Procedural scene — current checkpoint; verify visual scale and named entity hierarchy.
2. Canonical editing state — introduce original/proposed snapshots and a small `StreetLayout` constraint solver with clamping and validation.
3. Tabletop presentation — add a root transform for miniature scale and prove that both presentations read from the same model.
4. Spatial manipulation — add collision shapes, targeted gestures, selection highlighting and a focused object inspector.
5. Street redesign UI — add width controls, measurements and a small set of planning metrics; update the scene incrementally.
6. Polish — add undo/redo if time remains, improve materials and prepare a short simulator demo path.

Each phase should build against `xrsimulator` before the next one begins.

## Immediate site-lab objectives

1. Add an empty canonical site ground/base plate so the current road is part of a bounded site rather than an isolated street. The initial base-plate foundation is implemented; the remaining work is richer ground/terrain editing.
2. Add a shared site-plan presentation model with a resizable overview/minimap and synchronized 3D framing semantics. The presentation mode, world-space viewport, minimap manipulation, pure immersive framing solver, and centralized base transform are implemented. RealityKit synchronization from that framing state remains the next step. Keep real-world object dimensions in metres; resizing the viewport must not silently resize buildings or roads.
3. Add interactive road drawing from the site plan. This is planned but not implemented yet; drawn roads will eventually become canonical `RoadSegment` values and open directly in the Road Editor.

### Viewport-resizing implementation roadmap

1. Add the minimap overview and current-viewport rectangle. Implemented.
2. Add a minimap viewport backed by `SitePlanViewport` and rectangle-based resize math. The viewport model, visible edge/corner handles, and viewport dragging are implemented.
3. Represent plan-camera center and zoom as `SitePlanViewport` state. Implemented.
4. Wire `ImmersiveFramingSolver` into `SceneRuntime` so minimap focus changes update the immersive root presentation transform.
5. Add integration tests proving that viewport changes update both presentations without changing `SiteScene`, object dimensions, or undo history.

## Post-MVP TODO

- Add an explicit rotation-snap control to the contextual editing UI. Support free rotation plus selectable 15°, 45° and 90° increments so snapping is user-controlled rather than implicit.
- Add a toolbar placement preference: choose between a completely free-floating toolbar and a toolbar that automatically appears next to the selected object.
- Normalize imported USDZ visual bounds and pivots before caching templates, while keeping canonical object position, size, rotation, and plan footprint independent of asset-internal empty space.
- Preserve and expose road elevation metadata in the plan projection and future 3D road rendering, including slope-aware geometry and annotations.
