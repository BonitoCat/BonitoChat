// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/widget_url.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:url_launcher/url_launcher.dart';

const String _widgetEventType = 'im.vector.modular.widgets';

Future<void> showChatWidgetsDialog(BuildContext context, Room room) =>
    showAdaptiveBottomSheet(
      context: context,
      builder: (_) => ChatWidgetsDialog(room: room),
    );

class ChatWidgetsDialog extends StatelessWidget {
  final Room room;

  const ChatWidgetsDialog({required this.room, super.key});

  Future<void> _open(BuildContext context, MatrixWidget widget) async {
    final l10n = L10n.of(context);
    final result = await showFutureLoadingDialog(
      context: context,
      future: widget.resolveUrl,
    );
    if (result.isError || !context.mounted) return;

    final url = result.result;
    if (url == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.cantOpenUri(widget.url))));
      return;
    }

    final consent = await showOkCancelAlertDialog(
      context: context,
      title: l10n.openChatWidget,
      message: l10n.openChatWidgetDescription(url.toString()),
      okLabel: l10n.open,
      cancelLabel: l10n.cancel,
    );
    if (consent != OkCancelResult.ok) return;

    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  Future<void> _add(BuildContext context) async {
    final l10n = L10n.of(context);
    final address = await showTextInputDialog(
      context: context,
      title: l10n.addChatWidget,
      labelText: l10n.chatWidgetAddress,
      hintText: 'https://...',
      keyboardType: TextInputType.url,
      autocorrect: false,
      okLabel: l10n.next,
      cancelLabel: l10n.cancel,
      validator: (input) =>
          _parseAddress(input) == null ? l10n.invalidInput : null,
    );
    if (address == null || !context.mounted) return;

    final url = _parseAddress(address);
    if (url == null) return;

    final name = await showTextInputDialog(
      context: context,
      title: l10n.addChatWidget,
      labelText: l10n.name,
      initialText: url.host,
      okLabel: l10n.ok,
      cancelLabel: l10n.cancel,
      validator: (input) => input.trim().isEmpty ? l10n.invalidInput : null,
    );
    if (name == null || name.trim().isEmpty || !context.mounted) return;

    await showFutureLoadingDialog(
      context: context,
      future: () => room.addWidget(MatrixWidget.custom(room, name.trim(), url)),
    );
  }

  static Uri? _parseAddress(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;

    return uri;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final canEdit = room.canChangeStateEvent(_widgetEventType);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.chatWidgets),
        leading: CloseButton(
          onPressed: Navigator.of(context, rootNavigator: false).pop,
        ),
        actions: [
          if (canEdit)
            IconButton(
              tooltip: l10n.addChatWidget,
              icon: const Icon(Icons.add_outlined),
              onPressed: () => _add(context),
            ),
        ],
      ),
      body: StreamBuilder(
        stream: room.client.onRoomState.stream.where(
          (update) => update.roomId == room.id,
        ),
        builder: (context, _) {
          final widgets = room.widgets;
          if (widgets.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(l10n.noChatWidgets, textAlign: TextAlign.center),
              ),
            );
          }

          return ListView.builder(
            itemCount: widgets.length,
            itemBuilder: (context, i) {
              final widget = widgets[i];
              final id = widget.id;
              return ListTile(
                leading: const Icon(Icons.widgets_outlined),
                title: Text(widget.name ?? widget.type),
                subtitle: Text(
                  Uri.tryParse(widget.url)?.host ?? widget.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _open(context, widget),
                trailing: canEdit && id != null
                    ? IconButton(
                        tooltip: l10n.delete,
                        icon: const Icon(Icons.delete_outlined),
                        onPressed: () => showFutureLoadingDialog(
                          context: context,
                          future: () => room.deleteWidget(id),
                        ),
                      )
                    : null,
              );
            },
          );
        },
      ),
    );
  }
}
