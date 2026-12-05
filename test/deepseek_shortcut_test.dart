import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'package:my_flutter_app/app_state.dart';
import 'package:my_flutter_app/assistant_session.dart';
import 'package:my_flutter_app/main.dart';
import 'package:my_flutter_app/shortcut_actions.dart';

/// 最小可用的 WebView 平台实现：本测试只关心「DeepSeek 快捷方式是否触发首页
/// 下拉露出」，页面里的 WebView 用空组件代替，不触碰原生。
class _FakeWebViewPlatform extends WebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) =>
      _FakeWebViewController(params);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) =>
      _FakeNavigationDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) =>
      _FakeWebViewWidget(params);
}

class _FakeWebViewController extends PlatformWebViewController {
  _FakeWebViewController(super.params) : super.implementation();

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> addJavaScriptChannel(
    JavaScriptChannelParams javaScriptChannelParams,
  ) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}

  @override
  Future<void> loadRequest(LoadRequestParams params) async {}
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params) : super.implementation();

  @override
  Future<void> setOnPageStarted(PageEventCallback onPageStarted) async {}

  @override
  Future<void> setOnPageFinished(PageEventCallback onPageFinished) async {}

  @override
  Future<void> setOnWebResourceError(
    WebResourceErrorCallback onWebResourceError,
  ) async {}
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    WebViewPlatform.instance = _FakeWebViewPlatform();
    SharedPreferences.setMockInitialValues({'privacy_agreed_version': 1});
    homeReveal.value = false;
  });

  testWidgets('桌面「DeepSeek」快捷方式冷启动直接露出首页下拉的聊天页', (tester) async {
    await tester.pumpWidget(const MyApp(
      privacyAgreed: true,
      startupAction: ShortcutActions.deepSeekChat,
    ));
    // 首帧后触发露出动画（420ms），推进到完全展开。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(homeReveal.value, isTrue, reason: '应触发首页下拉露出 DeepSeek');
    expect(
      AssistantSession.instance.activeSurface.value,
      AssistantSurface.home,
      reason: 'DeepSeek WebView 应挂到「首页下拉」展示面',
    );
  });
}
