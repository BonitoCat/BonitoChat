import 'dart:async';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/call/zoomable_stream.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:window_manager/window_manager.dart';

/// Shows nothing but one stream, on the whole screen.
///
/// The window or the device is in full screen mode as long as this exists.
class FullscreenStream extends StatefulWidget {
  final lk.VideoTrack track;
  final VoidCallback onClose;

  /// Whether the stream is wider than high, or null if unknown.
  final bool? landscape;

  const FullscreenStream({
    required this.track,
    required this.onClose,
    this.landscape,
    super.key,
  });

  @override
  State<FullscreenStream> createState() => _FullscreenStreamState();
}

class _FullscreenStreamState extends State<FullscreenStream> {
  static const Duration _hideControlsAfter = Duration(seconds: 3);

  bool _controlsVisible = true;
  Timer? _hideTimer;
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _setFullscreen(true);
    _showControls();
    // Autofocus would not take the focus away from the message input.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _focusNode.dispose();
    _setFullscreen(false);
    // The stream may have ended, then the owner does not know about it yet.
    final onClose = widget.onClose;
    WidgetsBinding.instance.addPostFrameCallback((_) => onClose());
    super.dispose();
  }

  Future<void> _setFullscreen(bool fullscreen) async {
    final landscape = widget.landscape;
    try {
      if (PlatformInfos.isDesktop) {
        await windowManager.ensureInitialized();
        await windowManager.setFullScreen(fullscreen);
        return;
      }
      if (!PlatformInfos.isMobile) return;

      await SystemChrome.setEnabledSystemUIMode(
        fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
      // An empty list allows all orientations again.
      await SystemChrome.setPreferredOrientations([
        if (fullscreen && landscape == true) ...[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      ]);
    } catch (e, s) {
      Logs().w('Unable to change the full screen mode', e, s);
    }
  }

  void _showControls() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_hideControlsAfter, () {
      if (mounted) setState(() => _controlsVisible = false);
    });
    if (!_controlsVisible) setState(() => _controlsVisible = true);
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
      },
      child: Focus(
        focusNode: _focusNode,
        child: MouseRegion(
          cursor: _controlsVisible
              ? MouseCursor.defer
              : SystemMouseCursors.none,
          child: Listener(
            onPointerHover: (_) => _showControls(),
            onPointerDown: (_) => _showControls(),
            child: ColoredBox(
              color: Colors.black,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ZoomableStream.track(widget.track),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: SafeArea(
                      child: IgnorePointer(
                        ignoring: !_controlsVisible,
                        child: AnimatedOpacity(
                          opacity: _controlsVisible ? 1 : 0,
                          duration: FluffyThemes.animationDuration,
                          child: StreamActionButton(
                            icon: Icons.fullscreen_exit,
                            tooltip: L10n.of(context).exitFullscreen,
                            onPressed: widget.onClose,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
