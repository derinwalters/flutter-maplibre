import 'dart:convert';
import 'dart:ui' as ui;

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

/// A style with a background of [color], and a circle away from the center
/// that a feature query finds while the map has its renderer.
MapStyle _style(String color) => MapStyle.json(
  jsonEncode({
    'version': 8,
    'sources': {
      'marker': {
        'type': 'geojson',
        'data': {
          'type': 'Point',
          'coordinates': [30, 0],
        },
      },
    },
    'layers': [
      {
        'id': 'background',
        'type': 'background',
        'paint': {'background-color': color},
      },
      {'id': 'marker', 'type': 'circle', 'source': 'marker'},
    ],
  }),
);

/// Hides the app, as the platform reports it when the app goes to the
/// background. Flutter draws no frame until [_showApp], so a pump would
/// never return meanwhile.
void _hideApp(WidgetTester tester) => tester.binding
  ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
  ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);

/// Shows the app again after [_hideApp].
void _showApp(WidgetTester tester) => tester.binding
  ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
  ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);

/// Runs [body] while the app is hidden, and shows it again after.
Future<void> _whileHidden(
  WidgetTester tester,
  Future<void> Function() body,
) async {
  _hideApp(tester);
  try {
    await body();
  } finally {
    _showApp(tester);
  }
}

/// Waits in real time, as Flutter draws no frame while the app is hidden,
/// until a query of the layer [layerId] in the whole map finds nothing: the
/// map released its renderer.
Future<void> _waitForSleep(TestMap map, String layerId) async {
  final deadline = DateTime.now().add(defaultTimeout);
  while ((await map.controller.queryRenderedFeatures(
    const .viewport(),
    layerIds: [layerId],
  )).isNotEmpty) {
    if (DateTime.now().isAfter(deadline)) fail('The map never slept.');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

/// A PNG image of a red square of 48 pixels.
Future<Uint8List> _redSquare() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    const ui.Rect.fromLTWH(0, 0, 48, 48),
    ui.Paint()..color = const ui.Color(0xffff0000),
  );
  final image = await recorder.endRecording().toImage(48, 48);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return Uint8List.sublistView(data!);
  } finally {
    image.dispose();
  }
}

