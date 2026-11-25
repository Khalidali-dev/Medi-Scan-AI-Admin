import 'package:flutter/widgets.dart';

/// Lightweight responsive utility defining breakpoints for MediScanAI Clinical Portal.
/// - Mobile: < 650px
/// - Tablet: 650px – 1050px
/// - Desktop: >= 1050px
class Responsive {
  Responsive._();

  static const double mobileBreakpoint = 650.0;
  static const double desktopBreakpoint = 1050.0;

  /// Returns true if the viewport width is strictly less than 650px.
  static bool isMobile(BuildContext context) =>
      MediaQuery.sizeOf(context).width < mobileBreakpoint;

  /// Returns true if the viewport width is between 650px (inclusive) and 1050px (exclusive).
  static bool isTablet(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return width >= mobileBreakpoint && width < desktopBreakpoint;
  }

  /// Returns true if the viewport width is 1050px or greater.
  static bool isDesktop(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= desktopBreakpoint;

  /// Width-based check for [LayoutBuilder] constraints.
  static bool isMobileWidth(double width) => width < mobileBreakpoint;

  /// Width-based check for [LayoutBuilder] constraints.
  static bool isTabletWidth(double width) =>
      width >= mobileBreakpoint && width < desktopBreakpoint;

  /// Width-based check for [LayoutBuilder] constraints.
  static bool isDesktopWidth(double width) => width >= desktopBreakpoint;
}

