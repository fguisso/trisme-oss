import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter_test/flutter_test.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final comparator = goldenFileComparator;
  if (Platform.isMacOS &&
      Platform.environment['CI'] == 'true' &&
      comparator is LocalFileComparator) {
    goldenFileComparator = _CiGoldenComparator(
      comparator.basedir.resolve('flutter_test_config.dart'),
    );
  }
  await testMain();
}

class _CiGoldenComparator extends LocalFileComparator {
  _CiGoldenComparator(super.testFile);

  // The hosted macOS runner differs from the reference renderer by up to 0.27%.
  static const double _maxChangedPixelFraction = 0.003;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    try {
      if (result.diffPercent <= _maxChangedPixelFraction) {
        return true;
      }
      throw FlutterError(await generateFailureOutput(result, golden, basedir));
    } finally {
      result.dispose();
    }
  }
}
