import 'dart:convert';

import 'package:crypto/crypto.dart';

const internalDialerGroupPrefix = '__flclash_dialer_';
const _providerDialerSeparator = '\u001f';
const _providerDialerPrefix = '\u001fprovider\u001f';

typedef ProviderDialerTarget = ({String provider, String node});

String encodeProviderDialerTarget(String provider, String node) =>
    '$_providerDialerPrefix$provider$_providerDialerSeparator$node';

ProviderDialerTarget? parseProviderDialerTarget(String? target) {
  if (target == null || !target.startsWith(_providerDialerPrefix)) {
    return null;
  }
  final rest = target.substring(_providerDialerPrefix.length);
  final separator = rest.indexOf(_providerDialerSeparator);
  if (separator <= 0 || separator >= rest.length - 1) {
    return null;
  }
  return (
    provider: rest.substring(0, separator),
    node: rest.substring(separator + 1),
  );
}

String formatDialerTarget(String target) {
  final parsed = parseProviderDialerTarget(target);
  if (parsed == null) {
    return target;
  }
  return '${parsed.node} · ${parsed.provider}';
}

String? renamedProviderDialerTarget(
  String target, {
  required String oldProvider,
  required String newProvider,
}) {
  final parsed = parseProviderDialerTarget(target);
  if (parsed == null || parsed.provider != oldProvider) {
    return null;
  }
  return encodeProviderDialerTarget(newProvider, parsed.node);
}

bool isInternalDialerGroup(String name) =>
    name.startsWith(internalDialerGroupPrefix);

final _regexMetaPattern = RegExp(r'[\\.^$|?*+()\[\]{}]');

String dialerExactNameFilter(String name) {
  final escaped = name
      .replaceAllMapped(_regexMetaPattern, (match) => '\\${match.group(0)}')
      .replaceAll('`', r'\x60')
      .replaceAll('\r', r'\r')
      .replaceAll('\n', r'\n');
  return '\\A$escaped\\z';
}

String syntheticDialerGroupName(
  String provider,
  String node,
  Set<String> takenNames,
) {
  final digest = sha256
      .convert(utf8.encode('$provider$_providerDialerSeparator$node'))
      .toString()
      .substring(0, 12);
  final base = '$internalDialerGroupPrefix$digest';
  if (!takenNames.contains(base)) {
    return base;
  }
  var suffix = 2;
  while (takenNames.contains('${base}_$suffix')) {
    suffix++;
  }
  return '${base}_$suffix';
}

Map<String, dynamic> syntheticDialerGroupDefinition({
  required String name,
  required String provider,
  required String node,
}) => {
  'name': name,
  'type': 'select',
  'use': [provider],
  'filter': dialerExactNameFilter(node),
  'empty-fallback': 'REJECT',
  'hidden': true,
};
