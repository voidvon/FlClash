import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/manager/app_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/widgets/icon.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/app_paths.dart';
import '../helpers/preferences.dart';
import '../helpers/test_app.dart';

final _onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('flclash_app_state_test');
    await useAppPaths(tempDir);
  });

  tearDownAll(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() async {
    await mockPreferences({});
    clearTargetIconCaches();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  tearDown(() {
    readRemoteIcon = null;
    clearTargetIconCaches();
  });

  testWidgets('hiding on desktop clears image and remote icon caches', (
    tester,
  ) async {
    const iconUrl = 'https://example.com/hidden-cache-test.png';
    var reads = 0;
    readRemoteIcon = (_) {
      reads++;
      return Stream.value(Uint8List.fromList(_onePixelPng));
    };

    await tester.runAsync(() => precacheTargetIcons(const [iconUrl]));
    expect(reads, 1);
    expect(PaintingBinding.instance.imageCache.currentSize, 1);

    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: AppStateManager(child: SizedBox.shrink())),
      ),
    );
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();

    expect(container.read(appVisibleProvider), isFalse);
    expect(PaintingBinding.instance.imageCache.currentSize, 0);

    await tester.runAsync(() => precacheTargetIcons(const [iconUrl]));
    expect(reads, 2);

    await tester.pumpWidget(const SizedBox.shrink());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('background group updates skip icon precaching while hidden', (
    tester,
  ) async {
    const iconUrl = 'https://example.com/background-skip-test.png';
    var reads = 0;
    readRemoteIcon = (_) {
      reads++;
      return Stream.value(Uint8List.fromList(_onePixelPng));
    };

    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: AppStateManager(child: SizedBox.shrink())),
      ),
    );
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();

    container.read(groupsProvider.notifier).value = [
      const Group(
        type: GroupType.Selector,
        name: 'Proxy',
        icon: iconUrl,
        all: [],
      ),
    ];
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );

    expect(reads, 0);

    await tester.pumpWidget(const SizedBox.shrink());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
}
