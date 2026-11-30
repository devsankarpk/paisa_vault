import 'package:drift/drift.dart';

enum AccountKind { savings, current, creditCard, debitCard, wallet, upi }

enum AccountStatus { confirmed, pending }

enum CardType { debit, credit }

enum CardNetwork { visa, mastercard, rupay, amex, diners, other }

enum Direction { debit, credit }

enum TransactionStatus { confirmed, pleaseConfirm }

/// Why two transactions (or one) look like the owner's own money moving.
enum TransferReason { ownAccounts, cardBill, walletTopUp }

enum TransferAnswer { pending, yes, no }

enum RawMessageStatus { newMessage, processed, ignored, failed }

/// Key-value app settings.
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

class Banks extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Short stable code such as HDFC, SBI.
  TextColumn get code => text().unique()();
  TextColumn get name => text()();

  /// Comma-separated normalised SMS sender headers, e.g. "HDFCBK,HDFCBN".
  TextColumn get senderIds => text().withDefault(const Constant(''))();
}

class Accounts extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get bankId => integer().nullable().references(Banks, #id)();
  TextColumn get kind => textEnum<AccountKind>()();
  TextColumn get last4 => text().withLength(min: 4, max: 4)();
  TextColumn get label => text().nullable()();

  /// Created from an SMS with an unknown last 4: needs the user to confirm.
  TextColumn get status => textEnum<AccountStatus>().withDefault(
    Constant(AccountStatus.confirmed.name),
  )();
  TextColumn get currency => text().withDefault(const Constant('INR'))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {bankId, kind, last4},
  ];
}

