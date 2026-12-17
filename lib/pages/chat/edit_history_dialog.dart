// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/related_events_extension.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

Future<void> showEditHistoryDialog(BuildContext context, Event event) =>
    showAdaptiveBottomSheet(
      context: context,
      builder: (_) => EditHistoryDialog(event: event),
    );

class EditHistoryDialog extends StatefulWidget {
  final Event event;

  const EditHistoryDialog({required this.event, super.key});

  @override
  State<EditHistoryDialog> createState() => _EditHistoryDialogState();
}

class _EditHistoryDialogState extends State<EditHistoryDialog> {
  late final Future<List<Event>> _history = widget.event.room.loadEditHistory(
    widget.event,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.editHistory),
        leading: CloseButton(
          onPressed: Navigator.of(context, rootNavigator: false).pop,
        ),
      ),
      body: FutureBuilder(
        future: _history,
        builder: (context, snapshot) {
          final error = snapshot.error;
          if (error != null) {
            return Center(child: Text(error.toLocalizedString(context)));
          }

          final versions = snapshot.data;
          if (versions == null) {
            return const Center(child: CircularProgressIndicator.adaptive());
          }

          return ListView.separated(
            itemCount: versions.length,
            separatorBuilder: (_, _) =>
                Divider(height: 1, color: theme.dividerColor),
            itemBuilder: (context, i) {
              final version = versions[i];
              final time = version.originServerTs.localizedTime(context);
              return ListTile(
                title: SelectableText(
                  version.calcLocalizedBody(
                    MatrixLocals(l10n),
                    hideReply: true,
                  ),
                ),
                subtitle: Text(
                  i == versions.length - 1
                      ? '${l10n.originalMessage} · $time'
                      : time,
                ),
              );
            },
          );
        },
      ),
    );
  }
}
