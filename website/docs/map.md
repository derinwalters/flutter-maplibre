---
title: 'Map & Camera'
icon: lucide/locate
description: 'Map options, camera updates and animations, gestures, feature queries, paused rendering and maps in the background.'
---

# Map & Camera

## Map options

`MapOptions` configures a `MapLibreMap`. Every option except `initCamera`,
`fastPforEnabled` and `localIdeographFontFamily` can change at any time, for
example with `setState()`, and the map follows:

```dart
MapLibreMap(
  options: MapOptions(
    style: MapStyle.url('https://demotiles.maplibre.org/style.json'),
    initCamera: CameraUpdate.position(
      center: Geographic(lon: 9.17, lat: 47.68),
      zoom: 7,
    ),
    minZoom: 3,
    maxZoom: 18,
    maxPitch: 60,
    maxBounds: GeoBox(west: 5, south: 45, east: 17, north: 55),
    movements: MapMovements(pitch: false),
  ),
)
```

| Option                  | Description                                                                     |
|-------------------------|---------------------------------------------------------------------------------|
| `style`                 | The [map style](styles.md). A new style loads when it changes.                  |
| `initCamera`            | Where the map starts, see [below](#initial-camera). Only read once.             |
| `minZoom`, `maxZoom`    | The zoom range the camera stays in.                                             |
| `minPitch`, `maxPitch`  | The pitch range the camera stays in.                                            |
| `maxBounds`             | The area the camera stays in.                                                   |
| `movements`             | What the user may change, see [Gestures](#gestures).                            |
| `gestures`              | Which gestures move the map, see [Gestures](#gestures).                         |
| `fastPforEnabled`       | Decode MLT tiles that use FastPFOR, see [Sources](sources/tiles.md#maplibre-tiles-mlt). Only read once. Always on for web. |
| `localIdeographFontFamily` | Draw CJK ideographs, kana and Hangul with the device's fonts, a CSS font-family list, instead of downloading the style's glyphs. Defaults to `'sans-serif'`; `null` draws the style's glyphs. Only read once. Only on iOS, macOS and web. |

## Initial camera

`initCamera` sets where the map starts. It takes a `CameraUpdate`, like the
camera methods of the controller:

- `CameraUpdate.position` starts at a `center`, `zoom`, `bearing`, `pitch`
  and `roll`.
- `CameraUpdate.bounds`, `CameraUpdate.points` and `CameraUpdate.geometry`
  fit a target into the map from its first frame, inset by `padding`, with an
  optional `bearing`, `pitch` and `maxZoom`.
- Without `initCamera`, the map starts at the camera stored in the style.

```dart
MapOptions(
  initCamera: CameraUpdate.bounds(
    GeoBox(west: 9.5, south: 47.4, east: 9.8, north: 47.6),
    padding: EdgeInsets.all(32),
  ),
)
```

## Move the camera

Use the `MapController` to move the camera after the map was created. Every
method takes a `CameraUpdate`, and fields of `CameraUpdate.position` that you
leave out keep their value:

```dart
// jump to a position
await controller.moveCamera(
  const CameraUpdate.position(center: Geographic(lon: 9.17, lat: 47.68), zoom: 10),
);

// ease to a position, 300 ms by default
await controller.animateCamera(
  const CameraUpdate.position(zoom: 12, bearing: 45, pitch: 30),
);

// fly to bounds
final result = await controller.animateCamera(
  CameraUpdate.bounds(
    GeoBox(west: 9.5, south: 47.4, east: 9.8, north: 47.6),
    padding: const EdgeInsets.all(32),
  ),
  animation: const CameraAnimation.fly(duration: Duration(seconds: 2)),
);

// the camera that shows some points, without moving the map
final camera = await controller.cameraFor(CameraUpdate.points(stops));
```

`CameraAnimation.ease` interpolates the camera over a `duration` along a
`curve`. `CameraAnimation.fly` zooms out and in again like a flight, which
suits far targets; without a `duration`, it takes as long as its `speed`
needs.

`animateCamera` completes when the animation ends, with
`CameraAnimationResult.completed`, or with `CameraAnimationResult.cancelled`
if a gesture, `moveCamera` or `stopCamera()` stopped it. A later
`animateCamera` takes over and completes the earlier one.

## Drive the camera from your app

To drive the camera yourself, for example to follow another map or a
gesture layer of your own, create the map with `MapLibreMap.withCamera` and
rebuild it with a new camera. The map applies each new camera while the widget builds, and its
gestures don't move the camera while one is set.

```dart
MapLibreMap.withCamera(
  camera: CameraPosition(
    center: const Geographic(lon: 9.17, lat: 47.68),
    zoom: zoom, // from your own state
    bearing: 0,
    pitch: 0,
  ),
)
```

On web the map draws the camera in the same browser frame as the widgets of
that build. On every other platform the map image shows it a frame or two
later, and `CameraPosition.of(context)` follows the image, so widgets in
`MapLibreMap.children` stay on the map. Rebuild with the default constructor
to hand the camera back to the gestures and `MapController`.

## Read the camera

`MapController.getCamera()` returns the current camera, and the
`MapController.camera` getter returns it too, or null before the map is
ready. `MapLibreMap.onCameraMove` reports every change. Widgets in `MapLibreMap.children` can read the camera with
`CameraPosition.of(context)` and rebuild when it changes.

The controller also converts between coordinates and screen positions with
`toScreenLocation`, `toLngLat` and their list variants, returns the visible
area with `getVisibleBounds()` and the scale with
`getMetersPerPixelAtLatitude()`.

## Gestures

Gestures are recognized in Flutter and are the same on every platform. Two
options decide what they do, and everything is on by default:

- `movements` takes a `MapMovements`: what the user may change, with any
  gesture: `pan`, `zoom`, `rotate` and `pitch`.
- `gestures` takes a `MapGestures`: which gestures work. Each one moves the
  camera only along the movements that are on.

| Gesture switch  | Gesture                                                       | Moves             |
|-----------------|---------------------------------------------------------------|-------------------|
| `drag`          | Drag with one finger or the left mouse button                 | pan               |
| `fling`         | Keep moving after a fast drag or pinch                        | pan               |
| `pinch`         | Move, spread or twist two fingers on the screen or a trackpad | pan, zoom, rotate |
| `scrollWheel`   | Scroll wheel                                                  | zoom              |
| `doubleTap`     | Double tap or double click                                    | zoom              |
| `doubleTapDrag` | Double tap and drag up or down                                | zoom              |
| `secondaryDrag` | Drag with the right mouse button or Ctrl + left button        | rotate, pitch     |
| `twoFingerDrag` | Drag two fingers side by side up or down                      | pitch             |

A pinch rotates the map only once its fingers twist more than
`MapGestures.rotateThreshold`, 15 degrees by default, so that zooming and
panning with two fingers doesn't turn the map by accident. Set it to 0 to
rotate right away.

```dart
MapOptions(
  // No tilting and no rotating.
  movements: MapMovements(pitch: false, rotate: false),
  // No scroll wheel zoom; pinching still zooms.
  gestures: MapGestures(scrollWheel: false),
)

// Only pan, by dragging.
MapOptions(
  movements: MapMovements.none(pan: true),
  gestures: MapGestures.none(drag: true),
)
```

The movements and gestures only stop the user. To keep the camera within limits for the app
too, use `minZoom`, `maxZoom`, `minPitch`, `maxPitch` and `maxBounds`.

Widgets in `MapLibreMap.children` receive their own taps and drags before the
map does.

## Query features

`queryRenderedFeatures` returns the features drawn at a screen position
(`QueryGeometry.point`), in a rectangle (`.rect`) or anywhere in the map
(`.viewport`), optionally only from some layers or matching a filter:

```dart
onClick: (event) async {
  final features = await controller.queryRenderedFeatures(
    .point(event.screenPoint),
    layerIds: ['points'],
    filter: .equal(.get('kind'), .literal('cafe')),
  );
  for (final feature in features) {
    print('${feature.layerId}: ${feature.properties}');
  }
},
```

Each `RenderedFeature` holds its `id`, `properties` and geobase `geometry`, and the
`sourceId`, `sourceLayer` and `layerId` it comes from.

`querySourceFeatures` returns the features of a source in the tiles it loaded,
also those that a filter hides or that lie outside the visible part of the
map. A source loads tiles only while a visible layer uses it. For a vector
tile source, name the `sourceLayer`:

```dart
final countries = await controller.querySourceFeatures(
  'openmaptiles',
  sourceLayer: 'boundary',
  filter: .equal(.get('admin_level'), const .literal(2)),
);
```

## Paused rendering

A map stops rendering while `MapLibreMap.paused` is true, and keeps its style,
camera, sources and cached tiles. Changes made while it is paused show once it
resumes.

Maps also pause on their own while they are hidden by an `IndexedStack` or a
`Visibility` that keeps their state, or while `TickerMode` is disabled, as for
a route that another route covers. Set `paused` for the cases Flutter does not
report, such as a kept-alive page of a `PageView` or `TabBarView` while
another page shows:

```dart
MapLibreMap(
  paused: _tabController.index != 0,
  options: MapOptions(/* ... */),
)
```

`MapController.isRenderingPaused` and the `onRenderingChanged` callback tell
whether the map renders. On web, the browser already skips hidden maps, so
`paused` has no effect there.

## In the background

While the app is in the background, every map, paused or not, releases its
renderer and the GPU memory it holds, so iOS can freeze the app instead of
terminating it. Not on web. The map keeps its style, sources and camera.
When the app comes back, the map shows the background color of its style for
a moment, and then its tiles and labels as it draws them again. A map that is
only `paused` keeps its renderer and its last frame.

Until the map renders again, it has no renderer to ask:
`queryRenderedFeatures`, `querySourceFeatures`, `getClusterChildren` and
`getClusterLeaves` return an empty list, `getClusterExpansionZoom` throws a
`StateError`, and `dumpDebugLogs` logs the map without its renderer.

## Capture the map

`MapController.takeSnapshot()` captures the map as it is shown, encoded as a
PNG image. The capture covers the map itself: the widgets of
`MapLibreMap.children` are drawn over it and are not part of it. Use it to
save the map on its own, and on web also to capture it from Flutter at all,
since the map draws outside the Flutter tree there and a capture of that tree
leaves it out:

```dart
final png = await controller.takeSnapshot();
```

The image is the size of the map in logical pixels multiplied by
`pixelRatio`, rounded up to whole pixels. `pixelRatio` must be greater than
zero and defaults to the device pixel ratio, so the capture has the
resolution of the screen.

The map must have drawn a frame, which it has not right after it was created:
wait for `onRenderFrame` before capturing from `onMapCreated` or
`onStyleLoaded`, or the capture shows an empty map. The capture holds the
frame that the map last showed, except on web, where the map draws the frame
of the capture.

The call returns null while the map has no size, on web until the map is
created, and on every other platform until it has painted.
