import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
    /// Shows the map of [map] again, paused or not.
    Future<void> setPaused(TestMap map, {required bool paused}) async {
      await map.tester.pumpWidget(
        MapApp(
          options: offlineOptions(),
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

    /// A style of one background of [color].
    MapStyle background(String color) => MapStyle.json(
      jsonEncode({
        'version': 8,
        'sources': <String, Object>{},
        'layers': [
          {
            'id': 'background',
            'type': 'background',
            'paint': {'background-color': color},
          },
        ],
      }),
    );

    // A paused map releases its render session and texture, so it shows new
    // frames in a new texture when it resumes.
    testWidgets('shows a change made while paused on screen on resume', (
      tester,
    ) async {
      final map = await pumpMap(
        tester,
        options: MapOptions(style: background('#ff0000')),
      );
      await map.waitForColorAtCenter('red', 0);
      Future<void> show(String color, {required bool paused}) =>
          tester.pumpWidget(
            MapApp(
              options: MapOptions(style: background(color)),
              onEvent: map.events.add,
              paused: paused,
            ),
          );
      await show('#ff0000', paused: true);
      await map.waitForEvent<MapEventRenderingChanged>(
        where: (event) => event.paused,
      );
      await show('#0000ff', paused: true);
      await tester.pump(const Duration(milliseconds: 500));
      await show('#0000ff', paused: false);
      await map.waitForColorAtCenter('blue', 2);
    });

    // So does every map while the app is hidden, which lets iOS freeze it.
    testWidgets('shows its frames on screen again after the app was hidden', (
      tester,
    ) async {
      final map = await pumpMap(
        tester,
        options: MapOptions(style: background('#ff0000')),
      );
      await map.waitForColorAtCenter('red', 0);
      final binding = tester.binding;
      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      // Flutter draws no frame while the app is hidden, so a pump would never
      // return; the map settles asleep meanwhile.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await map.setOptions(MapOptions(style: background('#0000ff')));
      await map.waitForColorAtCenter('blue', 2);
    });

    // The woken map's new session places every label again. It shows them at
    // once: fading them in would show the labels vanish and come back.
    testWidgets('shows its labels at once after the app was hidden', (
      tester,
    ) async {
      final map = await pumpMap(
        tester,
        options: MapOptions(
          style: MapStyle.json(
            jsonEncode({
              'version': 8,
              // Long enough for software renderers to show frames of a fade.
              'transition': {'duration': 2000, 'delay': 0},
              'sources': <String, Object>{},
              'layers': [
                {
                  'id': 'background',
                  'type': 'background',
                  'paint': {'background-color': '#dddddd'},
                },
              ],
            }),
          ),
          initCamera: const CameraUpdate.position(
            center: Geographic(lon: 0, lat: 0),
            zoom: 4.9,
          ),
        ),
      );
      await map.waitForEvent<MapEventIdle>();
      final bytes = (await rootBundle.load('assets/images/marker.png')).buffer
          .asUint8List();
      await map.style.addImage('marker', bytes);
      // Two icons about 51 pixels wide, 75 pixels apart at zoom 4.9, where
      // both show. At zoom 4, 40 pixels apart, the top one hides the one at
      // the center.
      for (final (id, lon) in [('below', 0.0), ('above', 1.76)]) {
        await map.style.sources.add(
          GeoJsonSource.data(
            id: id,
            data: featureCollection([
              Feature(geometry: Point(Geographic(lon: lon, lat: 0))),
            ]),
          ),
        );
        await map.style.layers.add(
          SymbolStyleLayer(
            id: id,
            sourceId: id,
            iconImage: const .literal('marker'),
            iconSize: const .literal(0.1),
          ),
        );
      }

      // The icon is red, with green 57, over the grey background, with green
      // 221; a fading icon blends the two.
      bool icon(List<int> pixel) => pixel[0] >= 150 && pixel[1] <= 70;
      bool fading(List<int> pixel) =>
          pixel[0] >= 150 && pixel[1] > 70 && pixel[1] < 215;
      String kind(List<int> pixel) => icon(pixel)
          ? 'I'
          : fading(pixel)
          ? 'f'
          : pixel.take(3).every((c) => c >= 215 && c <= 230)
          ? 'g'
          : '?';
      bool grey(List<int> pixel) => pixel[1] >= 215;
      Future<List<List<int>>> framesUntil(bool Function(List<int>) done) async {
        final frames = <List<int>>[];
        final deadline = DateTime.now().add(defaultTimeout);
        while (frames.isEmpty || !done(frames.last)) {
          if (DateTime.now().isAfter(deadline)) {
            fail('The center never changed, frames: $frames');
          }
          await tester.pump(const Duration(milliseconds: 16));
          frames.add(await map.pixelAtCenter());
        }
        return frames;
      }

      Future<List<List<int>>> framesUntilIcon() => framesUntil(icon);

      await framesUntilIcon();
      final binding = tester.binding;
      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      // Flutter draws no frame while the app is hidden, so a pump would never
      // return; the map settles asleep meanwhile.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final resumed = DateTime.now();
      final events = map.events.length;
      binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final frames = await framesUntilIcon();
      debugPrint(
        'woken: ${frames.map(kind).join()} in '
        '${DateTime.now().difference(resumed).inMilliseconds} ms',
      );
      expect(frames.where(fading), isEmpty, reason: '$frames');

      // Placement transitions are on again from the woken map's first idle:
      // the icon fades out when a zoom hides it, and in when it shows again.
      // The zooms load no tile, whose symbols would show at once.
      await map.waitForEvent<MapEventIdle>(since: events);
      await map.controller.moveCamera(const CameraUpdate.position(zoom: 4));
      final hiding = await framesUntil(grey);
      await map.controller.moveCamera(const CameraUpdate.position(zoom: 4.9));
      final showing = await framesUntilIcon();
      expect(
        [...hiding, ...showing].where(fading),
        isNotEmpty,
        reason: '$hiding $showing',
      );
    });
  }, skip: kIsWeb);
}
