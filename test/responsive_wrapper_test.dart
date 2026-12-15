import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:healthhome/responsive/responsive_wrapper.dart';

void main() {
  const widths = <double>[
    320, 360, 375, 390, 412, 430, 600, 768, 834, 1024,
    1280, 1366, 1440, 1600, 1920,
  ];

  testWidgets('phones use the full width; larger screens show a centred phone-width app',
      (tester) async {
    for (final width in widths) {
      await tester.binding.setSurfaceSize(Size(width, 900));
      late double reportedWidth;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ResponsiveWrapper(
              child: Builder(
                builder: (context) {
                  reportedWidth = MediaQuery.sizeOf(context).width;
                  return const SizedBox.expand(
                    key: ValueKey('responsive-content'),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull, reason: 'width: $width');
      final contentSize = tester.getSize(
        find.byKey(const ValueKey('responsive-content')),
      );
      final expected = width < ResponsiveWrapper.phoneBreakpoint
          ? width
          : ResponsiveWrapper.maxAppWidth;
      expect(contentSize.width, expected, reason: 'width: $width');
      expect(reportedWidth, expected, reason: 'MediaQuery width: $width');
    }

    await tester.binding.setSurfaceSize(null);
  });
}
