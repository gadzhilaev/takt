import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:takt_mobile/shared/widgets/compact_screen.dart';

void main() {
  for (final (width, scale, expected) in [
    (320.0, 1.0, 1.0),
    (375.0, 2.4, 1.2),
    (430.0, 2.4, 1.3),
  ]) {
    testWidgets('Масштаб экрана $width при $scale', (tester) async {
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(
            size: Size(width, 800),
            textScaler: TextScaler.linear(scale),
          ),
          child: CompactScreen(
            builder: (context) {
              expect(
                MediaQuery.textScalerOf(context).scale(16),
                closeTo(16 * expected, 0.01),
              );
              return const SizedBox();
            },
          ),
        ),
      );
    });
  }
}
