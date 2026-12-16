import 'package:flutter/material.dart';

/// Keep the system scale for normal text and constrain only oversized layouts.
class CompactScreen extends StatelessWidget {
  const CompactScreen({super.key, required this.builder});

  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: size.shortestSide < 400 ? 1.2 : 1.3,
      child: Builder(builder: builder),
    );
  }
}
