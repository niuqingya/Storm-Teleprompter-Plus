import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:storm_teleprompter_plus/models/article.dart';
import 'package:storm_teleprompter_plus/pages/teleprompter_page.dart';
import 'package:storm_teleprompter_plus/providers/article_provider.dart';
import 'package:storm_teleprompter_plus/providers/connection_provider.dart';
import 'package:storm_teleprompter_plus/providers/settings_provider.dart';
import 'package:storm_teleprompter_plus/providers/teleprompter_provider.dart';
import 'package:storm_teleprompter_plus/widgets/teleprompter/teleprompter_text_layer.dart';

const _channel = MethodChannel('storm_teleprompter/external_display');
const _windowManager = MethodChannel('window_manager');
const _macOS = TargetPlatformVariant({TargetPlatform.macOS});
const _otherPlatforms = TargetPlatformVariant({
  TargetPlatform.iOS,
  TargetPlatform.windows,
});
const _openTooltip = '打开外屏镜像';
const _closeTooltip = '关闭外屏镜像';
const _noDisplayMessage = '未检测到扩展显示器。请在 macOS「显示器」设置中将外屏设为扩展显示。';
const _disconnectedMessage = '扩展显示器已断开或不再可用，已关闭外屏镜像。';

void main() {
  testWidgets('只有 macOS 提词页显示外屏镜像入口', (tester) async {
    final page = await _mountPage(tester);
    expect(find.byTooltip(_openTooltip), findsNothing);
    expect(find.byTooltip(_closeTooltip), findsNothing);
    expect(page.calls, isEmpty);
  }, variant: _otherPlatforms);

  testWidgets('外屏打开时主屏正常显示，双向滚动只同步视口，关闭恢复原设置', (tester) async {
    final page = await _mountPage(tester, storedMirrorMode: true);
    expect(_textLayer(tester).mirrorMode, isTrue);
    expect(page.settings.mergedSettings.mirrorMode, isTrue);
    final originalSettings = page.settings.articleOverrides;

    await tester.tap(find.byTooltip(_openTooltip));
    await tester.pumpAndSettle();
    expect(find.byTooltip(_closeTooltip), findsOneWidget);
    expect(page.calls.where((call) => call.method == 'open'), hasLength(1));
    expect(_textLayer(tester).mirrorMode, isFalse);
    expect(page.settings.articleOverrides, originalSettings);

    final layer = _textLayer(tester);
    final controller = layer.scrollController;
    expect(layer.isPlaying, isFalse);
    expect(layer.continuous, isTrue);
    final initialUpdates = page.updatesAfter(0);
    expect(initialUpdates, isNotEmpty);
    expect(initialUpdates.first['configuration'], isA<Map>());
    expect(
      _viewportOffset(initialUpdates.first),
      closeTo(controller.offset, 1),
    );

    final initialOffset = controller.offset;
    final afterOpen = page.calls.length;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -280));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(initialOffset));
    final lowerOffset = controller.offset;
    _expectViewportOnly(page.updatesAfter(afterOpen), lowerOffset);

    final afterDownwardScroll = page.calls.length;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 125));
    await tester.pumpAndSettle();
    expect(controller.offset, lessThan(lowerOffset));
    _expectViewportOnly(
      page.updatesAfter(afterDownwardScroll),
      controller.offset,
    );

    await tester.tap(find.byTooltip(_closeTooltip));
    await tester.pumpAndSettle();
    expect(page.calls.where((call) => call.method == 'close'), hasLength(1));
    expect(find.byTooltip(_openTooltip), findsOneWidget);
    expect(_textLayer(tester).mirrorMode, isTrue);
    expect(page.settings.articleOverrides, originalSettings);
  }, variant: _macOS);

  testWidgets('无扩展显示器会提示，外屏断开后退出镜像状态', (tester) async {
    final page = await _mountPage(tester);
    page.openError = PlatformException(code: 'NO_EXTERNAL_DISPLAY');
    await tester.tap(find.byTooltip(_openTooltip));
    await tester.pumpAndSettle();
    expect(find.text(_noDisplayMessage), findsOneWidget);
    expect(find.byTooltip(_openTooltip), findsOneWidget);
    expect(page.updatesAfter(0), isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    page.openError = null;
    await tester.tap(find.byTooltip(_openTooltip));
    await tester.pumpAndSettle();
    expect(find.byTooltip(_closeTooltip), findsOneWidget);
    await page.sendClosed('displayUnavailable');
    await tester.pumpAndSettle();
    expect(find.text(_disconnectedMessage), findsOneWidget);
    expect(find.byTooltip(_openTooltip), findsOneWidget);
    expect(find.byTooltip(_closeTooltip), findsNothing);
    expect(_textLayer(tester).mirrorMode, isFalse);
  }, variant: _macOS);

  testWidgets('从导航退出提词页会关闭当前外屏窗口', (tester) async {
    final page = await _mountPage(tester);
    await tester.tap(find.byTooltip(_openTooltip));
    await tester.pumpAndSettle();
    expect(find.byTooltip(_closeTooltip), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(TeleprompterPage), findsNothing);
    expect(page.calls.where((call) => call.method == 'close'), hasLength(1));
  }, variant: _macOS);
}

