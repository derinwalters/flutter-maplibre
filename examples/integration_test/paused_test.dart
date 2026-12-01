import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:maplibre/maplibre.dart';
import 'package:material_ui/material_ui.dart';

import 'shared/test_map.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  runTests();
}

void runTests() {
  group('Paused rendering', () {
    /// Shows the map of [map] again with [options], paused or not.
    Future<void> setPaused(
      TestMap map, {
      required bool paused,
      MapOptions? options,
    }) async {
      await map.tester.pumpWidget(
        MapApp(
          options: options ?? offlineOptions(),
          onEvent: map.events.add,
          paused: paused,
        ),
      );
      await map.waitForEvent<MapEventRenderingChanged>(
        where: (event) => event.paused == paused,
      );
      expect(map.controller.isRenderingPaused, paused);
    }

    testWidgets('keeps the camera and shows changes on resume', (tester) async {
      final map = await pumpMap(tester);
      await setPaused(map, paused: true);

      // A frame demanded before the pause still renders the next update.
      await map.pumpFuture(
        map.controller.moveCamera(const CameraUpdate.position(zoom: 5)),
        reason: 'moving the camera of a paused map',
      );
      await tester.pump(const Duration(milliseconds: 500));

      await map.pumpFuture(
        map.controller.moveCamera(const CameraUpdate.position(zoom: 7)),
        reason: 'moving the camera of a paused map',
      );
      expect(map.controller.getCamera().zoom, closeTo(7, 1e-6));
      await tester.pump(const Duration(seconds: 1));
      expect(
        map.controller.camera!.zoom,
        isNot(closeTo(7, 1e-6)),
        reason: 'a paused map shows no new frame',
      );

      await setPaused(map, paused: false);
      await map.waitForFrame((camera) => (camera.zoom - 7).abs() < 1e-6);
      expect(map.style.layers.map((layer) => layer.id).toList(), [
        'background',
      ]);
    });

    testWidgets('ends a running camera animation at its target', (
      tester,
    ) async {
      final map = await pumpMap(tester);
      final animation = map.controller.animateCamera(
        const CameraUpdate.position(zoom: 2, bearing: 40),
        animation: const CameraAnimation.fly(duration: Duration(seconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await setPaused(map, paused: true);
      await map.pumpFuture(
        animation,
        reason: 'the animation never ended',
        timeout: const Duration(seconds: 5),
      );
      final camera = map.controller.getCamera();
      expect(camera.zoom, closeTo(2, 1e-6));
      expect(camera.bearing, closeTo(40, 1e-6));
    });

    testWidgets('pauses while an IndexedStack hides the map', (tester) async {
      final events = <MapEventRenderingChanged>[];
      Widget app(int index) => MaterialApp(
        home: IndexedStack(
          index: index,
          children: [
            MapLibreMap(
              options: offlineOptions(),
              onRenderingChanged: events.add,
            ),
            const SizedBox(),
          ],
        ),
      );
      await tester.pumpWidget(app(0));
      await tester.pumpWidget(app(1));
      await tester.pump();
      expect(events.map((e) => e.paused), [true]);
      await tester.pumpWidget(app(0));
      await tester.pump();
      expect(events.map((e) => e.paused), [true, false]);
    });

    // A paused map can still be on screen, such as a page of a TabBarView
    // during a swipe, so only the app in the background takes its texture
    // away (background_test.dart).
    testWidgets('keeps its texture and last frame on screen', (tester) async {
      final map = await pumpMap(tester);
      int textureId() => tester
          .widget<Texture>(
            find.descendant(of: map.finder, matching: find.byType(Texture)),
          )
          .textureId;
      // The grey background of the offline style.
      bool grey(List<int> pixel) =>
          pixel.take(3).every((channel) => (channel - 221).abs() <= 8);
      var pixel = await map.pixelAtCenter();
      final deadline = DateTime.now().add(defaultTimeout);
      while (!grey(pixel)) {
        if (DateTime.now().isAfter(deadline)) {
          fail('The map never showed its background, last: $pixel');
        }
        await tester.pump(const Duration(milliseconds: 100));
        pixel = await map.pixelAtCenter();
      }
      final shown = textureId();

      await setPaused(map, paused: true);
      await tester.pump(const Duration(seconds: 1));
      pixel = await map.pixelAtCenter();
      expect(grey(pixel), isTrue, reason: '$pixel');
      expect(textureId(), shown);
    });

    testWidgets('answers queries while paused', (tester) async {
      final options = offlineOptions(zoom: 10);
      final map = await pumpMap(tester, options: options);
      final clusterId = await addCluster(map);
      await setPaused(map, paused: true, options: options);

      final controller = map.controller;
      expect(
        await controller.queryRenderedFeatures(
          .point(map.center),
          layerIds: ['clusters'],
        ),
        isNotEmpty,
      );
      expect(await controller.querySourceFeatures('clustered'), isNotEmpty);
      expect(
        await controller.getClusterChildren('clustered', clusterId),
        isNotEmpty,
      );
      expect(
        await controller.getClusterLeaves('clustered', clusterId),
        hasLength(3),
      );
      expect(
        await controller.getClusterExpansionZoom('clustered', clusterId),
        greaterThan(10),
      );
      await map.pumpFuture(
        controller.dumpDebugLogs(),
        reason: 'dumpDebugLogs never completed',
      );
    });
  }, skip: kIsWeb);
}
