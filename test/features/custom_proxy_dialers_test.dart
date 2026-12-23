import 'dart:io';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/loop/loop_nodes_view.dart';
import 'package:fl_clash/loop/loop_workspace.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/actions/setup_profile.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/providers/tailnet.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/custom/dialers.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:yaml/yaml.dart';

import '../helpers/app_paths.dart';
import '../helpers/core_mocks.dart';
import '../helpers/custom_profile_fakes.dart';
import '../helpers/glyph_finders.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _RecordingLoopWorkspaceAction extends LoopWorkspaceAction {
  _RecordingLoopWorkspaceAction(this.workspaceId);

  final int workspaceId;
  final syncedProxies = <List<String>>[];
  final appliedIds = <int>[];

  @override
  Future<int> ensureWorkspace({
    bool activate = true,
    bool apply = true,
  }) async => workspaceId;

  @override
  Future<void> syncAddedSources({
    Iterable<String> proxies = const [],
    Iterable<String> providers = const [],
  }) async {
    syncedProxies.add(proxies.toList());
  }

  @override
  void applyWorkspace(int profileId) {
    appliedIds.add(profileId);
  }
}

class _TestProxyGroups extends ProxyGroups {
  _TestProxyGroups(this.initial);

  final List<ProxyGroup> initial;

  @override
  Stream<List<ProxyGroup>> build(int profileId) => Stream.value(initial);
}

class _RecordingProxyDialers extends ProxyDialers {
  _RecordingProxyDialers([this.initial = const {}]);

  final Map<int, String> initial;
  final calls = <(int, String?)>[];

  @override
  Stream<Map<int, String>> build(int profileId) => Stream.value(initial);