TeleprompterTextLayer _textLayer(WidgetTester tester) =>
    tester.widget<TeleprompterTextLayer>(find.byType(TeleprompterTextLayer));

num _viewportOffset(Map<Object?, Object?> update) =>
    (update['viewport'] as Map)['offset'] as num;

void _expectViewportOnly(List<Map<Object?, Object?>> updates, double offset) {
  expect(updates, isNotEmpty);
  expect(
    updates.every((update) => !update.containsKey('configuration')),
    isTrue,
  );
  expect(_viewportOffset(updates.last), closeTo(offset, 1));
}

class _PageFixture {
  _PageFixture(this.settings, this.messenger);

  final SettingsProvider settings;
  final TestDefaultBinaryMessenger messenger;
  final calls = <MethodCall>[];
  PlatformException? openError;

  Future<Object?> receive(MethodCall call) async {
    calls.add(call);
    if (call.method == 'open' && openError != null) throw openError!;
    return null;
  }

  List<Map<Object?, Object?>> updatesAfter(int firstCall) => calls
      .skip(firstCall)
      .where((call) => call.method == 'update')
      .map((call) => call.arguments as Map<Object?, Object?>)
      .toList();

  Future<void> sendClosed(String reason) async {
    await messenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(MethodCall('closed', reason)),
      null,
    );
  }
}

Future<_PageFixture> _mountPage(
  WidgetTester tester, {
  bool storedMirrorMode = false,
}) async {
  tester.view.physicalSize = const Size(1120, 820);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});

  final settings = SettingsProvider();
  await settings.setFullScreenMode(false);
  await settings.toggleAutoHideUI();
  final article = Article(
    id: 'macos-external-display',
    title: '双屏测试稿件',
    content: List.generate(80, (i) => '第 $i 行：双屏提词滚动正文。').join('\n'),
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    teleprompterSettings: {
      'autoScrollMode': 'continuous',
      'mirrorMode': storedMirrorMode,
    },
  );
  final teleprompter = TeleprompterProvider()
    ..loadScript(article.id, article.content);

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final fixture = _PageFixture(settings, messenger);
  messenger.setMockMethodCallHandler(_channel, fixture.receive);
  messenger.setMockMethodCallHandler(_windowManager, (_) async => null);
  addTearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    messenger.setMockMethodCallHandler(_windowManager, null);
  });

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => settings),
        ChangeNotifierProvider(create: (_) => teleprompter),
        ChangeNotifierProvider(create: (_) => ConnectionProvider()),
        ChangeNotifierProvider(create: (_) => ArticleProvider()),
      ],
      child: MaterialApp(
        initialRoute: '/prompt',
        home: const Scaffold(body: Text('稿件列表')),
        routes: {
          '/prompt': (_) =>
              TeleprompterPage(article: article, persistArticleSettings: false),
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fixture;
}
