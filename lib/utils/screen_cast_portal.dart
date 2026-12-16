import 'dart:async';

import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';

/// Events of the desktop dialog in which a screen or window is chosen on
/// Wayland. See `linux/screen_cast_portal.h`.
abstract class ScreenCastPortal {
  static const MethodChannel _channel = MethodChannel('bonitochat/screen_cast');

  static const Duration _selectionTimeout = Duration(minutes: 5);

  static final StreamController<({String session, bool success})> _selected =
      StreamController.broadcast();
  static final StreamController<String> _closed = StreamController.broadcast();

  static bool get isUsed => PlatformInfos.isWayland;

  /// The sessions which were ended by the desktop.
  static Stream<String> get onClosed => _closed.stream;

  /// Returns the session once the user has chosen what to share, or null if
  /// the dialog was cancelled. Must be called before the capture is started.
  static Future<String?> waitForSelection() async {
    _channel.setMethodCallHandler(_handleMethodCall);
    try {
      final selection = await _selected.stream.first.timeout(_selectionTimeout);
      return selection.success ? selection.session : null;
    } on TimeoutException {
      return null;
    }
  }

  static Future<void> _handleMethodCall(MethodCall call) async {
    final arguments = call.arguments as Map<Object?, Object?>;
    final session = arguments['session'] as String;
    switch (call.method) {
      case 'selected':
        _selected.add((
          session: session,
          success: arguments['success'] as bool,
        ));
      case 'closed':
        _closed.add(session);
    }
  }
}
