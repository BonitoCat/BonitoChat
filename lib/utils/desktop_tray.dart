import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// How the window opens. Read by the native runner from
/// `$XDG_CONFIG_HOME/bonitochat/window-start-mode`.
enum WindowStartMode {
  /// Maximized if the window was maximized when it was last closed.
  remember,
  maximized,
  windowed;

  static WindowStartMode fromName(String name) => WindowStartMode.values
      .firstWhere((mode) => mode.name == name, orElse: () => remember);

  String localized(L10n l10n) => switch (this) {
    remember => l10n.windowStartRemember,
    maximized => l10n.windowStartMaximized,
    windowed => l10n.windowStartWindowed,
  };
}

abstract class DesktopTray {
  static const MethodChannel _channel = MethodChannel('bonitochat/tray');

  static final ValueNotifier<int> windowShown = ValueNotifier<int>(0);

  static final Map<String, StreamSubscription<SyncUpdate>> _syncSubscriptions =
      {};

  static List<Client> Function()? _clients;
  static Future<void> Function()? _onClose;
  static int _lastUnreadCount = -1;
  static String _lastIcon = '';
  static L10n? _l10n;

  static bool doNotDisturb = false;
  static bool _initialized = false;

  static bool isWindowVisible = true;

  static bool get isSupported => PlatformInfos.isLinux;

  /// [onClose] is called when the window is closed to the tray, and before the
  /// app quits.
  static Future<void> init(
    List<Client> Function() clients, {
    required Future<void> Function() onClose,
  }) async {
    if (!isSupported) return;
    if (_initialized) return;

    _initialized = true;
    _clients = clients;
    _onClose = onClose;
    _channel.setMethodCallHandler(_handleMethodCall);

    final L10n l10n = await lookupL10n(PlatformDispatcher.instance.locale);
    _l10n = l10n;
    try {
      await _channel.invokeMethod<void>('init', <String, Object>{
        'showLabel': l10n.open,
        'quitLabel': l10n.quitApp,
        'tooltip': 'BonitoChat',
      });
    } on MissingPluginException {
      return;
    }

    update();
    await setStartInTray(AppSettings.startInTray.value);
    await setWindowStartMode(
      WindowStartMode.fromName(AppSettings.windowStartMode.value),
    );

    final bool anyLoggedIn = clients().any(
      (Client client) => client.isLogged(),
    );
    if (anyLoggedIn) return;

    await showWindow();
  }

  static File _configFile(String name) {
    final String configHome =
        Platform.environment['XDG_CONFIG_HOME'] ??
        '${Platform.environment['HOME']}/.config';

    return File('$configHome/bonitochat/$name');
  }

  static File get _startVisibleMarker => _configFile('start-visible');

  static Future<void> setStartInTray(bool enabled) async {
    if (!isSupported) return;

    final File marker = _startVisibleMarker;
    try {
      if (enabled) {
        if (!await marker.exists()) return;

        await marker.delete();
        return;
      }

      await marker.parent.create(recursive: true);
      await marker.writeAsString('1');
    } on FileSystemException {
      return;
    }
  }

  static Future<void> setWindowStartMode(WindowStartMode mode) async {
    if (!isSupported) return;

    final File file = _configFile('window-start-mode');
    try {
      if (mode == WindowStartMode.remember) {
        if (!await file.exists()) return;

        await file.delete();
        return;
      }

      await file.parent.create(recursive: true);
      await file.writeAsString(mode.name);
    } on FileSystemException {
      return;
    }
  }

  static void watchClient(Client client) {
    if (!isSupported) return;

    _syncSubscriptions[client.clientName] ??= client.onSync.stream.listen(
      (_) => update(),
    );
    update();
  }

  static void unwatchClient(String clientName) {
    _syncSubscriptions.remove(clientName)?.cancel();
    update();
  }

  static void update() {
    if (!_initialized) return;

    final List<Client> clients = _clients?.call() ?? <Client>[];
    final int unreadCount = clients
        .where((Client client) => client.isLogged())
        .expand((Client client) => client.rooms)
        .where((Room room) => room.isUnreadOrInvited)
        .length;
    final String icon = doNotDisturb
        ? 'tray_dnd.png'
        : unreadCount > 0
        ? 'tray_unread.png'
        : 'tray.png';
    if (unreadCount == _lastUnreadCount && icon == _lastIcon) return;

    _lastUnreadCount = unreadCount;
    _lastIcon = icon;

    final String countText = unreadCount == 0 ? '' : ' ($unreadCount)';
    final String dndText = doNotDisturb && _l10n != null
        ? ' · ${_l10n!.doNotDisturb}'
        : '';
    _channel.invokeMethod<void>('setUnread', <String, Object>{
      'icon': icon,
      'tooltip': 'BonitoChat$countText$dndText',
    });
  }

  static void setDoNotDisturb(bool enabled) {
    if (doNotDisturb == enabled) return;

    doNotDisturb = enabled;
    update();
  }

  static Object? _titleOwner;
  static String _lastTitle = '';

  static void setWindowTitle(String? roomName, {required Object owner}) {
    if (!isSupported) return;

    _titleOwner = owner;
    _applyTitle(
      roomName == null || roomName.isEmpty
          ? 'BonitoChat'
          : 'BonitoChat | $roomName',
    );
  }

  static void clearWindowTitle({required Object owner}) {
    if (!identical(_titleOwner, owner)) return;

    _titleOwner = null;
    _applyTitle('BonitoChat');
  }

  static void _applyTitle(String title) {
    if (title == _lastTitle) return;

    _lastTitle = title;
    _channel
        .invokeMethod<void>('setTitle', <String, Object>{'title': title})
        .catchError((Object _) => null);
  }

  static Future<void> showWindow() async {
    if (!_initialized) return;

    await _channel.invokeMethod<void>('showWindow');
  }

  static Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method == 'windowHidden') {
      isWindowVisible = false;
      return null;
    }
    if (call.method == 'windowClosed' || call.method == 'prepareQuit') {
      await _onClose?.call();
      return null;
    }
    if (call.method != 'windowShown') return null;

    isWindowVisible = true;
    setDoNotDisturb(false);
    windowShown.value++;
    return null;
  }
}
