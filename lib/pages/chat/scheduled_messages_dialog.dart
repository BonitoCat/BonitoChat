// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/scheduled_messages.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

Future<void> showScheduledMessagesDialog(BuildContext context, Room room) =>
    showAdaptiveBottomSheet(
      context: context,
      builder: (_) => ScheduledMessagesDialog(room: room),
    );

Future<DateTime?> pickScheduleTime(BuildContext context) async {
  final now = DateTime.now();
  final date = await showDatePicker(
    context: context,
    initialDate: now,
    firstDate: now,
    lastDate: now.add(const Duration(days: 365)),
  );
  if (date == null || !context.mounted) return null;

  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
  );
  if (time == null) return null;

  return DateTime(date.year, date.month, date.day, time.hour, time.minute);
}

class ScheduledMessagesDialog extends StatefulWidget {
  final Room room;

  const ScheduledMessagesDialog({required this.room, super.key});

  @override
  State<ScheduledMessagesDialog> createState() =>
      _ScheduledMessagesDialogState();
}

class _ScheduledMessagesDialogState extends State<ScheduledMessagesDialog> {
  late Future<List<ScheduledMessage>> _messages = widget.room
      .loadScheduledMessages();

  Future<void> _perform(
    ScheduledMessage message,
    DelayedEventAction action,
  ) async {
    await showFutureLoadingDialog(
      context: context,
      future: () =>
          widget.room.client.manageDelayedEvent(message.delayId, action),
    );
    if (!mounted) return;
    setState(() {
      _messages = widget.room.loadScheduledMessages();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.scheduledMessages),
        leading: CloseButton(
          onPressed: Navigator.of(context, rootNavigator: false).pop,
        ),
      ),
      body: FutureBuilder(
        future: _messages,
        builder: (context, snapshot) {
          final error = snapshot.error;
          if (error != null) {
            return Center(child: Text(error.toLocalizedString(context)));
          }

          final messages = snapshot.data;
          if (messages == null) {
            return const Center(child: CircularProgressIndicator.adaptive());
          }
          if (messages.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  l10n.noScheduledMessages,
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }

          return ListView.builder(
            itemCount: messages.length,
            itemBuilder: (context, i) => ListTile(
              leading: const Icon(Icons.schedule_send_outlined),
              title: Text(
                messages[i].body ?? l10n.encrypted,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(messages[i].sendAt.localizedTime(context)),
              trailing: Row(
                mainAxisSize: .min,
                children: [
                  IconButton(
                    tooltip: l10n.sendNow,
                    icon: const Icon(Icons.send_outlined),
                    onPressed: () =>
                        _perform(messages[i], DelayedEventAction.send),
                  ),
                  IconButton(
                    tooltip: l10n.delete,
                    icon: const Icon(Icons.delete_outlined),
                    onPressed: () =>
                        _perform(messages[i], DelayedEventAction.cancel),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
