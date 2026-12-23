import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/loop/loop_defaults.dart';
import 'package:fl_clash/models/custom_profile_issues.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('dialer target encoding', () {
    test('round-trips provider targets with punctuation, spaces and emoji', () {
      const provider = 'Airport: JP / HK';
      const node = r'🇭🇰 香港 01 [1.5x] (`test`) + $1.00?';
      final encoded = encodeProviderDialerTarget(provider, node);
      expect(parseProviderDialerTarget(encoded), (
        provider: provider,
        node: node,
      ));
      expect(formatDialerTarget(encoded), '$node · $provider');
      expect(
        renamedProviderDialerTarget(
          encoded,
          oldProvider: provider,
          newProvider: 'NewSub',
        ),
        encodeProviderDialerTarget('NewSub', node),
      );
      expect(
        renamedProviderDialerTarget(
          encoded,
          oldProvider: 'Other',
          newProvider: 'NewSub',
        ),
        isNull,
      );
    });

    test('returns null or unchanged text for plain and malformed targets', () {
      for (final value in [
        null,
        '',
        'DIRECT',
        '\u001fprovider\u001f',
        '\u001fprovider\u001fsub',
        '\u001fprovider\u001f\u001fnode',
        '\u001fprovider\u001fsub\u001f',
      ]) {
        expect(parseProviderDialerTarget(value), isNull);
      }
      expect(formatDialerTarget('HK-Group'), 'HK-Group');
      expect(
        renamedProviderDialerTarget(
          'HK-Group',
          oldProvider: 'HK-Group',
          newProvider: 'New',
        ),
        isNull,
      );
    });

    test(
      'dialerExactNameFilter matches exact name including metacharacters',
      () {
        const name = r'Node.(a+b)[1]{2}^$*?|/\`x';
        final filter = dialerExactNameFilter(name);
        expect(filter, startsWith(r'\A'));
        expect(filter, endsWith(r'\z'));
        expect(filter.contains('`'), isFalse);
        final pattern = RegExp(
          filter.replaceAll(r'\A', '^').replaceAll(r'\z', r'$'),
        );
        expect(pattern.hasMatch(name), isTrue);
        expect(pattern.hasMatch('prefix $name'), isFalse);
        expect(pattern.hasMatch('$name suffix'), isFalse);
        expect(pattern.hasMatch(name.replaceFirst('.', 'X')), isFalse);
      },
    );
  });

  group('resolveAppProxiesWithDialers', () {
    const home = CustomProxy(id: 1, definition: {'name': 'Home', 'type': 'ss'});
    const work = CustomProxy(id: 2, definition: {'name': 'Work', 'type': 'ss'});
    const landing = ProxyGroup(
      id: 10,
      name: 'Landing',
      type: GroupType.Selector,
      proxies: ['Home', 'Work'],
    );
    const relay = ProxyGroup(
      id: 11,
      name: 'Relay',
      type: GroupType.Selector,
      proxies: ['DIRECT'],
    );

    test('synthesizes one shared hidden group for valid provider dialers', () {
      final target = encodeProviderDialerTarget('Airport', 'HK 01');
      final resolved = resolveAppProxiesWithDialers(
        const [home, work],
        dialers: {1: target, 2: target},
        groups: const [landing],
        availableProviders: const {'Airport'},
      );
      expect(resolved.dialerGroups, hasLength(1));
      final group = resolved.dialerGroups.single;
      final groupName = group['name'] as String;
      expect(isInternalDialerGroup(groupName), isTrue);
      expect(group['type'], 'select');
      expect(group['use'], ['Airport']);
      expect(group['filter'], dialerExactNameFilter('HK 01'));
      expect(group['empty-fallback'], 'REJECT');
      expect(group['hidden'], isTrue);
      expect(resolved.proxies, [
        {'name': 'Home', 'type': 'ss', 'dialer-proxy': groupName},
        {'name': 'Work', 'type': 'ss', 'dialer-proxy': groupName},
      ]);
    });

    test('disambiguates synthetic group name collisions', () {
      final collision = syntheticDialerGroupName('Airport', 'HK 01', const {});
      final taken = ProxyGroup(
        id: 12,
        name: collision,
        type: GroupType.Selector,
        proxies: const ['DIRECT'],
      );
      final target = encodeProviderDialerTarget('Airport', 'HK 01');
      final resolved = resolveAppProxiesWithDialers(
        const [home],
        dialers: {1: target},
        groups: [landing, taken],
        availableProviders: const {'Airport'},
      );
      final generatedName = resolved.dialerGroups.single['name'] as String;
      expect(generatedName, '${collision}_2');
      expect(resolved.proxies.single['dialer-proxy'], generatedName);
    });

    test('keeps formatted target when provider is missing', () {
      final target = encodeProviderDialerTarget('Gone', 'SG 02');
      final resolved = resolveAppProxiesWithDialers(
        const [home],
        dialers: {1: target},
        groups: const [landing],
      );
      expect(resolved.dialerGroups, isEmpty);
      expect(resolved.proxies.single['dialer-proxy'], 'SG 02 · Gone');
    });

    test('preserves plain dialer resolution and loop dropping', () {
      expect(
        resolveAppProxiesWithDialers(
          const [home, work],
          dialers: {1: 'Work', 2: 'Home'},
          groups: const [landing],
        ).proxies,
        [home.definition, work.definition],
      );
      expect(
        resolveAppProxiesWithDialers(
          const [home],
          dialers: {1: 'Relay'},
          groups: const [landing, relay],
        ).proxies,
        [
          {'name': 'Home', 'type': 'ss', 'dialer-proxy': 'Relay'},
        ],
      );
    });
  });

  group('proxyDialerIssues', () {
    const home = CustomProxy(id: 1, definition: {'name': 'Home', 'type': 'ss'});
    const data = CustomProfileData(
      proxyGroups: [
        ProxyGroup(
          id: 1,
          name: 'Landing',
          type: GroupType.Selector,
          proxies: ['Home'],
        ),
      ],
      proxyProviders: {'Airport'},
      ruleTargets: {'DIRECT', 'Landing'},
      proxies: {'Home'},
    );

    test('accepts available providers and reports missing ones', () {
      final ok = encodeProviderDialerTarget('Airport', 'HK 01');
      final missing = encodeProviderDialerTarget('Gone', 'SG 02');
      expect(proxyDialerIssues(home, ok, data), isEmpty);
      expect(proxyDialerIssues(home, missing, data), [
        const CustomIssue.missingDialer('SG 02 · Gone'),
      ]);
    });
  });

  group('reconcileLoopWorkspaceReferences', () {
    test('keeps dialer for live subscription and drops removed one', () {
      final live = encodeProviderDialerTarget('Airport', 'HK 01');
      final gone = encodeProviderDialerTarget('Removed', 'SG 02');
      final reconciled = reconcileLoopWorkspaceReferences(
        groups: const [
          ProxyGroup(
            id: 1,
            name: loopDefaultPolicyName,
            type: GroupType.Selector,
            proxies: [loopDirectTarget],
          ),
        ],
        rules: const [
          Rule(
            id: 1,
            ruleAction: RuleAction.MATCH,
            ruleTarget: loopDefaultPolicyName,
          ),
        ],
        dialers: {1: live, 2: gone},
        providers: const ['Airport'],
      );
      expect(reconciled.dialers, {1: live});
    });
  });

  group('currentGroupsStateProvider', () {
    test('hides internal dialer groups in rule and global modes', () {
      const internalName = '${internalDialerGroupPrefix}abcdef012345';
      final groups = [
        Group(
          type: GroupType.Selector,
          name: GroupName.GLOBAL.name,
          all: [
            const Proxy(name: 'Available', type: 'Selector'),
            const Proxy(name: internalName, type: 'Selector'),
          ],
          hidden: true,
        ),
        const Group(
          type: GroupType.Selector,
          name: 'Available',
          all: [Proxy(name: 'DIRECT', type: 'Direct')],
          hidden: false,
        ),
        const Group(
          type: GroupType.Selector,
          name: internalName,
          all: [Proxy(name: 'HK 01', type: 'Shadowsocks')],
          hidden: true,
        ),
      ];
      for (final mode in [Mode.rule, Mode.global]) {
        final container = ProviderContainer(
          overrides: [
            groupsProvider.overrideWithBuild((_, _) => groups),
            patchClashConfigProvider.overrideWithBuild(
              (_, _) => PatchClashConfig(mode: mode),
            ),
          ],
        );
        addTearDown(container.dispose);
        final shown = container.read(currentGroupsStateProvider).value;
        expect(shown.map((g) => g.name), isNot(contains(internalName)));
        if (mode == Mode.global) {
          final global = shown.firstWhere(
            (g) => g.name == GroupName.GLOBAL.name,
          );
          expect(global.all.map((p) => p.name), isNot(contains(internalName)));
        }
      }
    });
  });

  group('database provider dialer lifecycle', () {
    late db.Database testDatabase;

    setUp(() {
      testDatabase = useTestDatabase();
    });

    test(
      'renameProxyProvider and provider usage queries track dialers',
      () async {
        await testDatabase.profiles.put(
          const Profile(
            id: 1,
            label: 'Work',
            type: ProfileType.custom,
            autoUpdateDuration: Duration.zero,
          ).toCompanion(),
        );
        await testDatabase.profiles.put(
          const Profile(
            id: 2,
            label: 'Other',
            type: ProfileType.custom,
            autoUpdateDuration: Duration.zero,
          ).toCompanion(),
        );
        await testDatabase.batch((b) {
          testDatabase.customProxiesDao.setAllWithBatch(b, const [
            CustomProxy(id: 10, definition: {'name': 'Exit', 'type': 'ss'}),
          ]);
          testDatabase.proxyGroupsDao.setProfileGroupsWithBatch(1, b, const [
            ProxyGroup(
              id: 100,
              name: 'G',
              type: GroupType.Selector,
              proxies: ['Exit'],
              use: ['OldSub'],
            ),
          ]);
        });
        await testDatabase.proxyDialersDao.set(
          1,
          10,
          encodeProviderDialerTarget('OldSub', 'HK 01'),
        );
        await testDatabase.proxyDialersDao.set(2, 10, 'DIRECT');

        expect(
          await testDatabase.proxyDialersDao.profileIdsUsingProvider('OldSub'),
          {1},
        );
        expect(
          await testDatabase.proxyDialersDao.profileUsesAnyProvider(1, const {
            'OldSub',
          }),
          isTrue,
        );
        expect(
          await testDatabase.proxyDialersDao.profileUsesAnyProvider(2, const {
            'OldSub',
          }),
          isFalse,
        );

        await testDatabase.renameProxyProvider(
          const [1, 2],
          oldName: 'OldSub',
          newName: 'NewSub',
        );

        final group = (await testDatabase.proxyGroupsDao.query(1).get()).single;
        expect(group.use, ['NewSub']);
        final dialer =
            (await testDatabase.proxyDialersDao.query(1).get()).single;
        expect(dialer.target, encodeProviderDialerTarget('NewSub', 'HK 01'));
        final untouched =
            (await testDatabase.proxyDialersDao.query(2).get()).single;
        expect(untouched.target, 'DIRECT');
      },
    );
  });
}
