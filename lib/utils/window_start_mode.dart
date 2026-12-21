import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';

/// How the desktop window opens.
///
/// The native runners read the choice from the file `window-start-mode` in
/// [_configDirectory] before Flutter starts, so the window opens in the right
/// state from the first frame. Without the file they restore the state from
/// when the window was last closed.
enum WindowStartMode {
  /// Maximized if the window was maximized when it was last closed.
  remember,
  maximized,
  windowed;

  static bool get isSupported => PlatformInfos.isDesktop;

  static WindowStartMode get current =>
      fromName(AppSettings.windowStartMode.value);

  static WindowStartMode fromName(String name) => WindowStartMode.values
      .firstWhere((mode) => mode.name == name, orElse: () => remember);

  String localized(L10n l10n) => switch (this) {
    remember => l10n.windowStartRemember,
    maximized => l10n.windowStartMaximized,
    windowed => l10n.windowStartWindowed,
  };

  /// Must match the folders the runners in `linux/`, `windows/` and `macos/`
  /// use.
  static String? get _configDirectory {
    final env = Platform.environment;
    if (PlatformInfos.isLinux) {
      final configHome = env['XDG_CONFIG_HOME'] ?? '${env['HOME']}/.config';
      return '$configHome/bonitochat';
    }
    if (PlatformInfos.isWindows) {
      final appData = env['APPDATA'];
      return appData == null ? null : '$appData\\bonitochat';
    }
    if (PlatformInfos.isMacOS) {
      // Inside the sandbox HOME is the app's container.
      return '${env['HOME']}/Library/Application Support/bonitochat';
    }
    return null;
  }

  Future<void> save() async {
    await AppSettings.windowStartMode.setItem(name);
    await writeForRunner();
  }

  /// Hands the choice to the native runner for the next start.
  Future<void> writeForRunner() async {
    if (!isSupported) return;

    final directory = _configDirectory;
    if (directory == null) return;

    final file = File('$directory${Platform.pathSeparator}window-start-mode');
    try {
      if (this == remember) {
        if (await file.exists()) await file.delete();
        return;
      }

      await file.parent.create(recursive: true);
      await file.writeAsString(name);
    } on FileSystemException {
      return;
    }
  }
}
