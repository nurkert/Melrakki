// SPDX-License-Identifier: AGPL-3.0-or-later

/// What a device may keep. Chosen before there is a vault and stored in it, so
/// it holds until everything is erased.
sealed class DeviceProfile {
  const DeviceProfile();
}

/// A device of the user's own.
final class PersonalProfile extends DeviceProfile {
  const PersonalProfile();
}

/// A device that somebody else manages, such as a computer at work.
final class WorkplaceProfile extends DeviceProfile {
  const WorkplaceProfile(this.days);

  /// How long messages may stay there.
  final KeptDays days;
}

enum KeptDays {
  one(1),
  seven(7),
  thirty(30);

  const KeptDays(this.days);

  final int days;
}
