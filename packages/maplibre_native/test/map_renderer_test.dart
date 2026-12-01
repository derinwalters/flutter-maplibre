import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_native/src/frame_target.dart';
import 'package:maplibre_native/src/map_renderer.dart';
import 'package:maplibre_native_ffi/maplibre_native_ffi.dart';
import 'package:maplibre_platform_interface/maplibre_platform_interface.dart'
    show MapLibreLog, MapLogMessage, MapLogSeverity;

/// A target that renders offscreen, without a Flutter texture, and whose
/// next attach fails while [failAttach] is set.
final class _OffscreenTarget extends FrameTarget {
  bool failAttach = false;
  int attached = 0;
  int ended = 0;
  int texturesReleased = 0;
  int texturesRestored = 0;
  bool disposed = false;

  @override
  int get textureId => 0;

  @override
  RenderSessionHandle attach(
    MapHandle map,
    LogicalExtent extent,
    Wake frameWake,
  ) {
    if (failAttach) throw StateError('the GPU is gone');
    attached++;
    return map.attachOffscreen(
      OffscreenDescriptor(logicalSize: logicalSize(extent)),
      RenderSessionAttachOptions(
        driver: RenderDriverKind.coreWorker,
        frameWake: frameWake,
      ),
    );
  }

  @override
  Future<void> resize(RenderSessionHandle session, LogicalExtent extent) =>
      session.resize(logicalSize(extent));

  @override
  Future<bool> present(RenderSessionHandle session) async => true;

  @override
  Future<void> endSession(RenderSessionHandle session) {
    ended++;
    return super.endSession(session);
  }

  @override
  void releaseTexture() => texturesReleased++;

  @override
  void restoreTexture() => texturesRestored++;

  @override
  void dispose() => disposed = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory cache;
  setUpAll(() {
    cache = Directory.systemTemp.createTempSync('maplibre_native_test');
    // The runtime caches in the app's support directory.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => cache.path,
        );
  });
  tearDownAll(() => cache.deleteSync(recursive: true));

  Future<(MapRenderer, _OffscreenTarget)> create() async {
    final target = _OffscreenTarget();
    final renderer = await MapRenderer.create(
      extent: const LogicalExtent(width: 64, height: 64, scaleFactor: 1),
      localIdeographFontFamily: null,
      setUp: (map) => map.setStyleJson({
        'version': 8,
        'sources': <String, Object?>{},
        'layers': [
          {'id': 'background', 'type': 'background'},
        ],
      }),
      createTarget: (_) => target,
    );
    addTearDown(renderer.dispose);
    return (renderer, target);
  }

  /// Waits until the sleeps and wakes asked for so far are settled.
  Future<void> settled(MapRenderer renderer) =>
      renderer.onGpuQueue(() async {});

  test('a failed wake is logged, and the next wake tries again', () async {
    final messages = <MapLogMessage>[];
    MapLibreLog.onMessage = messages.add;
    addTearDown(() => MapLibreLog.onMessage = null);
    final (renderer, target) = await create();

    renderer.setAsleep(asleep: true);
    await settled(renderer);
    expect(renderer.session, isNull);
    expect(target.texturesReleased, 1);

    target.failAttach = true;
    renderer.setAsleep(asleep: false);
    await settled(renderer);
    expect(renderer.session, isNull);
    expect(messages.where((m) => m.severity == MapLogSeverity.error), [
      isA<MapLogMessage>().having(
        (m) => m.message,
        'message',
        contains('the GPU is gone'),
      ),
    ]);
    // The texture it got for the wake is given up again.
    expect(target.texturesRestored, 1);
    expect(target.texturesReleased, 2);

    target.failAttach = false;
    renderer.setAsleep(asleep: false);
    await settled(renderer);
    expect(renderer.session, isNotNull);
    expect(target.attached, 2);
    expect(target.texturesRestored, 2);
  });

  test('the last of several quick calls wins', () async {
    final (renderer, target) = await create();
    renderer
      ..setAsleep(asleep: true)
      ..setAsleep(asleep: false)
      ..setAsleep(asleep: true);
    await settled(renderer);
    expect(renderer.session, isNull);

    renderer
      ..setAsleep(asleep: false)
      ..setAsleep(asleep: true)
      ..setAsleep(asleep: false);
    await settled(renderer);
    expect(renderer.session, isNotNull);
    expect(target.attached, 2);
    expect(target.ended, 1);
  });

  test('a query that a sleep overtakes finds nothing', () async {
    final (renderer, _) = await create();
    final query = renderer.queryRenderedFeatures(
      const RenderedQueryGeometry.point(ScreenPoint(x: 32, y: 32)),
    );
    renderer.setAsleep(asleep: true);
    expect(await query, isEmpty);
    await settled(renderer);
    expect(await renderer.querySession((session) async => session), isNull);
  });

  test('disposes while asleep', () async {
    final (renderer, target) = await create();
    renderer.setAsleep(asleep: true);
    await settled(renderer);
    expect(
      await renderer.queryRenderedFeatures(
        const RenderedQueryGeometry.point(ScreenPoint(x: 32, y: 32)),
      ),
      isEmpty,
    );
    await renderer.dispose();
    expect(target.ended, 1);
    expect(target.disposed, isTrue);
  });
}
