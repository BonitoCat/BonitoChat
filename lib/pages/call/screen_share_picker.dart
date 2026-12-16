import 'dart:async';
import 'dart:typed_data';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/call/screen_share_quality.dart';
import 'package:fluffychat/utils/screen_cast_portal.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import 'package:material_ui/material_ui.dart';

class ScreenShareSelection {
  final lk.ScreenShareCaptureOptions? options;
  final lk.VideoPublishOptions? publishOptions;
  final ScreenShareQuality? quality;

  const ScreenShareSelection.share(
    lk.ScreenShareCaptureOptions this.options,
    lk.VideoPublishOptions this.publishOptions,
    ScreenShareQuality this.quality,
  );

  const ScreenShareSelection.stop()
    : options = null,
      publishOptions = null,
      quality = null;

  bool get stop => options == null;
}

class ScreenSharePicker extends StatefulWidget {
  final bool isSharing;

  const ScreenSharePicker({this.isSharing = false, super.key});

  static Future<ScreenShareSelection?> show(
    BuildContext context, {
    bool isSharing = false,
  }) => showDialog<ScreenShareSelection>(
    context: context,
    builder: (_) => ScreenSharePicker(isSharing: isSharing),
  );

  @override
  State<ScreenSharePicker> createState() => _ScreenSharePickerState();
}

class _ScreenSharePickerState extends State<ScreenSharePicker> {
  /// WebRTC has no window capturer for Wayland and crashes the whole app when
  /// the windows are requested anyway. There is only one placeholder source.
  /// What to share is chosen in a dialog of the desktop once sharing starts.
  static final List<SourceType> _types = [
    SourceType.Screen,
    if (!ScreenCastPortal.isUsed) SourceType.Window,
  ];

  final Map<String, DesktopCapturerSource> _sources = {};
  final List<StreamSubscription<DesktopCapturerSource>> _subscriptions = [];

  SourceType _type = SourceType.Screen;
  ScreenShareQuality _quality = ScreenShareQuality.load();
  String? _selectedId;
  bool _loading = true;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _subscriptions.add(desktopCapturer.onAdded.stream.listen(_putSource));
    _subscriptions.add(
      desktopCapturer.onRemoved.stream.listen((DesktopCapturerSource source) {
        if (!mounted) return;

        setState(() {
          _sources.remove(source.id);
          if (_selectedId == source.id) {
            _selectedId = null;
          }
        });
      }),
    );
    _subscriptions.add(
      desktopCapturer.onThumbnailChanged.stream.listen(_putSource),
    );
    _subscriptions.add(desktopCapturer.onNameChanged.stream.listen(_putSource));
    _loadSources();
    if (ScreenCastPortal.isUsed) return;

