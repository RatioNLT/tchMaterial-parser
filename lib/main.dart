import 'dart:async';

import 'package:flutter/material.dart';

import 'core/app_state.dart';
import 'ui/home_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TchMaterialApp());
}

class TchMaterialApp extends StatefulWidget {
  const TchMaterialApp({super.key});

  @override
  State<TchMaterialApp> createState() => _TchMaterialAppState();
}

class _TchMaterialAppState extends State<TchMaterialApp> {
  final AppState _state = AppState();

  @override
  void initState() {
    super.initState();
    unawaited(_state.initialize());
  }

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _state,
      builder: (context, _) {
        return MaterialApp(
          title: '国家中小学智慧教育平台 资源下载工具',
          debugShowCheckedModeBanner: false,
          themeMode: _state.themeMode,
          theme: _buildTheme(Brightness.light),
          darkTheme: _buildTheme(Brightness.dark, oled: _state.isOled),
          home: HomePage(state: _state),
        );
      },
    );
  }

  ThemeData _buildTheme(Brightness brightness, {bool oled = false}) {
    // 与原工具一致的强调色（#2f60d8）
    const seed = Color(0xFF2F60D8);
    var scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
    if (oled) {
      // OLED 屏：纯黑底 + 近黑卡片，尽量少点亮像素
      scheme = scheme.copyWith(
        surface: const Color(0xFF000000),
        surfaceContainerLowest: const Color(0xFF000000),
        surfaceContainerLow: const Color(0xFF060606),
        surfaceContainer: const Color(0xFF0B0B0B),
        surfaceContainerHigh: const Color(0xFF121212),
        surfaceContainerHighest: const Color(0xFF1A1A1A),
      );
    }
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: oled ? const Color(0xFF000000) : null,
      visualDensity: VisualDensity.standard,
      fontFamilyFallback: const <String>[
        'Microsoft YaHei UI',
        '微软雅黑',
        'PingFang SC',
        'Noto Sans CJK SC',
        'WenQuanYi Zen Hei',
      ],
      inputDecorationTheme: const InputDecorationTheme(
        isDense: true,
        border: OutlineInputBorder(),
      ),
    );
  }
}
