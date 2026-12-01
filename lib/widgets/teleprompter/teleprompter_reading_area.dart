import 'package:flutter/material.dart';

import '../../models/app_settings.dart';
import '../../theme/app_colors.dart';
import '../../utils/constants.dart';

/// 提词器金色阅读区域框（标记当前正在朗读的位置）。
///
/// 主屏与 macOS 扩展镜像屏共用同一套尺寸、边距和位置计算，
/// 确保外屏上的黄色框体与主屏逐行对齐。
class TeleprompterReadingArea extends StatelessWidget {
  const TeleprompterReadingArea({
    super.key,
    required this.settings,
    required this.mirrorMode,
  });

  static const Color readingLineGold = Color(0xFFFDC800);

  final AppSettings settings;
  final bool mirrorMode;

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < LayoutConstants.compactBreakpoint;
    final defaultRatio = isMobile
        ? TeleprompterConstants.readingLineRatioMobile
        : TeleprompterConstants.readingLineRatioDesktop;
    final readingLineY =
        screenHeight *
        (settings.readingLineOffset > 0
            ? settings.readingLineOffset
            : defaultRatio);
    // 每行实际高度 = fontSize * lineHeight（文本） + 4（Padding vertical:2 上下各2px）
    final perLineHeight = settings.fontSize * settings.lineHeight + 4;
    // 阅读区域高度 = 3 行（与原版一致，修正 padding 的影响）
    final areaHeight = perLineHeight * 3 - 2; // 略减2px避免与上下行边界重叠
    // 水平边距计算（与文本层一致）
    final basePadding = isMobile
        ? TeleprompterConstants.mobileHorizontalPadding
        : TeleprompterConstants.desktopHorizontalPadding;
    final extraPadding = screenWidth * settings.paddingX / 100;
    final horizontalPadding = basePadding + extraPadding;

    Widget areaBox = SizedBox(
      height: areaHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 金色边框（与原版 #fdc800 一致）
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(
                  color: readingLineGold.withValues(alpha: 0.9),
                  width: settings.readingAreaBorderWidth,
                ),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          // "Reading Area" 标签
          Positioned(
            top: -10,
            left: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              color: AppColors.teleprompterBgFromSettings(
                settings.teleprompterBgColor,
              ),
              child: Text(
                'READING AREA',
                style: TextStyle(
                  fontSize: 10,
                  color: readingLineGold.withValues(alpha: 0.8),
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (mirrorMode) {
      areaBox = Transform(
        alignment: Alignment.center,
        transform: Matrix4.identity()..setEntry(0, 0, -1.0),
        child: areaBox,
      );
    }

    return IgnorePointer(
      child: Stack(
        children: [
          Positioned(
            top: readingLineY - areaHeight / 2,
            left: horizontalPadding,
            right: horizontalPadding,
            child: areaBox,
          ),
        ],
      ),
    );
  }
}
