import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../models/app_settings.dart';
import '../../models/script_character.dart';
import '../../services/text_parser.dart';
import '../../theme/app_colors.dart';
import 'teleprompter_reading_area.dart';
import 'teleprompter_text_layer.dart';

const _channel = MethodChannel('storm_teleprompter/external_display');

/// 第二个 Flutter 引擎只显示稿件，不启动后端、语音或独立播放。
Future<void> runExternalDisplay() async {
  WidgetsFlutterBinding.ensureInitialized();
  final display = ExternalDisplayState();
  _channel.setMethodCallHandler((call) async {
    if (call.method != 'update') throw MissingPluginException(call.method);
    if (call.arguments case final Map<Object?, Object?> update) {
      display.update(update);
    }
  });
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: ExternalDisplayView(display: display),
    ),
  );
  await _channel.invokeMethod<void>('ready');
}

/// 保存主屏推送的稿件配置与最新视口；位移更新不重复解析稿件。
class ExternalDisplayState extends ChangeNotifier {
  String? _content;
  List<ScriptLine> _lines = const [];
  _ExternalDisplayFrame? _frame;

  void update(Map<Object?, Object?> update) {
    final viewport = update['viewport'];
    if (viewport is! Map<Object?, Object?>) return;
    final width = (viewport['width'] as num?)?.toDouble();
    final height = (viewport['height'] as num?)?.toDouble();
    final offset = (viewport['offset'] as num?)?.toDouble();
    final index = viewport['index'] as int?;
    if (width == null ||
        !width.isFinite ||
        width <= 0 ||
        height == null ||
        !height.isFinite ||
        height <= 0 ||
        offset == null ||
        !offset.isFinite ||
        index == null) {
      return;
    }

    var settings = _frame?.settings;
    if (update['configuration'] case final Map<Object?, Object?> config) {
      final content = config['content'];
      final encodedSettings = config['settings'];
      if (content is! String || encodedSettings is! Map<Object?, Object?>) {
        return;
      }
      settings = AppSettings.fromJson(encodedSettings.cast<String, dynamic>());
      if (_content != content) {
        _lines = TextParser.isHtml(content)
            ? TextParser.parse(content)
            : TextParser.parsePlainText(content);
        _content = content;
      }
    }
    if (settings == null) return;

    _frame = _ExternalDisplayFrame(
      size: Size(width, height),
      offset: offset,
      index: index,
      settings: settings,
      lines: _lines,
    );
    notifyListeners();
  }
}

class _ExternalDisplayFrame {
  const _ExternalDisplayFrame({
    required this.size,
    required this.offset,
    required this.index,
    required this.settings,
    required this.lines,
  });

  final Size size;
  final double offset;
  final int index;
  final AppSettings settings;
  final List<ScriptLine> lines;

  bool hasSameLayoutAs(_ExternalDisplayFrame other) =>
      size == other.size &&
      identical(settings, other.settings) &&
      identical(lines, other.lines);
}

/// 使用主屏的逻辑尺寸和排版，在外屏上等比缩放并水平翻转。
class ExternalDisplayView extends StatefulWidget {
  const ExternalDisplayView({super.key, required this.display});

  final ExternalDisplayState display;

  @override
  State<ExternalDisplayView> createState() => _ExternalDisplayViewState();
}

class _ExternalDisplayViewState extends State<ExternalDisplayView> {
  final _controller = ScrollController(keepScrollOffset: false);
  _ExternalDisplayFrame? _renderedFrame;
  bool _offsetScheduled = false;

  @override
  void initState() {
    super.initState();
    widget.display.addListener(_displayChanged);
    if (widget.display._frame != null) _scheduleOffset();
  }

  @override
  void didUpdateWidget(ExternalDisplayView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.display == widget.display) return;
    oldWidget.display.removeListener(_displayChanged);
    widget.display.addListener(_displayChanged);
    _scheduleOffset();
  }

  @override
  void dispose() {
    widget.display.removeListener(_displayChanged);
    _controller.dispose();
    super.dispose();
  }

  void _displayChanged() {
    final frame = widget.display._frame;
    if (frame == null) return;
    final rendered = _renderedFrame;
    final layoutChanged = rendered == null || !frame.hasSameLayoutAs(rendered);
    if (layoutChanged ||
        (!frame.settings.isContinuousScroll && frame.index != rendered.index)) {
      setState(() {});
    }
    if (layoutChanged ||
        _offsetScheduled ||
        SchedulerBinding.instance.schedulerPhase != SchedulerPhase.idle) {
      _scheduleOffset();
    } else {
      _applyOffset();
    }
  }

  void _scheduleOffset() {
    if (_offsetScheduled) return;
    _offsetScheduled = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _offsetScheduled = false;
      if (mounted) _applyOffset();
    });
    binding.ensureVisualUpdate();
  }

  void _applyOffset() {
    final frame = widget.display._frame;
    if (frame == null || !_controller.hasClients) return;
    final position = _controller.position;
    if (!position.hasContentDimensions) return;
    final target = frame.offset
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (position.pixels != target) _controller.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final frame = widget.display._frame;
    _renderedFrame = frame;
    if (frame == null) return const ColoredBox(color: Colors.black);
    final settings = frame.settings;
    return Scaffold(
      backgroundColor: Colors.black,
      body: IgnorePointer(
        child: SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox.fromSize(
              size: frame.size,
              child: ClipRect(
                child: ColoredBox(
                  color: AppColors.teleprompterBgFromSettings(
                    settings.teleprompterBgColor,
                  ),
                  child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(size: frame.size),
                    child: Stack(
                      children: [
                        TeleprompterTextLayer(
                          scrollController: _controller,
                          lines: frame.lines,
                          currentIndex: frame.index,
                          fontSize: settings.fontSize,
                          lineHeight: settings.lineHeight,
                          mirrorMode: true,
                          continuous: settings.isContinuousScroll,
                          followsExternalViewport: true,
                          paddingX: settings.paddingX,
                          readingLineOffset: settings.readingLineOffset,
                          physics: const NeverScrollableScrollPhysics(),
                          teleprompterFontFamily:
                              settings.teleprompterFontFamily,
                          grayReadChars: settings.grayReadChars,
                          textColor: settings.textColor,
                          letterSpacing: settings.letterSpacing,
                          highlightCurrentChar: settings.highlightCurrentChar,
                          defaultBold: settings.defaultBold,
                          underlineCurrentChar: settings.underlineCurrentChar,
                        ),
                        if (!settings.isContinuousScroll)
                          Positioned.fill(
                            child: TeleprompterReadingArea(
                              settings: settings,
                              mirrorMode: true,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
