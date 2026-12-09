// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer_view.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/show_scaffold_dialog.dart';
import 'package:fluffychat/widgets/share_scaffold_dialog.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../utils/matrix_sdk_extensions/event_extension.dart';

class ImageViewer extends StatefulWidget {
  final Event event;
  final Timeline? timeline;
  final BuildContext outerContext;

  const ImageViewer(
    this.event, {
    required this.outerContext,
    this.timeline,
    super.key,
  });

  @override
  ImageViewerController createState() => ImageViewerController();
}

class ImageViewerController extends State<ImageViewer> {
  final FocusNode focusNode = FocusNode();

  final TransformationController transformationController =
      TransformationController();

  final GlobalKey viewportKey = GlobalKey();

  static const double maxZoom = 10.0;

  static const double doubleTapZoom = 2.5;

  Offset? _doubleTapGlobalPosition;

  bool _wasZoomed = false;

  bool get isZoomed =>
      transformationController.value.getMaxScaleOnAxis() > 1.01;

  void _onTransformationChanged() {
    final bool zoomed = isZoomed;
    if (zoomed == _wasZoomed) return;

    _wasZoomed = zoomed;
    setState(() {});
  }

  Size get _viewportSize {
    final RenderObject? renderObject = viewportKey.currentContext
        ?.findRenderObject();
    if (renderObject is! RenderBox) return MediaQuery.sizeOf(context);

    return renderObject.size;
  }

  Offset? _toViewport(Offset globalPosition) {
    final RenderObject? renderObject = viewportKey.currentContext
        ?.findRenderObject();
    if (renderObject is! RenderBox) return null;

    return renderObject.globalToLocal(globalPosition);
  }

  void zoomBy(double factor, [Offset? viewportFocalPoint]) {
    final Offset center =
        viewportFocalPoint ?? _viewportSize.center(Offset.zero);
    final double current = transformationController.value.getMaxScaleOnAxis();
    final double target = (current * factor).clamp(1.0, maxZoom);
    if (target <= 1.0) {
      resetZoom();
      return;
    }

    final double relative = target / current;
    final Matrix4 zoom = Matrix4.translationValues(center.dx, center.dy, 0)
        .multiplied(Matrix4.diagonal3Values(relative, relative, 1))
        .multiplied(Matrix4.translationValues(-center.dx, -center.dy, 0));
    transformationController.value = zoom.multiplied(
      transformationController.value,
    );
  }

  void zoomIn() => zoomBy(1.5);

  void zoomOut() => zoomBy(1 / 1.5);

  void resetZoom() {
    transformationController.value = Matrix4.identity();
  }

  void onDoubleTapDown(TapDownDetails details) {
    _doubleTapGlobalPosition = details.globalPosition;
  }

  void onDoubleTap() {
    if (isZoomed) {
      resetZoom();
      return;
    }

    final Offset? globalPosition = _doubleTapGlobalPosition;
    final Offset? focalPoint = globalPosition == null
        ? null
        : _toViewport(globalPosition);
    zoomBy(doubleTapZoom, focalPoint);
  }

  void onPageChanged(int index) {
    resetZoom();
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    transformationController.addListener(_onTransformationChanged);
    allEvents =
        widget.timeline?.events
            .where(
              (event) => {
                MessageTypes.Image,
                MessageTypes.Sticker,
                if (PlatformInfos.supportsVideoPlayer) MessageTypes.Video,
              }.contains(event.messageType),
            )
            .toList()
            .reversed
            .toList() ??
        [widget.event];
    var index = allEvents.indexWhere(
      (event) => event.eventId == widget.event.eventId,
    );
    if (index < 0) index = 0;
    pageController = PageController(initialPage: index);
  }

  late final PageController pageController;

  late final List<Event> allEvents;

  void onKeyEvent(KeyEvent event) {
    if (event is KeyUpEvent) return;

    switch (event.logicalKey) {
      case LogicalKeyboardKey.add:
      case LogicalKeyboardKey.equal:
      case LogicalKeyboardKey.numpadAdd:
        zoomIn();
        return;
      case LogicalKeyboardKey.minus:
      case LogicalKeyboardKey.numpadSubtract:
        zoomOut();
        return;
      case LogicalKeyboardKey.digit0:
      case LogicalKeyboardKey.numpad0:
        resetZoom();
        return;
    }

    if (event is KeyRepeatEvent) return;

    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        if (canGoBack) prevImage();
        break;
      case LogicalKeyboardKey.arrowRight:
        if (canGoNext) nextImage();
        break;
    }
  }

  Future<void> prevImage() async {
    await pageController.previousPage(
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> nextImage() async {
    await pageController.nextPage(
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
    );
    if (!mounted) return;
    setState(() {});
  }

  int get _index => pageController.page?.toInt() ?? 0;

  Event get currentEvent => allEvents[_index];

  bool get canGoNext => _index < allEvents.length - 1;

  bool get canGoBack => _index > 0;

  /// Forward this image to another room.
  void forwardAction() => showScaffoldDialog(
    context: context,
    builder: (context) =>
        ShareScaffoldDialog(items: [ContentShareItem(currentEvent.content)]),
  );

  /// Save this file with a system call.
  void saveFileAction(BuildContext context) => currentEvent.saveFile(context);

  /// Save this file with a system call.
  void shareFileAction(BuildContext context) => currentEvent.shareFile(context);

  static const maxScaleFactor = 1.5;

  /// Go back if user swiped it away
  void onInteractionEnds(ScaleEndDetails endDetails) {
    if (isZoomed) return;

    if (PlatformInfos.usesTouchscreen == false) {
      if (endDetails.velocity.pixelsPerSecond.dy >
          MediaQuery.sizeOf(context).height * maxScaleFactor) {
        Navigator.of(context, rootNavigator: false).pop();
      }
    }
  }

  @override
  void dispose() {
    transformationController.removeListener(_onTransformationChanged);
    transformationController.dispose();
    focusNode.dispose();
    pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ImageViewerView(this);
}
