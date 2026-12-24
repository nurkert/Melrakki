// SPDX-License-Identifier: AGPL-3.0-or-later

/// Encrypted storage and keys. The only package that touches cryptography libraries.
library;

export 'src/database/encrypted_database.dart';
export 'src/keys/attempt_limiter.dart';
export 'src/keys/device_key_holder.dart';
export 'src/keys/key_slots.dart';
export 'src/keys/keychain_access.dart';
export 'src/keys/new_recovery_key.dart';
export 'src/keys/plugin_key_store.dart';
export 'src/keys/slot.dart';
export 'src/keys/slot_store.dart';
export 'src/keys/system_key_store.dart';
export 'src/lock/auto_lock.dart';
export 'src/lock/system_lock_events.dart';
export 'src/lock/time_since_boot.dart';
export 'src/search/encrypted_search_index.dart';
export 'src/vault/backup_exclusion.dart';
export 'src/vault/platform_vault.dart';
export 'src/vault/vault.dart';
export 'src/vault/vault_claim.dart';
export 'src/vault/vault_session.dart';
