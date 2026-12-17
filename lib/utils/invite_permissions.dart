// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

/// Server side rules about who may invite the user. `blocking` (MSC4380) can
/// only block everyone while `filtering` (MSC4155) also knows exceptions.
enum InvitePermissionSupport { none, blocking, filtering }

class InvitePermissions {
  static const String blockingType = 'm.invite_permission_config';
  static const String filteringType =
      'org.matrix.msc4155.invite_permission_config';

  final bool blockAll;
  final Set<String> allowed;
  final Set<String> blocked;

  const InvitePermissions({
    this.blockAll = false,
    this.allowed = const {},
    this.blocked = const {},
  });

  static bool isValidEntry(String entry) {
    if (entry.startsWith('@')) return RegExp(r'^@[^\s:]+:\S+$').hasMatch(entry);

    return RegExp(r'^[A-Za-z0-9.\-*?:\[\]]+$').hasMatch(entry) && entry != '*';
  }

  factory InvitePermissions.fromContent({
    required Map<String, Object?> blocking,
    required Map<String, Object?> filtering,
  }) {
    final blocksEveryone = blocking['default_action'] == 'block';
    if (filtering['enabled'] == false) {
      return InvitePermissions(blockAll: blocksEveryone);
    }

    Set<String> read(String list) => {
      ...?filtering.tryGetList<String>('${list}_users'),
      ...?filtering.tryGetList<String>('${list}_servers'),
    };
    final blocked = read('blocked');

    return InvitePermissions(
      blockAll: blocked.remove('*') || blocksEveryone,
      allowed: read('allowed'),
      blocked: blocked,
    );
  }

  /// Keeps fields of [previous] which this app has no UI for.
  Map<String, Object?> toFilteringContent(Map<String, Object?> previous) {
    List<String> users(Set<String> entries) =>
        entries.where((entry) => entry.startsWith('@')).toList();
    List<String> servers(Set<String> entries) =>
        entries.where((entry) => !entry.startsWith('@')).toList();

    return {
      ...previous,
      'enabled': true,
      'allowed_users': users(allowed),
      'allowed_servers': servers(allowed),
      'blocked_users': users(blocked),
      'blocked_servers': [...servers(blocked), if (blockAll) '*'],
    };
  }

  InvitePermissions copyWith({
    bool? blockAll,
    Set<String>? allowed,
    Set<String>? blocked,
  }) => InvitePermissions(
    blockAll: blockAll ?? this.blockAll,
    allowed: allowed ?? this.allowed,
    blocked: blocked ?? this.blocked,
  );
}

extension InvitePermissionsClientExtension on Client {
  Future<InvitePermissionSupport> getInvitePermissionSupport() async {
    final versions = await getVersions();
    final features = versions.unstableFeatures ?? const {};
    if (features['org.matrix.msc4155'] == true) {
      return InvitePermissionSupport.filtering;
    }
    if (features['org.matrix.msc4380.stable'] == true) {
      return InvitePermissionSupport.blocking;
    }
    return InvitePermissionSupport.none;
  }

  Map<String, Object?> _permissionContent(String type) =>
      accountData[type]?.content ?? const {};

  InvitePermissions get invitePermissions => InvitePermissions.fromContent(
    blocking: _permissionContent(InvitePermissions.blockingType),
    filtering: _permissionContent(InvitePermissions.filteringType),
  );

  Future<void> setInvitePermissions(
    InvitePermissions permissions,
    InvitePermissionSupport support,
  ) async {
    if (support == InvitePermissionSupport.none) return;

    final filtering = support == InvitePermissionSupport.filtering;
    if (filtering) {
      await setAccountData(
        userID!,
        InvitePermissions.filteringType,
        permissions.toFilteringContent(
          _permissionContent(InvitePermissions.filteringType),
        ),
      );
    }

    // With filtering available the simple switch would overrule exceptions:
    final blockWithSwitch = permissions.blockAll && !filtering;
    final blocksWithSwitch =
        _permissionContent(InvitePermissions.blockingType)['default_action'] ==
        'block';
    if (blockWithSwitch == blocksWithSwitch) return;

    await setAccountData(userID!, InvitePermissions.blockingType, {
      'default_action': blockWithSwitch ? 'block' : 'allow',
    });
  }
}
