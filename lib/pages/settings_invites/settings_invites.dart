// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/invite_permissions.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:material_ui/material_ui.dart';

class SettingsInvites extends StatefulWidget {
  const SettingsInvites({super.key});

  @override
  State<SettingsInvites> createState() => _SettingsInvitesState();
}

class _SettingsInvitesState extends State<SettingsInvites> {
  late final Future<InvitePermissionSupport> _support = Matrix.of(
    context,
  ).client.getInvitePermissionSupport();

  Future<void> _save(
    InvitePermissions permissions,
    InvitePermissionSupport support,
  ) async {
    final client = Matrix.of(context).client;
    await showFutureLoadingDialog(
      context: context,
      future: () => client.setInvitePermissions(permissions, support),
    );
  }

  Future<String?> _askForEntry(String title) async {
    final l10n = L10n.of(context);
    final entry = await showTextInputDialog(
      context: context,
      title: title,
      labelText: l10n.userIdOrServer,
      hintText: '@user:domain.abc',
      autocorrect: false,
      okLabel: l10n.add,
      cancelLabel: l10n.cancel,
      validator: (input) => InvitePermissions.isValidEntry(input.trim())
          ? null
          : l10n.invalidInput,
    );
    final trimmed = entry?.trim();
    if (trimmed == null || !InvitePermissions.isValidEntry(trimmed)) {
      return null;
    }

    return trimmed;
  }

  List<Widget> _buildEntries({
    required String title,
    required Set<String> entries,
    required void Function(Set<String> entries) onChanged,
  }) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);

    return [
      Divider(color: theme.dividerColor),
      ListTile(
        title: Text(
          title,
          style: TextStyle(
            color: theme.colorScheme.secondary,
            fontWeight: FontWeight.bold,
          ),
        ),
        trailing: IconButton(
          tooltip: l10n.add,
          icon: const Icon(Icons.add_outlined),
          onPressed: () async {
            final entry = await _askForEntry(title);
            if (entry == null || !mounted) return;
            onChanged({...entries, entry});
          },
        ),
      ),
      for (final entry in entries)
        ListTile(
          leading: Icon(
            entry.startsWith('@') ? Icons.person_outlined : Icons.dns_outlined,
          ),
          title: Text(entry),
          trailing: IconButton(
            tooltip: l10n.delete,
            icon: const Icon(Icons.delete_outlined),
            onPressed: () => onChanged(entries.difference({entry})),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final client = Matrix.of(context).client;

    return Scaffold(
      appBar: AppBar(
        leading: const Center(child: BackButton()),
        title: Text(l10n.invitePermissions),
      ),
      body: MaxWidthBody(
        child: FutureBuilder(
          future: _support,
          builder: (context, snapshot) {
            final error = snapshot.error;
            if (error != null) {
              return ListTile(title: Text(error.toLocalizedString(context)));
            }

            final support = snapshot.data;
            if (support == null) {
              return const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator.adaptive()),
              );
            }
            if (support == InvitePermissionSupport.none) {
              return ListTile(title: Text(l10n.invitePermissionsNotSupported));
            }

            return StreamBuilder(
              stream: client.onSync.stream.where(
                (update) => update.accountData?.isNotEmpty ?? false,
              ),
              builder: (context, _) {
                final permissions = client.invitePermissions;
                final canFilter = support == InvitePermissionSupport.filtering;
                return Column(
                  mainAxisSize: .min,
                  children: [
                    SwitchListTile.adaptive(
                      title: Text(l10n.blockAllInvites),
                      subtitle: Text(
                        canFilter
                            ? l10n.blockAllInvitesExceptDescription
                            : l10n.blockAllInvitesDescription,
                      ),
                      value: permissions.blockAll,
                      onChanged: (blockAll) => _save(
                        permissions.copyWith(blockAll: blockAll),
                        support,
                      ),
                    ),
                    if (canFilter) ...[
                      ..._buildEntries(
                        title: l10n.alwaysAllowed,
                        entries: permissions.allowed,
                        onChanged: (allowed) => _save(
                          permissions.copyWith(
                            allowed: allowed,
                            blocked: permissions.blocked.difference(allowed),
                          ),
                          support,
                        ),
                      ),
                      ..._buildEntries(
                        title: l10n.alwaysBlocked,
                        entries: permissions.blocked,
                        onChanged: (blocked) => _save(
                          permissions.copyWith(
                            blocked: blocked,
                            allowed: permissions.allowed.difference(blocked),
                          ),
                          support,
                        ),
                      ),
                    ],
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}
