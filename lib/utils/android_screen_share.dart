import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

/// The permission and the service which Android requires to capture the screen.
/// See `ScreenShareService.kt`.
abstract class AndroidScreenShare {
  static const MethodChannel _channel = MethodChannel(
    'bonitochat/screen_share',
  );

  static final StreamController<void> _ended = StreamController.broadcast();

  static bool get isUsed => PlatformInfos.isAndroid;

  /// The user has stopped sharing in the notification or in the system UI.
  static Stream<void> get onEnded => _ended.stream;

  /// Asks the user for their consent. Returns whether the screen can be
  /// captured now.
  static Future<bool> start() async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'ended') _ended.add(null);
    });

    if (!await rtc.Helper.requestCapturePermission()) return false;

    final l10n = await lookupL10n(
      WidgetsBinding.instance.platformDispatcher.locale,
    );
    final started = await _channel.invokeMethod<bool>('start', {
      'title': l10n.screenShareActive,
      'stopLabel': l10n.stopScreensharing,
    });
    return started ?? false;
  }

  static Future<void> stop() => _channel.invokeMethod<void>('stop');
}
