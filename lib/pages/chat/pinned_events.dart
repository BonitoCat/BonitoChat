// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_app_bar_list_tile.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/hover_builder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class PinnedEvents extends StatelessWidget {
  final ChatController controller;

  const PinnedEvents(this.controller, {super.key});

  Future<void> _displayPinnedEventsPanel(BuildContext context) async {
    final String? eventId = FluffyThemes.isColumnMode(context)
        ? await showGeneralDialog<String>(
            context: context,
            barrierDismissible: true,
            barrierLabel: L10n.of(context).close,
            barrierColor: Colors.black26,
            transitionDuration: FluffyThemes.animationDuration,
            pageBuilder: (dialogContext, _, _) => SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.only(top: 112, right: 16),
                  child: PinnedMessagesPanel(controller: controller),
                ),
              ),
            ),
          )
        : await showModalBottomSheet<String>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: true,
            builder: (sheetContext) => PinnedMessagesPanel(
              controller: controller,
              asBottomSheet: true,
            ),
          );

    if (eventId == null) return;

    controller.scrollToEventId(eventId);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<String> pinnedEventIds = controller.room.pinnedEventIds;

    if (pinnedEventIds.isEmpty || controller.activeThreadId != null) {
      return const SizedBox.shrink();
    }

    return FutureBuilder<Event?>(
      future: controller.room.getEventById(pinnedEventIds.last),
      builder: (context, snapshot) {
        final Event? event = snapshot.data;
        return ChatAppBarListTile(
          title: event == null
              ? L10n.of(context).loadingPleaseWait
              : L10n.of(context).senderMessage(
                  event.senderId == event.room.client.userID
                      ? L10n.of(context).you
                      : event.senderFromMemoryOrFallback.calcDisplayname(),
                  event
                      .calcLocalizedBody(
                        MatrixLocals(L10n.of(context)),
                        hideReply: true,
                      )
                      .replaceAll('\n', ' '),
                ),
          leading: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Icon(
              Icons.push_pin,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          trailing: pinnedEventIds.length > 1
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    '${pinnedEventIds.length}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                )
              : null,
          onTap: () => _displayPinnedEventsPanel(context),
        );
      },
    );
  }
}

class PinnedMessagesPanel extends StatefulWidget {
  final ChatController controller;
  final bool asBottomSheet;

  const PinnedMessagesPanel({
    required this.controller,
    this.asBottomSheet = false,
    super.key,
  });

  @override
  State<PinnedMessagesPanel> createState() => _PinnedMessagesPanelState();
}

class _PinnedMessagesPanelState extends State<PinnedMessagesPanel> {
  late Future<List<Event>> _eventsFuture;

  StreamSubscription<SyncUpdate>? _syncSubscription;

  String _pinnedSignature = '';

  Room get _room => widget.controller.room;

  @override
  void initState() {
    super.initState();
    _pinnedSignature = _room.pinnedEventIds.join(',');
    _eventsFuture = _loadEvents();
    _syncSubscription = _room.client.onSync.stream.listen(_onSync);
  }

  @override
  void dispose() {
    _syncSubscription?.cancel();
    super.dispose();
  }

  void _onSync(SyncUpdate _) {
    final String signature = _room.pinnedEventIds.join(',');
    if (signature == _pinnedSignature) return;

    _pinnedSignature = signature;
    setState(() {
      _eventsFuture = _loadEvents();
    });
  }

  Future<List<Event>> _loadEvents() async {
    final List<Event?> events = await Future.wait(
      _room.pinnedEventIds.reversed.map(_room.getEventById),
    );
    return events.whereType<Event>().toList();
  }

  Future<void> _unpin(Event event) async {
    await widget.controller.unpinEvent(event.eventId);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final L10n l10n = L10n.of(context);
    final bool canUnpin = _room.canSendEvent(EventTypes.RoomPinnedEvents);

    final Widget header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
      child: Row(
        children: [
          Icon(Icons.push_pin, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.pinnedMessages,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (!widget.asBottomSheet)
            IconButton(
              tooltip: l10n.close,
              icon: const Icon(Icons.close, size: 20),
              onPressed: () => Navigator.of(context).pop(),
            ),
        ],
      ),
    );

    final Widget list = FutureBuilder<List<Event>>(
      future: _eventsFuture,
      builder: (context, snapshot) {
        final List<Event>? events = snapshot.data;
        if (events == null) {
          return const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator.adaptive()),
          );
        }
        if (events.isEmpty) {
          return Padding(
            padding: const EdgeInsets.all(32),
            child: Center(
              child: Text(
                l10n.noMessagesYet,
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          );
        }

        return ListView.separated(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          itemCount: events.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (context, i) => _PinnedMessageCard(
            event: events[i],
            onJump: () => Navigator.of(context).pop(events[i].eventId),
            onUnpin: canUnpin ? () => _unpin(events[i]) : null,
          ),
        );
      },
    );

    if (widget.asBottomSheet) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Flexible(child: list),
        ],
      );
    }

    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      elevation: 8,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 440,
          minWidth: 440,
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            Flexible(child: list),
          ],
        ),
      ),
    );
  }
}

class _PinnedMessageCard extends StatelessWidget {
  final Event event;
  final VoidCallback onJump;
  final VoidCallback? onUnpin;

  const _PinnedMessageCard({
    required this.event,
    required this.onJump,
    required this.onUnpin,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final L10n l10n = L10n.of(context);
    final User sender = event.senderFromMemoryOrFallback;
    final String body = event
        .calcLocalizedBody(
          MatrixLocals(l10n),
          hideReply: true,
          plaintextBody: true,
          removeMarkdown: true,
        )
        .trim();
    final VoidCallback? onUnpin = this.onUnpin;

    return HoverBuilder(
      builder: (context, hovered) => Material(
        color: hovered
            ? theme.colorScheme.surfaceContainerHigh
            : theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onJump,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Avatar(
                  mxContent: sender.avatarUrl,
                  name: sender.calcDisplayname(),
                  size: 32,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              sender.calcDisplayname(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            event.originServerTs.localizedTime(context),
                            style: TextStyle(
                              fontSize: 11,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        body,
                        maxLines: 8,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                AnimatedOpacity(
                  opacity: hovered || !FluffyThemes.isCompact ? 1 : 0,
                  duration: FluffyThemes.animationDuration,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: onJump,
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          textStyle: const TextStyle(fontSize: 12),
                        ),
                        child: Text(l10n.jump),
                      ),
                      if (onUnpin != null)
                        IconButton(
                          tooltip: l10n.unpin,
                          visualDensity: VisualDensity.compact,
                          iconSize: 18,
                          icon: const Icon(Icons.close),
                          onPressed: onUnpin,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