void runTests() {
  group('In the background', () {
    /// Shows the map of [map] again with a background of [color], paused or
    /// not.
    Future<void> show(
      TestMap map,
      String color, {
      required bool paused,
      MapEventCallback<MapEventRenderFrame>? onRenderFrame,
    }) => map.tester.pumpWidget(
      MapApp(
        options: MapOptions(style: _style(color)),
        onEvent: map.events.add,
        onRenderFrame: onRenderFrame,
        paused: paused,
      ),
    );

    testWidgets('renders again when the app comes back', (tester) async {
      final map = await pumpMap(
        tester,
        options: MapOptions(style: _style('#ff0000')),
      );
      await map.waitForColorAtCenter('red', 0);
      await _whileHidden(tester, () => _waitForSleep(map, 'marker'));
      await map.setOptions(MapOptions(style: _style('#0000ff')));
      await map.waitForColorAtCenter('blue', 2);
    });

    // Its texture holds no frame of the new session, which a paused map
    // still on screen must show.
    testWidgets('a paused map on screen shows the map when the app comes '
        'back, and stays paused', (tester) async {
      final frames = <MapEventRenderFrame>[];
      final map = await pumpMap(
        tester,
        options: MapOptions(style: _style('#ff0000')),
        onRenderFrame: frames.add,
      );
      await map.waitForColorAtCenter('red', 0);
      await show(map, '#ff0000', paused: true, onRenderFrame: frames.add);
      await map.waitForEvent<MapEventRenderingChanged>(
        where: (event) => event.paused,
      );
      await _whileHidden(tester, () => _waitForSleep(map, 'marker'));
      final woken = frames.length;
      await map.waitForColorAtCenter('red', 0);
      expect(map.controller.isRenderingPaused, isTrue);

      // The woken map renders until its first complete frame, and a change
      // after it waits for the resume.
      await map.pumpUntil(
        () => frames.skip(woken).any((frame) => frame.fullyRendered ?? false),
        reason: () => 'The woken map never rendered a complete frame.',
      );
      await show(map, '#0000ff', paused: true, onRenderFrame: frames.add);
      await tester.pump(const Duration(seconds: 1));
      final pixel = await map.pixelAtCenter();
      expect(pixel[0] >= 200 && pixel[2] <= 50, isTrue, reason: '$pixel');
      await show(map, '#0000ff', paused: false);
      await map.waitForColorAtCenter('blue', 2);
    });

    testWidgets('finds no features while the app is in the background', (
      tester,
    ) async {
      final map = await pumpMap(tester, options: offlineOptions(zoom: 10));
      final clusterId = await addCluster(map);
      final controller = map.controller;
      await _whileHidden(tester, () async {
        await _waitForSleep(map, 'clusters');
        expect(await controller.querySourceFeatures('clustered'), isEmpty);
        expect(
          await controller.getClusterChildren('clustered', clusterId),
          isEmpty,
        );
        expect(
          await controller.getClusterLeaves('clustered', clusterId),
          isEmpty,
        );
        await expectLater(
          controller.getClusterExpansionZoom('clustered', clusterId),
          throwsStateError,
        );
        await controller.dumpDebugLogs();
      });

      final features = await map.waitForFeatures(
        map.center,
        (features) => features.isNotEmpty,
        layerIds: ['clusters'],
      );
      final cluster = features.firstWhere(
        (feature) => feature.properties['cluster'] == true,
      );
      final clusterIdAwake = (cluster.properties['cluster_id']! as num).toInt();
      expect(
        await controller.getClusterLeaves('clustered', clusterIdAwake),
        hasLength(3),
      );
    });

    testWidgets('disposes a map while the app is in the background', (
      tester,
    ) async {
      final map = await pumpMap(
        tester,
        options: MapOptions(style: _style('#ff0000')),
      );
      await _whileHidden(tester, () async {
        await _waitForSleep(map, 'marker');
        // Flutter draws no frame while the app is hidden, so the test forces
        // the one that removes the map.
        final removed = tester.pumpWidget(const SizedBox());
        tester.binding.scheduleForcedFrame();
        await removed;
      });
      final next = await pumpMap(
        tester,
        options: MapOptions(style: _style('#0000ff')),
      );
      await next.waitForColorAtCenter('blue', 2);
    });

    testWidgets('ends awake and rendering after quick changes', (tester) async {
      final map = await pumpMap(
        tester,
        options: MapOptions(style: _style('#ff0000')),
      );
      // Waits of different lengths let some of the sleeps and wakes run, and
      // some not.
      for (var i = 0; i < 4; i++) {
        _hideApp(tester);
        await Future<void>.delayed(Duration(milliseconds: 15 * i));
        _showApp(tester);
        await Future<void>.delayed(Duration(milliseconds: 15 * (3 - i)));
      }
      for (final paused in [true, false, true]) {
        await show(map, '#ff0000', paused: paused);
      }
      _hideApp(tester);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      _showApp(tester);
      _hideApp(tester);
      _showApp(tester);
      await show(map, '#ff0000', paused: false);

      await show(map, '#0000ff', paused: false);
      await map.waitForColorAtCenter('blue', 2);
      expect(map.controller.isRenderingPaused, isFalse);
    });

    // The woken map's new session places every label again, see
    // `ffi-gaps.md`. It shows them with the rest of the map: fading them in
    // would show the labels vanish and come back.
    testWidgets('shows its labels at once when the app comes back', (
      tester,
    ) async {
      final map = await pumpMap(
        tester,
        options: MapOptions(
          style: MapStyle.json(
            jsonEncode({
              'version': 8,
              // The first labels show at once.
              'transition': {'duration': 0, 'delay': 0},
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
      final square = await tester.runAsync(_redSquare);
      await map.style.addImage('square', square!);
      // Two squares of 48 pixels, 75 pixels apart at zoom 4.9, where both
      // show. At zoom 4, 40 pixels apart, the top one hides the one at the
      // center.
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
            iconImage: const .literal('square'),
          ),
        );
      }

      // The center shows the red square, the grey background, or a blend of
      // the two while the square fades.
      bool isSquare(List<int> pixel) =>
          pixel[0] >= 200 && pixel[1] <= 30 && pixel[2] <= 30;
      bool isGrey(List<int> pixel) =>
          pixel.take(3).every((channel) => (channel - 221).abs() <= 8);
      bool isFading(List<int> pixel) =>
          pixel[0] >= 215 && pixel[1] > 30 && pixel[1] < 213;
      String kind(List<int> pixel) => isSquare(pixel)
          ? 'S'
          : isGrey(pixel)
          ? 'g'
          : isFading(pixel)
          ? 'f'
          : '?';
      Future<List<List<int>>> samplesUntil(
        bool Function(List<int> pixel) done,
      ) async {
        final samples = <List<int>>[];
        final deadline = DateTime.now().add(defaultTimeout);
        while (samples.isEmpty || !done(samples.last)) {
          if (DateTime.now().isAfter(deadline)) {
            fail('Timed out, centers: ${samples.map(kind).join()} $samples');
          }
          await tester.pump(const Duration(milliseconds: 100));
          samples.add(await map.pixelAtCenter());
        }
        return samples;
      }

      await samplesUntil(isSquare);
      // A fade that lasts long enough to be seen on slow renderers.
      map.style.transition = const StyleTransition(
        duration: Duration(seconds: 5),
      );
      await _whileHidden(tester, () => _waitForSleep(map, 'below'));
      final events = map.events.length;
      final woken = await samplesUntil(isSquare);
      expect(
        woken.where(isFading),
        isEmpty,
        reason: 'centers: ${woken.map(kind).join()} $woken',
      );

      // Placement transitions are on again from the woken map's first idle:
      // the square fades out when a zoom hides it. The zoom loads no tile,
      // whose symbols would show at once.
      await map.waitForEvent<MapEventIdle>(since: events);
      await map.controller.moveCamera(const CameraUpdate.position(zoom: 4));
      final hiding = await samplesUntil(isGrey);
      expect(
        hiding.where(isFading),
        isNotEmpty,
        reason: 'centers: ${hiding.map(kind).join()} $hiding',
      );
    });
  }, skip: kIsWeb);
}
