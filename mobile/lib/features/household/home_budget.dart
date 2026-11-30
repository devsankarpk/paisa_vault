import 'dart:convert';

import '../../core/clock.dart';
import '../../core/db/app_database.dart';
import 'household_sync.dart';

/// One household category for the month: what you spent, what your partner spent, and the
/// shared monthly limit if one was set.
class HomeBudgetRow {
  const HomeBudgetRow({
    required this.category,
    required this.minePaise,
    required this.partnerPaise,
    this.limitPaise,
  });
  final String category;
  final int minePaise;
  final int partnerPaise;
  final int? limitPaise;

  int get totalPaise => minePaise + partnerPaise;
  int get percent => limitPaise == null || limitPaise! <= 0
      ? 0
      : totalPaise * 100 ~/ limitPaise!;
}

/// The combined household budget. It counts only what both phones can see: this phone's
/// shared transactions plus the partner's received ones, each payment once. Personal budgets,
/// unshared transactions and anything hidden are never part of it.
///
/// The limits are kept on this phone only. Agree on the same figure on both phones.
class HomeBudget {
  HomeBudget(this._db, this._clock, this._sync);
  final AppDatabase _db;
  final Clock _clock;
  final HouseholdSync _sync;

  static const limitsKey = 'household_budgets';

  Future<Map<String, int>> limits() async {
    final row = await (_db.select(
      _db.settings,
    )..where((s) => s.key.equals(limitsKey))).getSingleOrNull();
    if (row == null) return {};
    try {
      final m = jsonDecode(row.value) as Map;
      return {
        for (final e in m.entries)
          if (e.key is String && e.value is int && (e.value as int) > 0)
            e.key as String: e.value as int,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(Map<String, int> m) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(key: limitsKey, value: jsonEncode(m)),
      );

  Future<void> setLimit(String category, int paise) async {
    if (paise <= 0) return removeLimit(category);
    await _write({...await limits(), category: paise});
  }

  Future<void> removeLimit(String category) async =>
      _write({...await limits()}..remove(category));

  bool _inMonth(DateTime when, DateTime month) {
    final l = when.toLocal();
    return l.year == month.year && l.month == month.month;
  }

  /// Household categories for the month of [when]: the categories you share and any with a
  /// limit. Only money going out counts.
  Future<List<HomeBudgetRow>> rows([DateTime? when]) async {
    final month = when ?? _clock.now();
    await _sync.rematch();
    final limits = await this.limits();
    final categories = {...await _sync.shareCategories(), ...limits.keys};
    final mine = <String, int>{};
    final ownShared = <int>{};
    for (final t in await _sync.sharedNow()) {
      ownShared.add(t.id);
      final c = t.categoryName;
      if (c == null || t.direction != Direction.debit) continue;
      if (!_inMonth(t.occurredAt, month)) continue;
      mine[c] = (mine[c] ?? 0) + t.amountPaise;
    }
    final theirs = <String, int>{};
    for (final r in await _db.select(_db.householdTransactions).get()) {
      final c = r.categoryName;
      if (c == null || r.direction != Direction.debit) continue;
      if (!_inMonth(r.occurredAt, month)) continue;
      final dup = r.duplicateOfId;
      // A copy of a payment already counted as mine, or one I hid, is not counted again.
      // If my own copy is not shared, the partner's copy is the only one the household sees.
      if (dup != null &&
          (dup == HouseholdSync.hiddenMatch || ownShared.contains(dup))) {
        continue;
      }
      theirs[c] = (theirs[c] ?? 0) + r.amountPaise;
    }
    final all = {...categories, ...mine.keys, ...theirs.keys};
    final out = [
      for (final c in all)
        HomeBudgetRow(
          category: c,
          minePaise: mine[c] ?? 0,
          partnerPaise: theirs[c] ?? 0,
          limitPaise: limits[c],
        ),
    ];
    out.sort((a, b) {
      final p = b.percent.compareTo(a.percent);
      return p != 0 ? p : b.totalPaise.compareTo(a.totalPaise);
    });
    return out;
  }
}
