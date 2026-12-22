import 'dart:io';

bool defaultLoopFocusedMode({bool? isTest}) =>
    !(isTest ?? Platform.environment.containsKey('FLUTTER_TEST'));

bool loopFocusedMode = defaultLoopFocusedMode();
