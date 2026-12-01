# iOS and macOS

- **One Objective-C plugin in `darwin/` serves both, with
  `sharedDarwinSource`, as a SwiftPM package only.** The Metal and CoreVideo
  code is the same on both; only the Flutter import differs. CocoaPods is
  deprecated (its trunk turns read-only on 2026-12-02) and Flutter uses
  Swift Package Manager by default since 3.44, so there is no podspec, and
  the example's iOS and macOS projects have no Podfile. The Flutter minimum
  of 3.47 means apps need no `flutter config` step.
- **Sessions render into the library's ring of three BGRA8 IOSurfaces
  (`attachIoSurfaceRing`), which the plugin wraps in pixel buffers
  (`CVPixelBufferCreateWithIOSurface`, once per ring), and the
  `FlutterTexture` returns the presented slot's buffer from
  `copyPixelBuffer`, without a copy or a wait.** BGRA8 is what Flutter's
  pixel buffer textures read. The frame's GPU writes completed before it
  became acquirable, so Flutter can sample it at once. Dart keeps the frame on
  screen acquired, so MapLibre renders into the other slots, and releases a
  frame it replaced once `maplibre_native_gpu_texture_slot_in_use` reports
  its slot free: not the presented slot, and neither of the last two slots
  Flutter took (it holds the last buffer until it takes the next, and a frame
  still on the GPU may read the one before). So MapLibre renders into one
  free slot while Flutter keeps up. `IOSurfaceIsInUse` can't tell: the ring's
  own buffer and texture keep every surface in use (use count 2), Flutter's
  texture raises nothing, and Flutter has dropped the buffer by the time it
  takes the next. It checks on each present and every
  4 ms while a replaced frame is held. A resize releases every held frame
  before the session resizes; Flutter keeps the old buffer it shows, which
  retains its surface.
  This replaced a blit into a `CVPixelBufferPool` buffer that the Dart UI
  thread waited for on every frame.
- **While a map sleeps (see `architecture.md`), the target unregisters its
  texture, and registers a new one when the map wakes.** iOS freezes a
  suspended app, which keeps it from being terminated for memory, only while
  its dirty shared memory stays under a cap (xnu's `vm_map_freeze`, about
  76 MB on an iPhone 13 Pro) and its private memory is at least twice the
  shared, and a map's GPU memory and textures are all shared. Releasing the
  session frees the library's IOSurfaces, but Flutter keeps every surface it
  sampled while the texture is registered, and the plugin the one it
  presented last, until the texture goes. The woken map's `Texture` shows
  the new id (`MapRenderer.onTextureChanged`).
- **Dart finds the C API through `+[MaplibreNativePlugin symbols]`, called
  with `objc_msgSend`, not `DynamicLibrary.process()`.** SwiftPM links the
  plugin statically into the app, and release builds strip global symbols
  (Flutter's FFI docs ask apps to change `STRIP_STYLE` for this). The
  Objective-C runtime finds the class by name regardless, and the table keeps
  the functions from dead stripping. All of it lives in one `.m` file, which
  the generated plugin registrant pulls into the link.
- **Texture registration and unregistration run on the main thread, inline
  when Dart's UI thread is the main thread.** `textureFrameAvailable` runs on
  the calling thread.
- **`Package.swift` requires iOS 15.0 and macOS 14.3**, the deployment
  targets of the C library's Apple presets, so an app can't target systems
  where the library fails to load. The example's macOS target is 14.3. iOS
  matches Flutter 3.47's minimum; macOS is above its 12.0.
- **The example excludes x86_64 (macOS and the iOS simulator) and has the
  `network.client` entitlement on macOS.** The C library is published for
  arm64 only, and the sandbox blocks tile downloads without it.
- **Two seconds after the last of a burst of texture disposals, the plugin
  has Flutter flush the engine's texture cache.** Flutter samples each frame
  through its Metal texture cache, whose entries keep the frame's IOSurface
  until a flush finds them unused for longer than the cache's age limit,
  about a second. Flutter flushes only when it destroys an external texture
  (added for video_player's surfaces in flutter/flutter#86477,
  flutter/engine#28059, whose author noted that one surface still stayed).
  For the map's own texture that is right after its last frames were used,
  so a disposed map left its three surfaces mapped: 34 MB of shared memory
  for a full-screen map on an iPhone 13 Pro, which iOS counts against
  freezing the app. The plugin registers and unregisters an empty texture,
  whose destruction flushes every aged entry of the engine's cache, so one
  flush serves a burst. On iOS a background task keeps the app awake until
  a second after it, best effort, as Flutter destroys the texture later on
  its raster thread. To re-measure after a Flutter upgrade: in the example
  app, show a map, remove it, wait 3 s, then read the IOSurface size in
  `vmmap -summary <pid>` and `heap <pid> | grep CVPixelBufferBacking`
  (count 0: flushed). Remove this once Flutter flushes on its own.
  Flutter issue: https://github.com/flutter/flutter/issues/197663.
