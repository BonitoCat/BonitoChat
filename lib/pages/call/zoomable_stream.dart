import 'package:fluffychat/l10n/l10n.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:material_ui/material_ui.dart';

/// A video which can be zoomed by pinching, with the mouse wheel, or with a
/// double click, and moved by dragging while it is zoomed.
class ZoomableStream extends StatefulWidget {
  static const double maxScale = 8;
  static const double doubleTapScale = 2.5;

  /// Builds the video. The density is above 1 while zoomed in and tells how
  /// many more pixels than usual are needed.
  final Widget Function(BuildContext context, double density) builder;

  /// Only called while not zoomed in.
  final VoidCallback? onTap;

  /// Shown in the bottom right corner, next to the button for zooming out.
  final List<Widget> actions;

  const ZoomableStream({
    required this.builder,
    this.onTap,
    this.actions = const [],
    super.key,
  });

  /// Renders a track in the best quality for the current zoom.
  ZoomableStream.track(
    lk.VideoTrack track, {
    this.onTap,
    this.actions = const [],
    super.key,
  }) : builder = ((context, density) => lk.VideoTrackRenderer(
         track,
         fit: lk.VideoViewFit.contain,
         // The server chooses the quality by the size of the view, which does
         // not change when zooming.
         adaptiveStreamPixelDensity: density <= 1
             ? lk.AdaptiveStreamPixelDensity.auto
             : lk.AdaptiveStreamPixelDensity.fixed(
                 MediaQuery.devicePixelRatioOf(context) * density,
               ),
       ));

  @override
  State<ZoomableStream> createState() => _ZoomableStreamState();
}

class _ZoomableStreamState extends State<ZoomableStream> {
  final TransformationController _controller = TransformationController();
  TapDownDetails? _doubleTapDetails;
  Size? _size;
  double _density = 1;

  double get _scale => _controller.value.getMaxScaleOnAxis();

  bool get _zoomed => _scale > 1.01;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTransformed);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _wasZoomed = false;

  void _onTransformed() {
    // Whole steps, to not request another quality all the time.
    final density = _zoomed ? _scale.ceilToDouble() : 1.0;
    if (density == _density && _zoomed == _wasZoomed) return;
    setState(() {
      _density = density;
      _wasZoomed = _zoomed;
    });
  }

  void _reset() => _controller.value = Matrix4.identity();

  void _onDoubleTap() {
    final position = _doubleTapDetails?.localPosition;
    if (_zoomed || position == null) {
      _reset();
      return;
    }

    const scale = ZoomableStream.doubleTapScale;
    _controller.value = Matrix4.identity()
      ..translateByDouble(
        position.dx * (1 - scale),
        position.dy * (1 - scale),
        0,
        1,
      )
      ..scaleByDouble(scale, scale, 1, 1);
  }

  /// Keeps the same part visible when the size changes, e.g. when the device is
  /// rotated.
  void _onLayout(Size size) {
    final oldSize = _size;
    _size = size;
    if (oldSize == null || oldSize == size || oldSize.isEmpty || !_zoomed) {
      return;
    }

    final widthFactor = size.width / oldSize.width;
    final heightFactor = size.height / oldSize.height;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final translation = _controller.value.getTranslation();
      _controller.value = _controller.value.clone()
        ..setTranslationRaw(
          translation.x * widthFactor,
          translation.y * heightFactor,
          0,
        );
    });
  }

  @override
  Widget build(BuildContext context) {
    final actions = [
      if (_zoomed)
        StreamActionButton(
          icon: Icons.zoom_out_map,
          tooltip: L10n.of(context).resetZoom,
          onPressed: _reset,
        ),
      ...widget.actions,
    ];

    return Stack(
      fit: StackFit.expand,
      children: [
        MouseRegion(
          cursor: _zoomed
              ? SystemMouseCursors.grab
              : widget.onTap == null
              ? MouseCursor.defer
              : SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _zoomed ? null : widget.onTap,
            onDoubleTapDown: (details) => _doubleTapDetails = details,
            onDoubleTap: _onDoubleTap,
            child: LayoutBuilder(
              builder: (context, constraints) {
                _onLayout(constraints.biggest);
                return InteractiveViewer(
                  transformationController: _controller,
                  minScale: 1,
                  maxScale: ZoomableStream.maxScale,
                  // The preview of the own camera has gestures on its own.
                  child: IgnorePointer(
                    child: SizedBox.expand(
                      child: widget.builder(context, _density),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (actions.isNotEmpty)
          Positioned(
            right: 8,
            bottom: 8,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: actions,
            ),
          ),
      ],
    );
  }
}

class StreamActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  const StreamActionButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    super.key,
  });

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    style: IconButton.styleFrom(
      backgroundColor: Theme.of(
        context,
      ).colorScheme.surfaceBright.withAlpha(230),
      foregroundColor: Theme.of(context).colorScheme.onSurface,
    ),
    icon: Icon(icon),
    onPressed: onPressed,
  );
}
