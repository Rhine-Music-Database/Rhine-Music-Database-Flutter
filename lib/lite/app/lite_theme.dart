// [file] lite_theme.dart - 区块索引: [palette] [physics] [behavior]
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

// [theme] 色值与 Full 竖屏对齐；Lite 独立实现，不导入 HUD。
class LitePalette {
  const LitePalette(this.paper, this.ink, this.muted, this.line, this.surface);

  static const Color amber = Color(0xffc79b39);
  static const LitePalette light = LitePalette(
    Color(0xffeeece4),
    Color(0xff151c17),
    Color(0xff676e63),
    Color(0xffbdbfb3),
    Color(0xffe8e6dc),
  );
  static const LitePalette dark = LitePalette(
    Color(0xff131c18),
    Color(0xffeceee2),
    Color(0xffa1ad99),
    Color(0xff3b473d),
    Color(0xff202a23),
  );

  final Color paper;
  final Color ink;
  final Color muted;
  final Color line;
  final Color surface;

  static LitePalette of(BuildContext context) =>
      Theme.brightnessOf(context) == Brightness.dark ? dark : light;

  ThemeData theme(Brightness brightness) => ThemeData(
    brightness: brightness,
    fontFamily: 'RhineMiSansLite',
    scaffoldBackgroundColor: paper,
    dividerColor: line,
    splashFactory: NoSplash.splashFactory,
    visualDensity: VisualDensity.standard,
    textTheme: Typography.material2021(platform: TargetPlatform.android).white
        .apply(
          bodyColor: ink,
          displayColor: ink,
          fontFamily: 'RhineMiSansLite',
        ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      barrierColor: const Color(0xb3000000),
      elevation: 0,
      shape: const RoundedRectangleBorder(),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: surface,
      contentTextStyle: TextStyle(color: ink, fontFamily: 'RhineMiSansLite'),
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        side: BorderSide(color: amber, width: .8),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: ink,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
        shape: const RoundedRectangleBorder(),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: amber,
        foregroundColor: paper,
        elevation: 0,
        shape: const RoundedRectangleBorder(),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: BorderSide(color: line, width: .8),
        shape: const RoundedRectangleBorder(),
      ),
    ),
    colorScheme: ColorScheme.fromSeed(seedColor: amber, brightness: brightness)
        .copyWith(
          primary: ink,
          onPrimary: paper,
          surface: paper,
          onSurface: ink,
          onSurfaceVariant: muted,
          outline: line,
        ),
  );
}

// [physics] 边界阻尼系数为默认的四分之一，阻力约为默认 Bouncing 的四倍。
class LiteScrollPhysics extends BouncingScrollPhysics {
  const LiteScrollPhysics({super.decelerationRate, super.parent});

  @override
  LiteScrollPhysics applyTo(ScrollPhysics? ancestor) => LiteScrollPhysics(
    decelerationRate: decelerationRate,
    parent: buildParent(ancestor),
  );

  @override
  double frictionFactor(double overscrollFraction) =>
      super.frictionFactor(overscrollFraction) * .25;
}

class LiteScrollBehavior extends MaterialScrollBehavior {
  const LiteScrollBehavior();

  /// 行动模式在所有平台（含 Linux 桌面）都要能用鼠标/触控笔按住拖动滚动。
  /// Flutter 默认只给触屏类设备开拖动，桌面鼠标按下会被当成"只能滚轮"，
  /// 表现就是按住列表/播放条移动不动。这里显式放开 tap 之外的所有指针类型；
  /// 点击仍由 InkWell/GestureDetector 的 tap 识别器接收，不会因为放开拖动而
  /// 丢掉单击。
  @override
  Set<PointerDeviceKind> get dragDevices => <PointerDeviceKind>{
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.unknown,
  };

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const LiteScrollPhysics(parent: AlwaysScrollableScrollPhysics());
}
