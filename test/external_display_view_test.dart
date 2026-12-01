import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:storm_teleprompter_plus/models/app_settings.dart';
import 'package:storm_teleprompter_plus/widgets/teleprompter/external_display_view.dart';
import 'package:storm_teleprompter_plus/widgets/teleprompter/teleprompter_reading_area.dart';
import 'package:storm_teleprompter_plus/widgets/teleprompter/teleprompter_text_layer.dart';

const _sourceSize = Size(960, 540);
const _channel = MethodChannel('storm_teleprompter/external_display');
final _script = List.generate(80, (i) => '第$i行：保留主屏换行和文字位置。').join('\n');
const _settings = AppSettings(fontSize: 34);

Map<Object?, Object?> _update({
  required double offset,
  int index = -1,
  Size size = _sourceSize,
  AppSettings? settings,
}) => {
  'viewport': {
    'width': size.width,
    'height': size.height,
    'offset': offset,
    'index': index,
  },
  if (settings != null)
    'configuration': {
      'content': _script,
      'settings': settings.toTeleprompterMap()..remove('mirrorMode'),
    },
};

void main() {
  testWidgets('外屏只做水平镜像，不因屏幕宽高比改变正文排版', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    final methods = <String>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      methods.add(call.method);
      return null;
    });
    addTearDown(() => _channel.setMethodCallHandler(null));
    await runExternalDisplay();
    expect(methods, ['ready']);
    final layerFinder = find.byType(TeleprompterTextLayer);

    Future<void> send(Map<Object?, Object?> payload) async {
      final response = await messenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(MethodCall('update', payload)),
        null,
      );
      expect(_channel.codec.decodeEnvelope(response!), isNull);
    }

    await send(_update(offset: 0));
    await tester.pump();
    expect(layerFinder, findsNothing);

    await send(_update(offset: 0, settings: _settings));
    await tester.pumpAndSettle();
    final layer = tester.renderObject<RenderBox>(layerFinder);
    expect(layer.size, _sourceSize);
    expect(layer.localToGlobal(Offset.zero), const Offset(0, 40));
    expect(
      layer.localToGlobal(const Offset(960, 540)),
      const Offset(1280, 760),
    );
    final horizontal = tester.widget<Transform>(
      find.descendant(of: layerFinder, matching: find.byType(Transform)).first,
    );
    expect(horizontal.transform.entry(0, 0), -1);
    expect(horizontal.transform.entry(1, 1), 1);
    expect(horizontal.transform.entry(0, 1), 0);
    expect(horizontal.transform.entry(1, 0), 0);

    tester.view.physicalSize = const Size(720, 900);
    await tester.pumpAndSettle();
    expect(layer.size, _sourceSize);
    expect(layer.localToGlobal(Offset.zero), const Offset(0, 247.5));
    expect(
      layer.localToGlobal(const Offset(960, 540)),
      const Offset(720, 652.5),
    );
  });

  testWidgets('外屏逐次跟随主屏上下位移，游标和样式更新不触发独立跳转', (tester) async {
    final display = ExternalDisplayState()
      ..update(_update(offset: 170, settings: _settings));
    addTearDown(display.dispose);
    await tester.pumpWidget(
      MaterialApp(home: ExternalDisplayView(display: display)),
    );
    await tester.pumpAndSettle();
    final layerFinder = find.byType(TeleprompterTextLayer);
    final controller = tester
        .widget<TeleprompterTextLayer>(layerFinder)
        .scrollController;
    expect(controller.offset, 170);

    display.update(_update(offset: 325));
    await tester.pumpAndSettle();
    expect(controller.offset, 325);
    display.update(_update(offset: 94, index: _script.length - 2));
    await tester.pumpAndSettle();
    expect(controller.offset, 94);

    final initialLines = tester
        .widget<TeleprompterTextLayer>(layerFinder)
        .lines;
    display.update(
      _update(
        offset: 115,
        index: _script.length - 2,
        size: const Size(780, 500),
        settings: _settings.copyWith(fontSize: 49, mirrorMode: true),
      ),
    );
    await tester.pumpAndSettle();
    final updated = tester.widget<TeleprompterTextLayer>(layerFinder);
    expect(updated.lines, same(initialLines));
    expect(updated.fontSize, 49);
    expect(updated.mirrorMode, isTrue);
    expect(tester.getSize(layerFinder), const Size(780, 500));
    expect(controller.offset, 115);
    await tester.drag(layerFinder, const Offset(0, -120), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(controller.offset, 115);
  });

  testWidgets('外屏显示水平镜像的黄色阅读区域框，匀速滚动模式隐藏', (tester) async {
    final display = ExternalDisplayState()
      ..update(_update(offset: 0, settings: _settings));
    addTearDown(display.dispose);
    await tester.pumpWidget(
      MaterialApp(home: ExternalDisplayView(display: display)),
    );
    await tester.pumpAndSettle();

    final areaFinder = find.byType(TeleprompterReadingArea);
    expect(areaFinder, findsOneWidget);
    expect(find.text('READING AREA'), findsOneWidget);

    final mirrorTransform = tester.widget<Transform>(
      find.descendant(of: areaFinder, matching: find.byType(Transform)).first,
    );
    expect(mirrorTransform.transform.entry(0, 0), -1);
    expect(mirrorTransform.transform.entry(1, 1), 1);

    display.update(
      _update(
        offset: 0,
        settings: _settings.copyWith(
          scrollMode: ScrollMode.auto,
          autoScrollMode: AutoScrollMode.continuous,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(areaFinder, findsNothing);
  });
}
