// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/utils/link_preview.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class LinkPreviewCard extends StatefulWidget {
  final Client client;
  final Uri url;
  final Color textColor;
  final Color linkColor;

  const LinkPreviewCard({
    required this.client,
    required this.url,
    required this.textColor,
    required this.linkColor,
    super.key,
  });

  @override
  State<LinkPreviewCard> createState() => _LinkPreviewCardState();
}

class _LinkPreviewCardState extends State<LinkPreviewCard> {
  late Future<LinkPreview?> _preview = _load();

  Future<LinkPreview?> _load() =>
      LinkPreviewLoader.load(widget.client, widget.url);

  @override
  void didUpdateWidget(LinkPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url == widget.url && oldWidget.client == widget.client) {
      return;
    }
    _preview = _load();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _preview,
    builder: (context, snapshot) {
      final preview = snapshot.data;
      if (preview == null) return const SizedBox.shrink();

      return _buildCard(context, preview);
    },
  );

  Widget _buildCard(BuildContext context, LinkPreview preview) {
    final title = preview.title;
    final description = preview.description;
    final image = preview.image;

    return Container(
      constraints: const BoxConstraints(maxWidth: 400),
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: widget.textColor.withAlpha(16),
        borderRadius: BorderRadius.circular(AppConfig.borderRadius / 2),
      ),
      clipBehavior: Clip.hardEdge,
      child: InkWell(
        onTap: () => UrlLauncher(context, preview.url.toString()).launchUrl(),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            crossAxisAlignment: .start,
            mainAxisSize: .min,
            children: [
              Flexible(
                child: Column(
                  crossAxisAlignment: .start,
                  mainAxisSize: .min,
                  children: [
                    Text(
                      preview.siteName ?? preview.url.host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppConfig.messageFontSize * 0.75,
                        color: widget.textColor.withAlpha(180),
                      ),
                    ),
                    if (title != null)
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: widget.linkColor,
                        ),
                      ),
                    if (description != null)
                      Text(
                        description,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppConfig.messageFontSize * 0.85,
                          color: widget.textColor,
                        ),
                      ),
                  ],
                ),
              ),
              if (image != null) ...[
                const SizedBox(width: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(
                    AppConfig.borderRadius / 4,
                  ),
                  child: MxcImage(
                    client: widget.client,
                    uri: image,
                    width: 72,
                    height: 72,
                    fit: BoxFit.cover,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
