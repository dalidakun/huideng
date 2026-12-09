import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_flutter_app/update_service.dart';

/// 后台下载状态与「下载完成提示安装」的回归测试。
///
/// 真正的下载走系统 DownloadManager，无法在单元测试里跑；
/// 这里覆盖纯逻辑（状态文案、版本判断）与界面提示（下载完成 → 弹窗提示安装）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    UpdateService.downloadStatus.value = UpdateDownloadStatus.idle;
  });

  group('UpdateDownloadStatus', () {
    test('百分比与大小文案', () {
      const status = UpdateDownloadStatus(
        phase: UpdateDownloadPhase.downloading,
        progress: 0.456,
        received: 12 * 1024 * 1024,
        total: 60 * 1024 * 1024,
      );
      expect(status.percentText, '46%');
      expect(status.sizeText, '12.0 MB / 60.0 MB');
      expect(status.isDownloading, isTrue);
      expect(status.isCompleted, isFalse);
    });

    test('总大小未知时只显示已下载量', () {
      const status = UpdateDownloadStatus(
        phase: UpdateDownloadPhase.downloading,
        received: 2048,
      );
      expect(status.sizeText, '2 KB');
    });

    test('copyWith 只改指定字段', () {
      const status = UpdateDownloadStatus(
        phase: UpdateDownloadPhase.downloading,
        version: '1.4.1',
        progress: 0.1,
      );
      final next = status.copyWith(progress: 0.9);
      expect(next.phase, UpdateDownloadPhase.downloading);
      expect(next.version, '1.4.1');
      expect(next.progress, 0.9);
    });
  });

  group('版本判断', () {
    test('版本名逐段按数值比较', () {
      expect(compareVersionNames('1.2.10', '1.2.9'), greaterThan(0));
      expect(compareVersionNames('1.10', '1.9'), greaterThan(0));
      expect(compareVersionNames('3.5.7', '3.5.7'), 0);
      expect(compareVersionNames('3.5.7', '3.6.0'), lessThan(0));
      expect(compareVersionNames('3.5.7', '3.5.7+43'), 0);
      expect(compareVersionNames('v3.5.8', '3.5.7'), greaterThan(0));
    });

    test('优先按 versionCode 判断是否已升级', () {
      expect(
        isUpgradeInstalled(
          currentVersion: '3.5.7',
          currentCode: 43,
          targetVersion: '3.5.8',
          targetCode: 44,
        ),
        isFalse,
      );
      expect(
        isUpgradeInstalled(
          currentVersion: '3.5.8',
          currentCode: 44,
          targetVersion: '3.5.8',
          targetCode: 44,
        ),
        isTrue,
      );
      expect(
        isUpgradeInstalled(
          currentVersion: '3.6.0',
          currentCode: 45,
          targetVersion: '3.5.8',
          targetCode: 44,
        ),
        isTrue,
      );
    });

    test('没有 versionCode 时退回版本名比较', () {
      expect(
        isUpgradeInstalled(
          currentVersion: '3.5.7',
          currentCode: 0,
          targetVersion: '3.5.8',
          targetCode: 0,
        ),
        isFalse,
      );
      expect(
        isUpgradeInstalled(
          currentVersion: '3.5.8',
          currentCode: 0,
          targetVersion: '3.5.8',
          targetCode: 0,
        ),
        isTrue,
      );
      expect(
        isUpgradeInstalled(
          currentVersion: '3.5.7',
          currentCode: 0,
          targetVersion: '',
          targetCode: 0,
        ),
        isFalse,
      );
    });
  });

  group('安装包保留策略', () {
    const channel = MethodChannel('app_channel');
    late Directory tempDir;
    late File apk;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('huideng_update_test');
      apk = File('${tempDir.path}/huideng_v9.9.9.apk')
        ..writeAsBytesSync(const [0x50, 0x4B, 0x03, 0x04]);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'canInstallApk':
          case 'installApk':
          case 'cancelApkDownload':
          case 'openInstallSettings':
            return true;
          default:
            return null;
        }
      });
      UpdateService.downloadStatus.value = UpdateDownloadStatus(
        phase: UpdateDownloadPhase.completed,
        version: '9.9.9',
        progress: 1,
        path: apk.path,
      );
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      UpdateService.downloadStatus.value = UpdateDownloadStatus.idle;
      try {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('拉起系统安装器后，安装包与待安装状态都保留', () async {
      final result = await UpdateService.installDownloaded();

      expect(result, UpdateInstallResult.opened);
      expect(UpdateService.downloadStatus.value.isCompleted, isTrue);
      expect(UpdateService.downloadStatus.value.path, apk.path);
      // 用户可能取消安装/安装失败：安装包必须还在，能再次点「立即安装」。
      expect(apk.existsSync(), isTrue);
    });

    test('还没升级时保留安装包，确认升级后才删除', () async {
      PackageInfo.setMockInitialValues(
        appName: '燃灯',
        packageName: 'com.huideng.reader',
        version: '3.5.7',
        buildNumber: '43',
        buildSignature: '',
      );
      expect(await UpdateService.reconcileInstalledVersion(), isFalse);
      expect(UpdateService.downloadStatus.value.isCompleted, isTrue);
      expect(apk.existsSync(), isTrue);

      // 手机上的版本已经升到下载包对应版本：这时才清理安装包和状态。
      PackageInfo.setMockInitialValues(
        appName: '燃灯',
        packageName: 'com.huideng.reader',
        version: '9.9.9',
        buildNumber: '99',
        buildSignature: '',
      );
      expect(await UpdateService.reconcileInstalledVersion(), isTrue);
      expect(UpdateService.downloadStatus.value.isIdle, isTrue);
      expect(apk.existsSync(), isFalse);
    });
  });

  group('UpdateInstallPrompt', () {
    testWidgets('后台下载完成后弹窗提示安装', (tester) async {
      UpdateService.downloadStatus.value = const UpdateDownloadStatus(
        phase: UpdateDownloadPhase.completed,
        version: '9.9.9',
        progress: 1,
        path: '/tmp/huideng_v9.9.9.apk',
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: UpdateInstallPrompt(child: Scaffold(body: Text('主页'))),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('v9.9.9'), findsOneWidget);
      expect(find.text('立即安装'), findsOneWidget);
      expect(find.text('稍后安装'), findsOneWidget);
    });

    testWidgets('下载中不打扰，下载完成后才弹安装提示', (tester) async {
      UpdateService.downloadStatus.value = const UpdateDownloadStatus(
        phase: UpdateDownloadPhase.downloading,
        version: '9.9.6',
        progress: 0.3,
        received: 30,
        total: 100,
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: UpdateInstallPrompt(child: Scaffold(body: Text('主页'))),
        ),
      );
      await tester.pumpAndSettle();
      // 下载过程中不弹任何提示。
      expect(find.text('立即安装'), findsNothing);

      // 后台下载完成：状态从 downloading 转为 completed。
      UpdateService.downloadStatus.value = const UpdateDownloadStatus(
        phase: UpdateDownloadPhase.completed,
        version: '9.9.6',
        progress: 1,
        path: '/tmp/huideng_v9.9.6.apk',
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('v9.9.6'), findsOneWidget);
      expect(find.text('立即安装'), findsOneWidget);
    });

    testWidgets('更新弹窗正开着时不再叠一层提示', (tester) async {
      UpdateService.markDialogVisible(true);
      addTearDown(() => UpdateService.markDialogVisible(false));
      UpdateService.downloadStatus.value = const UpdateDownloadStatus(
        phase: UpdateDownloadPhase.completed,
        version: '9.9.8',
        progress: 1,
        path: '/tmp/huideng_v9.9.8.apk',
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: UpdateInstallPrompt(child: Scaffold(body: Text('主页'))),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('v9.9.8'), findsNothing);
    });

    testWidgets('同一次下载只提示一次，稍后安装不会反复弹', (tester) async {      UpdateService.downloadStatus.value = const UpdateDownloadStatus(
        phase: UpdateDownloadPhase.completed,
        version: '9.9.7',
        progress: 1,
        path: '/tmp/huideng_v9.9.7.apk',
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: UpdateInstallPrompt(child: Scaffold(body: Text('主页'))),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('稍后安装'), findsOneWidget);

      await tester.tap(find.text('稍后安装'));
      await tester.pumpAndSettle();
      expect(find.text('稍后安装'), findsNothing);

      // 状态再变化一次（例如轮询刷新），同一路径不应再次弹窗。
      UpdateService.downloadStatus.value =
          UpdateService.downloadStatus.value.copyWith(progress: 1);
      await tester.pumpAndSettle();
      expect(find.text('稍后安装'), findsNothing);
    });
  });

  group('UpdateDialog 按钮', () {
    const info = UpdateInfo(
      version: '2.0.0',
      versionCode: 99,
      downloadPage: 'https://example.com/download.html',
      downloadUrl: 'https://example.com/huideng.apk',
      notes: '修复若干问题',
    );

    Future<void> pumpDialog(WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: UpdateDialog(info: info)),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('还没开始下载时没有「后台下载」', (tester) async {
      UpdateService.downloadStatus.value = UpdateDownloadStatus.idle;
      await pumpDialog(tester);

      expect(find.text('稍后再说'), findsOneWidget);
      expect(find.text('立即下载'), findsOneWidget);
      expect(find.text('后台下载'), findsNothing);
    });

    testWidgets('下载过程中才出现「后台下载」', (tester) async {
      UpdateService.downloadStatus.value = const UpdateDownloadStatus(
        phase: UpdateDownloadPhase.downloading,
        version: '2.0.0',
        progress: 0.4,
        received: 40,
        total: 100,
      );
      await pumpDialog(tester);

      expect(find.text('后台下载'), findsOneWidget);
      expect(find.text('取消下载'), findsOneWidget);
      expect(find.text('立即下载'), findsNothing);
      expect(find.textContaining('正在下载 40%'), findsOneWidget);
    });

    testWidgets('下载完成后按钮变成「立即安装」', (tester) async {
      UpdateService.downloadStatus.value = const UpdateDownloadStatus(
        phase: UpdateDownloadPhase.completed,
        version: '2.0.0',
        progress: 1,
        path: '/tmp/huideng_v2.0.0.apk',
      );
      await pumpDialog(tester);

      expect(find.text('立即安装'), findsOneWidget);
      expect(find.text('稍后安装'), findsOneWidget);
      expect(find.text('后台下载'), findsNothing);
    });
  });

  group('自动检查频率', () {
    test('从未检查过时立即检查', () {
      expect(
        UpdateService.isAutoCheckDue(
          lastCheckAt: 0,
          now: DateTime(2026, 10, 25, 12),
        ),
        isTrue,
      );
    });

    test('不满一周不重复检查', () {
      final now = DateTime(2026, 10, 25, 12);
      final last = now.subtract(const Duration(days: 6, hours: 23));
      expect(
        UpdateService.isAutoCheckDue(
          lastCheckAt: last.millisecondsSinceEpoch,
          now: now,
        ),
        isFalse,
      );
    });

    test('满一周后再次检查', () {
      final now = DateTime(2026, 10, 25, 12);
      final last = now.subtract(const Duration(days: 7));
      expect(
        UpdateService.isAutoCheckDue(
          lastCheckAt: last.millisecondsSinceEpoch,
          now: now,
        ),
        isTrue,
      );
    });
  });

  test('formatBytes 友好显示', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '2 KB');
    expect(formatBytes(3 * 1024 * 1024), '3.0 MB');
  });
}
