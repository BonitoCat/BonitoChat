import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mime/mime.dart';

class AttachmentTray extends StatelessWidget {
  final ChatController controller;

  const AttachmentTray(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final List<XFile> attachments = controller.attachments;
    if (attachments.isEmpty) return const SizedBox.shrink();

    final ThemeData theme = Theme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 196,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            itemCount: attachments.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (BuildContext context, int i) => _AttachmentCard(
              key: ObjectKey(attachments[i]),
              file: attachments[i],
              onRemove: () => controller.removeAttachment(i),
            ),
          ),
        ),
        Divider(height: 1, color: theme.colorScheme.outlineVariant),
      ],
    );
  }
}

class _AttachmentCard extends StatefulWidget {
  final XFile file;
  final VoidCallback onRemove;

  const _AttachmentCard({
    required this.file,
    required this.onRemove,
    super.key,
  });

  @override
  State<_AttachmentCard> createState() => _AttachmentCardState();
}

class _AttachmentCardState extends State<_AttachmentCard> {
  late final String? _mimeType =
      widget.file.mimeType ?? lookupMimeType(widget.file.name);
  late final Future<Uint8List>? _bytes =
      _mimeType != null && _mimeType.startsWith('image/')
      ? widget.file.readAsBytes()
      : null;

  static const double _previewHeight = 140;
  static const double _minWidth = 120;
  static const double _maxWidth = 380;
  static const double _fileWidth = 176;

  double? _aspectRatio;

  @override
  void initState() {
    super.initState();
    _readAspectRatio();
  }

  Future<void> _readAspectRatio() async {
    final Future<Uint8List>? bytes = _bytes;
    if (bytes == null) return;

    try {
      final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
        await bytes,
      );
      final ui.ImageDescriptor descriptor = await ui.ImageDescriptor.encoded(
        buffer,
      );
      final double ratio = descriptor.width / descriptor.height;
      descriptor.dispose();
      buffer.dispose();
      if (!mounted || !ratio.isFinite || ratio <= 0) return;

      setState(() => _aspectRatio = ratio);
    } catch (_) {
      return;
    }
  }

  double get _cardWidth {
    final double? ratio = _aspectRatio;
    if (ratio == null) return _fileWidth;

    return (_previewHeight * ratio + 16).clamp(_minWidth, _maxWidth);
  }

  IconData get _fileIcon {
    final String type = _mimeType?.split('/').first ?? '';

    return switch (type) {
      'video' => Icons.movie_outlined,
      'audio' => Icons.audiotrack_outlined,
      'text' => Icons.description_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Future<Uint8List>? bytes = _bytes;

    final Widget fallback = Center(
      child: Icon(
        _fileIcon,
        size: 48,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );

    final Widget preview = bytes == null
        ? fallback
        : FutureBuilder<Uint8List>(
            future: bytes,
            builder: (BuildContext context, AsyncSnapshot<Uint8List> snapshot) {
              final Uint8List? data = snapshot.data;
              if (data == null) return fallback;

              return Image.memory(
                data,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => fallback,
              );
            },
          );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      width: _cardWidth,
      child: Material(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: preview,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    widget.file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),

            Positioned(
              top: 4,
              right: 4,
              child: Material(
                color: theme.colorScheme.surfaceContainer,
                borderRadius: BorderRadius.circular(6),
                elevation: 2,
                child: IconButton(
                  tooltip: L10n.of(context).remove,
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  color: theme.colorScheme.error,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: widget.onRemove,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
