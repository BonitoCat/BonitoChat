// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/policy_lists.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class SettingsPolicyLists extends StatefulWidget {
  const SettingsPolicyLists({super.key});

  @override
  State<SettingsPolicyLists> createState() => _SettingsPolicyListsState();
}

class _SettingsPolicyListsState extends State<SettingsPolicyLists> {
  final TextEditingController _controller = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final address = _controller.text.trim();
    if (!address.isValidMatrixIdStrict() ||
        !{'#', '!'}.contains(address.sigil)) {
      setState(() => _errorText = L10n.of(context).invalidInput);
      return;
    }

    setState(() => _errorText = null);
    final client = Matrix.of(context).client;
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => client.subscribeToPolicyList(address),
    );
    if (result.isError || !mounted) return;

    _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final client = Matrix.of(context).client;

    return Scaffold(
      appBar: AppBar(
        leading: const Center(child: BackButton()),
        title: Text(l10n.policyLists),
      ),
      body: MaxWidthBody(
        child: StreamBuilder(
          stream: client.onSync.stream,
          builder: (context, _) => Column(
            mainAxisSize: .min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: .min,
                  children: [
                    TextField(
                      controller: _controller,
                      autocorrect: false,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _add(),
                      decoration: InputDecoration(
                        errorText: _errorText,
                        hintText: '#block-list:domain.abc',
                        floatingLabelBehavior: FloatingLabelBehavior.always,
                        labelText: l10n.policyListAddress,
                        suffixIcon: IconButton(
                          tooltip: l10n.add,
                          icon: const Icon(Icons.add),
                          onPressed: _add,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(l10n.policyListsDescription),
                  ],
                ),
              ),
              Divider(color: theme.dividerColor),
              for (final roomId in client.policyListRoomIds)
                _buildListTile(context, client, roomId),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildListTile(BuildContext context, Client client, String roomId) {
    final l10n = L10n.of(context);
    final room = client.getRoomById(roomId);
    final name = room?.getLocalizedDisplayname(MatrixLocals(l10n)) ?? roomId;

    return ListTile(
      leading: Avatar(mxContent: room?.avatar, name: name),
      title: Text(name),
      subtitle: Text(
        l10n.policyListRules((room?.policyRules.length ?? 0).toString()),
      ),
      trailing: IconButton(
        tooltip: l10n.delete,
        icon: const Icon(Icons.delete_outlined),
        onPressed: () => showFutureLoadingDialog(
          context: context,
          future: () => client.unsubscribeFromPolicyList(roomId),
        ),
      ),
    );
  }
}