@TableIndex(name: 'raw_messages_hash', columns: {#contentHash})
@TableIndex(name: 'raw_messages_received', columns: {#receivedAt})
class RawMessages extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get sender => text()();

  /// SMS text. Never logged. Purged after 30 to 90 days.
  TextColumn get body => text()();
  DateTimeColumn get receivedAt => dateTime()();
  IntColumn get simSubscriptionId => integer().nullable()();

  /// Hash of sender and body, to spot the same SMS saved twice (two Shortcut automations).
  TextColumn get contentHash => text()();
  TextColumn get status => textEnum<RawMessageStatus>().withDefault(
    Constant(RawMessageStatus.newMessage.name),
  )();
  DateTimeColumn get createdAt => dateTime()();
}

@TableIndex(name: 'txn_date', columns: {#occurredAt})
@TableIndex(name: 'txn_amount_date', columns: {#amountPaise, #occurredAt})
@TableIndex(name: 'txn_category_date', columns: {#categoryId, #occurredAt})
@TableIndex(name: 'txn_fingerprint', columns: {#fingerprint})
class Transactions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get rawMessageId =>
      integer().nullable().references(RawMessages, #id)();

  /// Amount in paise (1/100 rupee), always positive. [direction] gives the sign.
  IntColumn get amountPaise => integer()();
  TextColumn get currency => text().withDefault(const Constant('INR'))();
  TextColumn get direction => textEnum<Direction>()();
  TextColumn get channel => text().nullable()();
  TextColumn get merchant => text().nullable()();
  IntColumn get accountId => integer().nullable().references(Accounts, #id)();

  /// Filled in Phase 1B when categories exist.
  IntColumn get categoryId => integer().nullable()();
  TextColumn get status => textEnum<TransactionStatus>().withDefault(
    Constant(TransactionStatus.confirmed.name),
  )();
  TextColumn get reference => text().nullable()();
  TextColumn get note => text().nullable()();

  // Added in schema v2: what the extraction read, kept on the transaction until accounts and
  // categories are linked (Phase 1A week 4 and Phase 1B).
  /// Short bank code such as HDFC, or null when the message did not name the bank.
  TextColumn get bankCode => text().nullable()();
  TextColumn get last4 => text().nullable()();
  TextColumn get accountKind => text().nullable()();

  /// Category name until the categories table exists.
  TextColumn get categoryName => text().nullable()();

  /// Why the transaction needs confirming (a short code, never message text).
  TextColumn get confirmReason => text().nullable()();

  /// True once the user edited a field, so a later re-check never overwrites it.
  BoolColumn get userCorrected =>
      boolean().withDefault(const Constant(false))();

  /// Hash of bank, last 4, amount, reference and date for duplicate checks.
  TextColumn get fingerprint => text()();
  DateTimeColumn get occurredAt => dateTime()();
  BoolColumn get shared => boolean().withDefault(const Constant(false))();
  BoolColumn get selfTransfer => boolean().withDefault(const Constant(false))();
  TextColumn get modelId => text().nullable()();
  TextColumn get promptVersion => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
}

/// A learned or user-made rule: this merchant always gets this category. The key is the
/// merchant name made comparable (see merchantKey), so "Swiggy " and "SWIGGY" are one rule.
class MerchantRules extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get merchantKey => text().unique()();
  TextColumn get categoryName => text()();
  DateTimeColumn get createdAt => dateTime()();
}

enum CategoryKind { expense, income, transfer }

/// The names a transaction can be filed under. Income and Transfer are fixed (the income and
/// self-transfer logic relies on them); expense categories can be added, renamed and hidden.
/// A hidden category stays on old transactions but is not offered for new ones.
class Categories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().unique()();
  TextColumn get kind => textEnum<CategoryKind>()();
  BoolColumn get hidden => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();
}

/// A spending limit for one category for each calendar month.
class Budgets extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get categoryName => text().unique()();
  IntColumn get limitPaise => integer()();
  DateTimeColumn get createdAt => dateTime()();
}

/// Which alert levels (70, 80, 90, 100 percent) already fired for a category in a month, so
/// each fires once. [period] is "2026-11".
@TableIndex(
  name: 'budget_alert_once',
  columns: {#categoryName, #period, #threshold},
  unique: true,
)
class BudgetAlertLog extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get categoryName => text()();
  TextColumn get period => text()();
  IntColumn get threshold => integer()();
  DateTimeColumn get firedAt => dateTime()();
}

/// Local diagnostics. Messages must never contain SMS text or card numbers.
class PipelineLog extends Table {
  IntColumn get id => integer().autoIncrement()();
  DateTimeColumn get at => dateTime()();
  TextColumn get stage => text()();
  TextColumn get level => text()();
  TextColumn get message => text()();
  IntColumn get rawMessageId => integer().nullable()();
}

/// Keyed hashes (HMAC) of hidden transactions and of their SMS, so a re-sent SMS stays hidden
/// while the vault is locked. The key is in the Keystore / Keychain; see HiddenGuard.
class HiddenHash extends Table {
  TextColumn get hash => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {hash};
}

/// A repeat of a hidden transaction that arrived while the vault was locked. The payload is
/// encrypted (AES-256-GCM); it moves into vault.db the next time the owner opens the vault.
class HiddenQueue extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get payload => text()();
  DateTimeColumn get createdAt => dateTime()();
}

/// A card the user added: only what the list may show (bank, type, network, last 4, expiry).
/// The full number and PIN will live encrypted in vault.db and are linked through [secretRef].
/// There is no CVV column and there never will be.
@DataClassName('PvCard')
class Cards extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get bankId => integer().references(Banks, #id)();

  /// The account its SMS transactions are filed under (same bank and last 4).
  IntColumn get accountId => integer().nullable().references(Accounts, #id)();
  TextColumn get type => textEnum<CardType>()();
  TextColumn get network => textEnum<CardNetwork>()();
  TextColumn get last4 => text().withLength(min: 4, max: 4)();
  IntColumn get expiryMonth => integer().nullable()();
  IntColumn get expiryYear => integer().nullable()();

  /// Id of the encrypted secret in vault.db, when one is stored.
  TextColumn get secretRef => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {bankId, type, last4},
  ];
}

/// Credit card bill reminders. Days are days of the month (1 to 31).
class CardBillSettings extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get cardId => integer().unique().references(Cards, #id)();
  IntColumn get statementDay => integer()();
  IntColumn get dueDay => integer()();
  IntColumn get creditLimitPaise => integer().nullable()();

  /// Days before the due date to remind, comma separated, for example "5,1".
  TextColumn get reminderDays => text().withDefault(const Constant('5,1'))();
}

/// A suggestion that a transaction is the owner's own money moving, not spending. [transactionId]
/// is the main leg, [pairedTransactionId] the other side when both legs were found. The ids are
/// plain numbers, not foreign keys: hiding or deleting a transaction must never be blocked by a
/// suggestion. [answer] is what the owner said.
@TableIndex(name: 'self_transfer_once', columns: {#transactionId}, unique: true)
class SelfTransferReviews extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get transactionId => integer()();
  IntColumn get pairedTransactionId => integer().nullable()();
  TextColumn get reason => textEnum<TransferReason>()();
  TextColumn get answer => textEnum<TransferAnswer>().withDefault(
    Constant(TransferAnswer.pending.name),
  )();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get answeredAt => dateTime().nullable()();
}

/// A phone paired for household sharing. [publicKey] is its Ed25519 identity key (base64): it is
/// how this phone recognises the other one. A revoked peer is kept as a record but is never
/// talked to again. These rows belong to this phone's identity, so they are not in the backup.
@TableIndex(name: 'household_peer_key', columns: {#publicKey}, unique: true)
class HouseholdPeers extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get publicKey => text()();
  DateTimeColumn get pairedAt => dateTime()();
  DateTimeColumn get lastSyncAt => dateTime().nullable()();
  DateTimeColumn get revokedAt => dateTime().nullable()();
}

/// A transaction received from a paired phone. [remoteId] is the id it has on that phone, so a
/// changed transaction replaces the old copy. [duplicateOfId] is set when this phone already has
/// the same payment (a joint account that got the same SMS on both phones), so it is shown once.
@TableIndex(
  name: 'household_txn_once',
  columns: {#peerId, #remoteId},
  unique: true,
)
class HouseholdTransactions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get peerId => integer()();
  IntColumn get remoteId => integer()();
  IntColumn get amountPaise => integer()();
  TextColumn get currency => text().withDefault(const Constant('INR'))();
  TextColumn get direction => textEnum<Direction>()();
  TextColumn get merchant => text().nullable()();
  TextColumn get categoryName => text().nullable()();
  TextColumn get channel => text().nullable()();
  TextColumn get bankCode => text().nullable()();
  TextColumn get last4 => text().nullable()();
  TextColumn get accountKind => text().nullable()();
  TextColumn get reference => text().nullable()();
  TextColumn get fingerprint => text()();
  DateTimeColumn get occurredAt => dateTime()();

  /// Fingerprint of the sender's version, so the same version is not applied twice.
  TextColumn get version => text()();
  IntColumn get duplicateOfId => integer().nullable()();
  DateTimeColumn get receivedAt => dateTime()();
}

/// What this phone has already told each paired phone, so only changes are sent next time.
/// [hash] is the version that was sent. A row is written only after the other phone confirmed.
class HouseholdSent extends Table {
  IntColumn get peerId => integer()();
  IntColumn get transactionId => integer()();
  TextColumn get hash => text()();
  DateTimeColumn get sentAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {peerId, transactionId};
}

/// One row per sync with a paired phone. Counts only.
class SyncLog extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get peerId => integer()();
  DateTimeColumn get at => dateTime()();
  IntColumn get sent => integer()();
  IntColumn get received => integer()();
  BoolColumn get ok => boolean()();

  /// A short code such as "not_found", never text from a transaction.
  TextColumn get problem => text().nullable()();
}