    _refreshTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      await desktopCapturer.updateSources(types: _types);
      _fetchMissingThumbnails();
    });
  }

  final Map<String, Uint8List> _thumbnails = {};
  final Set<String> _thumbnailRequests = {};

  Uint8List? _thumbnailFor(DesktopCapturerSource source) {
    final Uint8List? fresh = source.thumbnail;
    if (fresh != null && fresh.isNotEmpty) return fresh;

    return _thumbnails[source.id];
  }

  void _fetchMissingThumbnails() {
    for (final DesktopCapturerSource source in _sources.values) {
      if (_thumbnailFor(source) != null) continue;
      if (!_thumbnailRequests.add(source.id)) continue;

      _fetchThumbnail(source.id);
    }
  }

  Future<void> _fetchThumbnail(String sourceId) async {
    try {
      final Uint8List? bytes = await WebRTC.invokeMethod<Uint8List, dynamic>(
        'getDesktopSourceThumbnail',
        <String, dynamic>{
          'sourceId': sourceId,
          'thumbnailSize': <String, int>{'width': 320, 'height': 180},
        },
      );
      if (!mounted) return;
      if (bytes == null || bytes.isEmpty) return;

      setState(() {
        _thumbnails[sourceId] = bytes;
      });
    } catch (_) {
      return;
    } finally {
      _thumbnailRequests.remove(sourceId);
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    for (final StreamSubscription<DesktopCapturerSource> subscription
        in _subscriptions) {
      subscription.cancel();
    }
    super.dispose();
  }

  void _putSource(DesktopCapturerSource source) {
    if (!mounted) return;

    setState(() {
      _sources[source.id] = source;
    });
  }

  Future<void> _loadSources() async {
    setState(() {
      _loading = true;
    });

    final List<DesktopCapturerSource> sources = await desktopCapturer
        .getSources(types: _types, thumbnailSize: ThumbnailSize(320, 180));
    if (!mounted) return;

    final List<DesktopCapturerSource> screens = sources
        .where(
          (DesktopCapturerSource source) => source.type == SourceType.Screen,
        )
        .toList();
    setState(() {
      _loading = false;
      _sources
        ..clear()
        ..addEntries(
          sources.map(
            (DesktopCapturerSource source) => MapEntry(source.id, source),
          ),
        );
      if (screens.length == 1) {
        _selectedId = screens.single.id;
      }
    });
    if (!ScreenCastPortal.isUsed) _fetchMissingThumbnails();
  }

  void _switchType(SourceType type) {
    if (type == _type) return;

    setState(() {
      _type = type;
      _selectedId = null;
    });
  }

  String? _lastTapId;
  DateTime _lastTapTime = DateTime.fromMillisecondsSinceEpoch(0);

  void _onTileTap(String id) {
    final DateTime now = DateTime.now();
    final bool isDoubleClick =
        _lastTapId == id &&
        now.difference(_lastTapTime) < const Duration(milliseconds: 400);
    _lastTapId = id;
    _lastTapTime = now;

    if (isDoubleClick) {
      _share(id);
      return;
    }

    setState(() {
      _selectedId = id;
    });
  }

  void _share([String? sourceId]) {
    final String? id = sourceId ?? _selectedId;
    if (id == null) return;

    _quality.save();
    Navigator.of(context).pop(
      ScreenShareSelection.share(
        _quality.captureOptions(sourceId: id),
        _quality.publishOptions,
        _quality,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final L10n l10n = L10n.of(context);
    final List<DesktopCapturerSource> sources = _sources.values
        .where((DesktopCapturerSource source) => source.type == _type)
        .toList();

    return Dialog(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 620),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.screenShareChooseSource,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.close,
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            if (_types.length > 1)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: SegmentedButton<SourceType>(
                  segments: [
                    ButtonSegment(
                      value: SourceType.Screen,
                      icon: const Icon(Icons.monitor_outlined),
                      label: Text(l10n.screenShareScreens),
                    ),
                    ButtonSegment(
                      value: SourceType.Window,
                      icon: const Icon(Icons.web_asset_outlined),
                      label: Text(l10n.screenShareWindows),
                    ),
                  ],
                  selected: {_type},
                  onSelectionChanged: (Set<SourceType> selection) =>
                      _switchType(selection.single),
                ),
              ),

            const SizedBox(height: 12),

            if (ScreenCastPortal.isUsed)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Text(
                  l10n.screenSharePortalHint,
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                ),
              )
            else
              Flexible(
                child: SizedBox(
                  height: 380,
                  child: _loading
                      ? const Padding(
                          padding: EdgeInsets.all(48),
                          child: Center(
                            child: CircularProgressIndicator.adaptive(),
                          ),
                        )
                      : sources.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(48),
                          child: Center(child: Text(l10n.screenShareNoSources)),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 240,
                                mainAxisSpacing: 12,
                                crossAxisSpacing: 12,
                                childAspectRatio: 1.35,
                              ),
                          itemCount: sources.length,
                          itemBuilder: (context, i) => _SourceTile(
                            source: sources[i],
                            thumbnail: _thumbnailFor(sources[i]),
                            selected: sources[i].id == _selectedId,
                            onTap: () => _onTileTap(sources[i].id),
                          ),
                        ),
                ),
              ),

            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        l10n.screenShareQuality,
                        style: TextStyle(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      _QualityDropdown(
                        tooltip: l10n.screenShareResolution,
                        value: _quality.height,
                        values: ScreenShareQuality.heights,
                        label: (int height) =>
                            height == ScreenShareQuality.originalHeight
                            ? l10n.screenShareOriginal
                            : '${height}p',
                        onChanged: (int height) => setState(() {
                          _quality = _quality.copyWith(height: height);
                        }),
                      ),
                      _QualityDropdown(
                        tooltip: l10n.screenShareFrameRate,
                        value: _quality.frameRate,
                        values: ScreenShareQuality.frameRates,
                        label: (int frameRate) => '$frameRate fps',
                        onChanged: (int frameRate) => setState(() {
                          _quality = _quality.copyWith(frameRate: frameRate);
                        }),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (widget.isSharing) ...[
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.error,
                          ),
                          onPressed: () => Navigator.of(
                            context,
                          ).pop(const ScreenShareSelection.stop()),
                          icon: const Icon(Icons.stop_screen_share, size: 18),
                          label: Text(l10n.stopScreensharing),
                        ),
                      ] else
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(l10n.cancel),
                        ),
                      FilledButton.icon(
                        onPressed: _selectedId == null ? null : _share,
                        icon: const Icon(Icons.screen_share_outlined, size: 18),
                        label: Text(l10n.share),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QualityDropdown extends StatelessWidget {
  final String tooltip;
  final int value;
  final List<int> values;
  final String Function(int value) label;
  final ValueChanged<int> onChanged;

  const _QualityDropdown({
    required this.tooltip,
    required this.value,
    required this.values,
    required this.label,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: DropdownButton<int>(
      value: value,
      underline: const SizedBox.shrink(),
      borderRadius: BorderRadius.circular(8),
      items: [
        for (final int value in values)
          DropdownMenuItem(value: value, child: Text(label(value))),
      ],
      onChanged: (int? value) {
        if (value != null) onChanged(value);
      },
    ),
  );
}

class _SourceTile extends StatelessWidget {
  final DesktopCapturerSource source;
  final Uint8List? thumbnail;
  final bool selected;
  final VoidCallback onTap;

  const _SourceTile({
    required this.source,
    required this.thumbnail,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Uint8List? thumbnail = this.thumbnail;

    return Material(
      animationDuration: Duration.zero,
      color: theme.colorScheme.surfaceContainer,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          width: 2,
          color: selected ? theme.colorScheme.primary : Colors.transparent,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: ColoredBox(
                    color: Colors.black,
                    child: thumbnail == null || thumbnail.isEmpty
                        ? Icon(
                            source.type == SourceType.Screen
                                ? Icons.monitor_outlined
                                : Icons.web_asset_outlined,
                            color: Colors.white54,
                            size: 40,
                          )
                        : Image.memory(
                            thumbnail,
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                source.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
