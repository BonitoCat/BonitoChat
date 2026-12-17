// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_widgets_dialog.dart';
import 'package:fluffychat/pages/chat/scheduled_messages_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'matrix.dart';

enum ChatPopupMenuActions {
  details,
  encryption,
  leave,
  search,
  threads,
  jumpToDate,
  scheduledMessages,
  widgets,
}

class ChatSettingsPopupMenu extends StatefulWidget {
  final Room room;
  final bool displayChatDetails;
  final ChatController? chatController;

  const ChatSettingsPopupMenu(
    this.room,
    this.displayChatDetails, {
    this.chatController,
    super.key,
  });

  @override
  ChatSettingsPopupMenuState createState() => ChatSettingsPopupMenuState();
}

class ChatSettingsPopupMenuState extends State<ChatSettingsPopupMenu> {
  StreamSubscription? notificationChangeSub;

  @override
  void dispose() {
    notificationChangeSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    notificationChangeSub ??= Matrix.of(context).client.onSync.stream
        .where(
          (syncUpdate) =>
              syncUpdate.accountData?.any(
                (accountData) => accountData.type == 'm.push_rules',
              ) ??
              false,
        )
        .listen((u) => setState(() {}));
    final chatController = widget.chatController;
    return Stack(
      alignment: Alignment.center,
      children: [
        const SizedBox.shrink(),
        PopupMenuButton<ChatPopupMenuActions>(
          useRootNavigator: true,
          onSelected: (choice) async {
            switch (choice) {
              case ChatPopupMenuActions.leave:
                final l10n = L10n.of(context);
                final router = GoRouter.of(context);
                final confirmed = await showOkCancelAlertDialog(
                  context: context,
                  title: l10n.areYouSure,
                  message: l10n.archiveRoomDescription,
                  okLabel: l10n.leave,
                  cancelLabel: l10n.cancel,
                  isDestructive: true,
                );
                if (confirmed != OkCancelResult.ok) return;
                if (!context.mounted) return;
                final result = await showFutureLoadingDialog(
                  context: context,
                  future: () => widget.room.leave(),
                );
                if (result.error == null) {
                  router.go('/rooms');
                }

                break;
              case ChatPopupMenuActions.details:
                _showChatDetails();
                break;
              case ChatPopupMenuActions.search:
                context.go('/rooms/${widget.room.id}/search');
                break;
              case ChatPopupMenuActions.threads:
                widget.chatController?.showThreadsAction();
                break;
              case ChatPopupMenuActions.jumpToDate:
                widget.chatController?.jumpToDateAction();
                break;
              case ChatPopupMenuActions.scheduledMessages:
                showScheduledMessagesDialog(context, widget.room);
                break;
              case ChatPopupMenuActions.widgets:
                showChatWidgetsDialog(context, widget.room);
                break;
              case ChatPopupMenuActions.encryption:
                context.go('/rooms/${widget.room.id}/encryption');
                break;
            }
          },
          itemBuilder: (BuildContext context) => [
            if (widget.displayChatDetails && widget.room.membership == .join)
              PopupMenuItem<ChatPopupMenuActions>(
                value: ChatPopupMenuActions.details,
                child: Row(
                  children: [
                    const Icon(Icons.info_outline_rounded),
                    const SizedBox(width: 12),
                    Text(L10n.of(context).chatDetails),
                  ],
                ),
              ),
            if (widget.room.membership case .join || .leave)
              PopupMenuItem<ChatPopupMenuActions>(
                value: ChatPopupMenuActions.search,
                child: Row(
                  children: [
                    const Icon(Icons.search_outlined),
                    const SizedBox(width: 12),
                    Text(L10n.of(context).search),
                  ],
                ),
              ),
            if (widget.room.membership case .join || .leave)
              PopupMenuItem<ChatPopupMenuActions>(
                value: ChatPopupMenuActions.encryption,
                child: Row(
                  children: [
                    const Icon(Icons.lock_outlined),
                    const SizedBox(width: 12),
                    Text(L10n.of(context).encryption),
                  ],
                ),
              ),
            if (chatController != null && widget.room.membership == .join) ...[
              _buildItem(
                ChatPopupMenuActions.threads,
                Icons.forum_outlined,
                L10n.of(context).threads,
              ),
              _buildItem(
                ChatPopupMenuActions.jumpToDate,
                Icons.event_outlined,
                L10n.of(context).jumpToDate,
              ),
              if (chatController.supportsScheduledMessages)
                _buildItem(
                  ChatPopupMenuActions.scheduledMessages,
                  Icons.schedule_send_outlined,
                  L10n.of(context).scheduledMessages,
                ),
              _buildItem(
                ChatPopupMenuActions.widgets,
                Icons.widgets_outlined,
                L10n.of(context).chatWidgets,
              ),
            ],
            PopupMenuItem<ChatPopupMenuActions>(
              value: ChatPopupMenuActions.leave,
              child: Row(
                children: [
                  const Icon(Icons.delete_outlined),
                  const SizedBox(width: 12),
                  Text(L10n.of(context).leave),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  PopupMenuItem<ChatPopupMenuActions> _buildItem(
    ChatPopupMenuActions action,
    IconData icon,
    String label,
  ) => PopupMenuItem<ChatPopupMenuActions>(
    value: action,
    child: Row(children: [Icon(icon), const SizedBox(width: 12), Text(label)]),
  );

  void _showChatDetails() {
    if (GoRouterState.of(context).uri.path.endsWith('/details')) {
      context.go('/rooms/${widget.room.id}');
    } else {
      context.go('/rooms/${widget.room.id}/details');
    }
  }
}