  @override
  void set(int proxyId, String? target) {
    calls.add((proxyId, target));
    final next = Map<int, String>.from(value);
    if (target == null) {
      next.remove(proxyId);
    } else {
      next[proxyId] = target;
    }
    value = next;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('custom_proxy_dialers_test');
    await useAppPaths(tempDir);
    loadAppLocalizations(const Locale('en'));
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: '0.0.0',
      buildNumber: '0',
    );
  });

  tearDownAll(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  void setViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('dialers offer subscription nodes with prefix/suffix, search, '
      'and formatted subtitles', (tester) async {
    setViewport(tester);
    const customProfile = Profile(
      id: 1,
      label: 'Loop',
      type: ProfileType.custom,
      autoUpdateDuration: Duration.zero,
      overrides: ProfileOverrides(
        proxyProviders: {
          'Airport': ProxyProviderOptions(
            proxyOverride: ProviderOverride(
              additionalPrefix: 'Pre-',
              additionalSuffix: '-Suf',
            ),
          ),
        },
      ),
    );
    const unusedSub = Profile(
      id: 2,
      label: 'SpareSub',
      type: ProfileType.url,
      autoUpdateDuration: Duration.zero,
    );
    const usedSub = Profile(
      id: 3,
      label: 'Airport',
      type: ProfileType.url,
      autoUpdateDuration: Duration.zero,
    );
    final missingEncoded = encodeProviderDialerTarget('Gone', 'SG 02');
    final selectedEncoded = encodeProviderDialerTarget('Airport', 'Pre-HK-Suf');
    final dialers = _RecordingProxyDialers({10: missingEncoded});

    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(
          () => TestProfiles([customProfile, unusedSub, usedSub]),
        ),
        customProxiesProvider.overrideWith(
          () => RecordingCustomProxies(const [
            CustomProxy(id: 10, definition: {'name': 'Exit', 'type': 'vless'}),
          ]),
        ),
        proxyDialersProvider.overrideWith2((_) => dialers),
        providerDialerNodesProvider(usedSub.id).overrideWith(
          (_) async => const [
            OutboundRef(name: 'HK', type: 'Shadowsocks'),
            OutboundRef(name: 'HK', type: 'Trojan'),
            OutboundRef(name: 'JP', type: 'Trojan'),
          ],
        ),
        providerDialerNodesProvider(unusedSub.id).overrideWith(
          (_) async => const [
            OutboundRef(name: 'US', type: 'VMess'),
            OutboundRef(name: 'US-2', type: 'VMess'),
            OutboundRef(name: 'US-3', type: 'VMess'),
            OutboundRef(name: 'US-4', type: 'VMess'),
            OutboundRef(name: 'US-5', type: 'VMess'),
            OutboundRef(name: 'US-6', type: 'VMess'),
            OutboundRef(name: 'US-7', type: 'VMess'),
          ],
        ),
        customProfileDataProvider(customProfile.id).overrideWithValue(
          const CustomProfileData(
            proxyGroups: [
              ProxyGroup(
                id: 1,
                name: 'Landing',
                type: GroupType.Selector,
                proxies: ['Exit'],
                use: ['Airport'],
              ),
            ],
            proxyProviders: {'Airport', 'SpareSub'},
            ruleTargets: {'DIRECT', 'Landing'},
            proxies: {'Exit'},
          ),
        ),
        customProfileIssuesProvider(customProfile.id).overrideWithValue(
          const CustomProfileIssues(
            dialers: {
              10: [CustomIssue.missingDialer('SG 02 · Gone')],
            },
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container
        .read(viewSizeProvider.notifier)
        .update((_) => const Size(1400, 1000));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(child: CustomProxyDialersView(customProfile.id)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SG 02 · Gone'), findsOneWidget);
    expect(find.byGlyph(AppGlyphs.info), findsOneWidget);

    await tester.tap(find.text('Exit'));
    await tester.pumpAndSettle();

    Finder offered(String text) => find.descendant(
      of: find.byType(SelectionSheet<String>),
      matching: find.text(text),
    );

    expect(offered('Airport'), findsOneWidget);
    expect(offered('SpareSub'), findsOneWidget);
    expect(
      tester.getTopLeft(offered('Airport')).dy,
      lessThan(tester.getTopLeft(offered('SpareSub')).dy),
    );
    expect(offered('Pre-HK-Suf'), findsOneWidget);
    expect(offered('Pre-JP-Suf'), findsOneWidget);
    expect(offered('US'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(SelectionSheet<String>),
        matching: find.byGlyph(AppGlyphs.search),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Pre-HK-Suf');
    await tester.pumpAndSettle();
    final matchedRow = find.descendant(
      of: find.byType(DecorationListItem),
      matching: offered('Pre-HK-Suf'),
    );
    expect(matchedRow, findsOneWidget);
    expect(offered('Pre-JP-Suf'), findsNothing);

    await tester.tap(matchedRow);
    await tester.pumpAndSettle();

    expect(dialers.calls, [(10, selectedEncoded)]);
    expect(find.text('Pre-HK-Suf · Airport'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('providerDialerNodesProvider loads nodes from previewProfile', () async {
    const sub = Profile(
      id: 42,
      label: 'Airport',
      type: ProfileType.url,
      autoUpdateDuration: Duration.zero,
    );
    final file = File(await appPath.getProfilePath(sub.id.toString()));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('proxies: []\n');
    addTearDown(() => file.existsSync() ? file.deleteSync() : null);

    final mocks = coreMocks();
    when(
      () => mocks.api.previewProfile(any(), document: any(named: 'document')),
    ).thenAnswer(
      (_) async => const ProfilePreview(
        digest: 'd',
        proxies: [OutboundRef(name: 'Node-1', type: 'Trojan')],
      ),
    );
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([sub])),
        coreHandlerProvider.overrideWithValue(mocks.controller),
      ],
    );
    addTearDown(container.dispose);

    final subscription = container.listen(
      providerDialerNodesProvider(sub.id),
      (_, _) {},
    );
    addTearDown(subscription.close);
    final nodes = await container.read(
      providerDialerNodesProvider(sub.id).future,
    );
    expect(nodes.map((n) => n.name), ['Node-1']);
    verify(() => mocks.api.previewProfile(any(), document: false)).called(1);
  });

  testWidgets('LoopNodesView formats provider dialer target in subtitle', (
    tester,
  ) async {
    setViewport(tester);
    final workspace = Profile.custom(label: 'Loop');
    final encoded = encodeProviderDialerTarget('Airport', 'HK 01');
    final container = ProviderContainer(
      overrides: [
        testViewSize(tester, const Size(1000, 900)),
        profilesProvider.overrideWith(() => TestProfiles([workspace])),
        currentProfileIdProvider.overrideWithBuild((_, _) => workspace.id),
        customProxiesProvider.overrideWith(
          () => RecordingCustomProxies(const [
            CustomProxy(
              id: 2,
              definition: {
                'name': 'VLESS-Exit',
                'type': 'vless',
                'server': 'exit.example.com',
                'port': 443,
                'uuid': '00000000-0000-0000-0000-000000000000',
              },
            ),
          ]),
        ),
        proxyDialersProvider(
          workspace.id,
        ).overrideWith(() => _RecordingProxyDialers({2: encoded})),
        customProxyCoreErrorsProvider.overrideWith((_) async => const {}),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: LoopNodesView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('vless · HK 01 · Airport'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'LoopNodesView context menu opens dialer picker directly with subscription '
    'nodes even when manual node is not in any group yet',
    (tester) async {
      setViewport(tester);
      final workspace = Profile.custom(label: 'Loop');
      const sub = Profile(
        id: 7,
        label: 'Airport',
        type: ProfileType.url,
        autoUpdateDuration: Duration.zero,
      );
      final dialers = _RecordingProxyDialers();
      final workspaceAction = _RecordingLoopWorkspaceAction(workspace.id);
      final encoded = encodeProviderDialerTarget('Airport', 'HK 01');
      final container = ProviderContainer(
        overrides: [
          testViewSize(tester, const Size(1000, 900)),
          profilesProvider.overrideWith(() => TestProfiles([workspace, sub])),
          currentProfileIdProvider.overrideWithBuild((_, _) => workspace.id),
          customProxiesProvider.overrideWith(
            () => RecordingCustomProxies(const [
              CustomProxy(
                id: 2,
                definition: {
                  'name': 'VLESS-Exit',
                  'type': 'vless',
                  'server': 'exit.example.com',
                  'port': 443,
                  'uuid': '00000000-0000-0000-0000-000000000000',
                },
              ),
            ]),
          ),
          proxyGroupsProvider(workspace.id).overrideWith(
            () => _TestProxyGroups(const [
              ProxyGroup(
                id: 1,
                name: 'Loop',
                type: GroupType.Selector,
                proxies: ['DIRECT'],
                use: ['Airport'],
              ),
            ]),
          ),
          proxyDialersProvider(workspace.id).overrideWith(() => dialers),
          loopWorkspaceActionProvider.overrideWith(() => workspaceAction),
          providerDialerNodesProvider(sub.id).overrideWith(
            (_) async => const [OutboundRef(name: 'HK 01', type: 'Trojan')],
          ),
          customProfileDataProvider(workspace.id).overrideWithValue(
            const CustomProfileData(
              proxyGroups: [
                ProxyGroup(
                  id: 1,
                  name: 'Loop',
                  type: GroupType.Selector,
                  proxies: ['DIRECT'],
                  use: ['Airport'],
                ),
              ],
              proxyProviders: {'Airport'},
              ruleTargets: {'DIRECT', 'Loop'},
              proxies: {'VLESS-Exit'},
            ),
          ),
          customProxyCoreErrorsProvider.overrideWith((_) async => const {}),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const TestApp(child: LoopNodesView()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('VLESS-Exit'), buttons: 2);
      await tester.pumpAndSettle();
      await tester.tap(find.text(currentAppLocalizations.dialerProxy));
      await tester.pumpAndSettle();

      expect(find.text(currentAppLocalizations.appProxiesEmpty), findsNothing);
      expect(find.byType(SelectionSheet<String>), findsOneWidget);
      final nodeItem = find.descendant(
        of: find.byType(SelectionSheet<String>),
        matching: find.text('HK 01'),
      );
      expect(nodeItem, findsOneWidget);

      await tester.tap(nodeItem);
      await tester.pumpAndSettle();

      expect(workspaceAction.syncedProxies, [
        ['VLESS-Exit'],
      ]);
      expect(dialers.calls, [(2, encoded)]);
      expect(workspaceAction.appliedIds, [workspace.id]);
      expect(find.text('vless · HK 01 · Airport'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'SetupProfileBuilder injects provider and synthetic hidden group',
    () async {
      final mocks = coreMocks();
      final builderProvider = Provider<SetupProfileBuilder>(
        (ref) => SetupProfileBuilder(() => ref, () => mocks.controller),
      );
      final container = ProviderContainer(
        overrides: [
          coreHandlerProvider.overrideWithValue(mocks.controller),
          isDeveloperBuildProvider.overrideWithValue(true),
          tailnetDefaultHostnameProvider.overrideWith((_) async => 'host'),
        ],
      );
      addTearDown(container.dispose);

      final encoded = encodeProviderDialerTarget('Airport', 'HK 01');
      final recipe = await container
          .read(builderProvider)
          .recipeOf(
            setupState: SetupState(
              profileId: 99,
              profileLastUpdateDate: null,
              profileType: ProfileType.custom,
              rules: const [],
              addedRules: const [],
              script: null,
              overrides: const ProfileOverrides(),
              profileProviders: const {'Airport': 7},
              appProxies: const [
                CustomProxy(id: 1, definition: {'name': 'Exit', 'type': 'ss'}),
              ],
              proxyDialers: {1: encoded},
              proxyGroups: const [
                ProxyGroup(
                  id: 1,
                  name: 'Landing',
                  type: GroupType.Selector,
                  proxies: ['Exit'],
                ),
              ],
            ),
            inputs: const ConfigInputs(
              patchConfig: PatchClashConfig(),
              appendSystemDns: false,
              bypassPrivateRoute: false,
              authentication: AuthenticationProps(),
              tailscale: Tailscale(),
            ),
          );

      final doc = loadYaml(File(recipe.source).readAsStringSync()) as YamlMap;
      final providers = doc['proxy-providers'] as YamlMap;
      expect(providers.keys, contains('Airport'));
      final proxies = doc['proxies'] as YamlList;
      final dialerName = (proxies.single as YamlMap)['dialer-proxy'] as String;
      expect(isInternalDialerGroup(dialerName), isTrue);
      final groups = doc['proxy-groups'] as YamlList;
      final synthetic = groups.cast<YamlMap>().singleWhere(
        (group) => group['name'] == dialerName,
      );
      expect(synthetic['type'], 'select');
      expect(synthetic['use'], ['Airport']);
      expect(synthetic['filter'], dialerExactNameFilter('HK 01'));
      expect(synthetic['empty-fallback'], 'REJECT');
      expect(synthetic['hidden'], isTrue);
    },
  );
}
