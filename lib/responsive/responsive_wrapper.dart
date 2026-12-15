import 'package:flutter/material.dart';

/// Makes every screen look right on any screen size.
///
/// HealthHome screens are designed for phones. On wider screens (tablets,
/// laptops, desktop browsers of any size) the app is shown as a phone-width
/// column in the centre, with a soft background around it, instead of
/// stretching across the whole window. The screens inside also receive the
/// column's width through MediaQuery, so they lay out exactly as on a phone.
class ResponsiveWrapper extends StatelessWidget {
  final Widget child;

  /// Widest the app column gets on large screens.
  static const double maxAppWidth = 520;

  /// Below this width the app uses the whole screen (phones).
  static const double phoneBreakpoint = 600;

  const ResponsiveWrapper({
    super.key,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;

        if (width < phoneBreakpoint || !width.isFinite) {
          return child;
        }

        final mediaQuery = MediaQuery.of(context);
        final appWidth = maxAppWidth;
        final framed = height.isFinite && height >= 500;

        return DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFE6F8FA), Color(0xFFF4F7FB)],
            ),
          ),
          child: Center(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: framed ? 16 : 0),
              child: Container(
                width: appWidth,
                height: framed ? height - 32 : height,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(framed ? 24 : 0),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x1A0F3D44),
                      blurRadius: 30,
                      offset: Offset(0, 10),
                    ),
                  ],
                ),
                child: MediaQuery(
                  // Screens that read the screen width (MediaQuery.sizeOf)
                  // now see the column width, so they use their phone layout.
                  data: mediaQuery.copyWith(
                    size: Size(appWidth, framed ? height - 32 : height),
                    padding: EdgeInsets.zero,
                    viewPadding: EdgeInsets.zero,
                  ),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
