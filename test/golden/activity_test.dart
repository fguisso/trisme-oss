@Tags(['golden'])
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_droid/main.dart';
import 'package:hermes_droid/message_tile.dart';
import 'package:hermes_droid/models.dart';

void main() {
  setUpAll(() async {
    for (final family in ['Roboto', 'monospace']) {
      await (FontLoader(family)..addFont(
            File('test/fonts/Roboto-Regular.ttf')
                .readAsBytes()
                .then((v) => ByteData.sublistView(v)),
          ))
          .load();
    }
    final root = Platform.environment['FLUTTER_ROOT'];
    if (root != null) {
      await (FontLoader('MaterialIcons')..addFont(
            File(
              '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
            ).readAsBytes().then((v) => ByteData.sublistView(v)),
          ))
          .load();
    }
  });
  for (final brightness in Brightness.values) {
    testWidgets(
      'Mixed activity tiles, narrow screen and large text: ${brightness.name}',
      (t) async {
        t.view.physicalSize = const Size(360, 1000);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final activities = <Json>[
          {
            'kind': 'reasoning',
            'output': 'Raciocínio efetivamente recebido.',
            'complete': true,
          },
          {
            'tool_id': 'done',
            'name': 'read_file',
            'args': {'path': 'plano.txt'},
            'output': 'Plano lido.',
            'complete': true,
          },
          {
            'tool_id': 'active',
            'name': 'terminal',
            'args': {'command': 'printf exemplo'},
            'status': 'running',
            'complete': false,
            'progress': {'message': 'Em andamento', 'percent': 50},
          },
          {
            'tool_id': 'failed',
            'name': 'terminal',
            'args': {'command': 'false'},
            'exit_code': 1,
            'complete': true,
          },
          {
            'tool_id': 'stopped',
            'name': 'Pesquisa interrompida',
            'status': 'interrupted',
            'complete': true,
          },
        ];
        await t.pumpWidget(
          MaterialApp(
            theme: trismeTheme(brightness),
            home: MediaQuery(
              data: const MediaQueryData(
                disableAnimations: true,
                textScaler: TextScaler.linear(1.6),
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: ActivityGroup(activities: activities, streaming: true),
                ),
              ),
            ),
          ),
        );
        await t.pump();
        await t.tap(find.text('Pensando'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await expectLater(
          find.byType(Scaffold),
          matchesGoldenFile('activity-mixed-${brightness.name}.png'),
        );
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
