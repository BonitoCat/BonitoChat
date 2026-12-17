// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/map_bubble.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/live_location.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/related_events_extension.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class LiveLocationContent extends StatefulWidget {
  final Event event;
  final Timeline timeline;
  final Color textColor;

  const LiveLocationContent({
    required this.event,
    required this.timeline,
    required this.textColor,
    super.key,
  });

  @override
  State<LiveLocationContent> createState() => _LiveLocationContentState();
}

class _LiveLocationContentState extends State<LiveLocationContent> {
  List<Event> _loadedBeacons = [];
  Timer? _endTimer;

  @override
  void initState() {
    super.initState();
    _loadLatestBeacon();

    final remaining = widget.event.liveLocationEnd.difference(DateTime.now());
    if (remaining.isNegative) return;

    _endTimer = Timer(remaining, () {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _endTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadLatestBeacon() async {
    final event = widget.event;
    if (!event.status.isSynced) return;

    try {
      final response = await event.room.client.getRelatingEventsWithRelType(
        event.room.id,
        event.eventId,
        RelationshipTypes.reference,
        limit: 1,
      );
      final beacons = await Future.wait(
        response.chunk.map(event.room.decryptMatrixEvent),
      );
      if (!mounted) return;
      setState(() => _loadedBeacons = beacons);
    } catch (e, s) {
      Logs().d('Unable to load the latest live location', e, s);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final event = widget.event;
    final isActive = event.isLiveLocationActive;
    final position = event.latestLiveLocation([
      ..._loadedBeacons,
      ...event.aggregatedEvents(widget.timeline, RelationshipTypes.reference),
    ]);

    return Column(
      crossAxisAlignment: .start,
      mainAxisSize: .min,
      children: [
        if (position != null)
          MapBubble(
            key: ValueKey(position.geoUri),
            latitude: position.latitude,
            longitude: position.longitude,
            onTap: () => UrlLauncher(context, position.geoUri).launchUrl(),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Wrap(
            crossAxisAlignment: .center,
            spacing: 8,
            children: [
              Icon(
                isActive
                    ? Icons.share_location_outlined
                    : Icons.location_off_outlined,
                color: widget.textColor,
              ),
              Text(switch ((isActive, position)) {
                (false, _) => l10n.liveLocationEnded,
                (true, null) => l10n.waitingForLiveLocation,
                (true, _) => l10n.liveLocationUntil(
                  event.liveLocationEnd.localizedTimeShort(context),
                ),
              }, style: TextStyle(color: widget.textColor)),
              if (isActive && event.senderId == event.room.client.userID)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: widget.textColor,
                  ),
                  onPressed: () => showFutureLoadingDialog(
                    context: context,
                    future: () => LiveLocationSharer.stop(event.room),
                  ),
                  child: Text(l10n.stopSharingLocation),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
