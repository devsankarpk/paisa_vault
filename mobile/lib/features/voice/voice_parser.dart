import '../../core/db/tables.dart';
import '../pipeline/rule_extractor.dart' show parsePaise;
import '../transactions/transaction_repository.dart' show bankNames;

/// What a spoken sentence turned into. Every field may be null; the Add form shows what was
/// heard and the user fixes the rest before saving.
class VoiceDraft {
  const VoiceDraft({
    this.amountPaise,
    this.direction = Direction.debit,
    this.merchant,
    this.categoryName,
    this.date,
    this.bankCode,
    this.kind,
    this.last4,
  });

  final int? amountPaise;
  final Direction direction;
  final String? merchant;
  final String? categoryName;
  final DateTime? date;

  /// Short bank code such as HDFC, or null for cash or when no bank was named.
  final String? bankCode;
  final AccountKind? kind;
  final String? last4;

  VoiceDraft copyWith({String? merchant, String? categoryName}) => VoiceDraft(
    amountPaise: amountPaise,
    direction: direction,
    merchant: merchant ?? this.merchant,
    categoryName: categoryName ?? this.categoryName,
    date: date,
    bankCode: bankCode,
    kind: kind,
    last4: last4,
  );
}

/// Reads one spoken sentence ("spent four fifty on groceries at Reliance yesterday").
/// Pure rules, no model, no network. English only. [now] and [categories] are passed in so
/// tests are exact.
VoiceDraft parseSpoken(
  String text, {
  required DateTime now,
  required List<String> categories,
}) {
  final tokens = _tokenise(text);
  final used = List<bool>.filled(tokens.length, false);

  final amountPaise = _findAmount(tokens, used);
  final direction = _direction(tokens);
  final date = _findDate(tokens, used, now);
  final last4 = _findLast4(tokens, used);
  final bank = _findBank(tokens, used);
  final category = _findCategory(tokens, used, categories);
  final merchant = _findMerchant(tokens, used);

  return VoiceDraft(
    amountPaise: amountPaise,
    direction: direction,
    merchant: merchant == null || _sameWord(merchant, category)
        ? null
        : merchant,
    categoryName: category,
    date: date,
    bankCode: bank.code,
    kind: bank.kind,
    last4: bank.code == null ? null : last4,
  );
}

bool _sameWord(String a, String? b) =>
    b != null && a.toLowerCase() == b.toLowerCase();

List<String> _tokenise(String text) {
  final cleaned = text
      .replaceAll('₹', ' rupees ')
      .replaceAllMapped(RegExp(r'(\d),(\d)'), (m) => '${m[1]}${m[2]}')
      .replaceAll(RegExp(r"[^A-Za-z0-9.&' ]"), ' ')
      .replaceAllMapped(RegExp(r'(?<!\d)\.|\.(?!\d)'), (_) => ' ');
  return cleaned.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
}

// ---------------------------------------------------------------- amount

const _ones = <String, int>{
  'zero': 0,
  'one': 1,
  'two': 2,
  'three': 3,
  'four': 4,
  'five': 5,
  'six': 6,
  'seven': 7,
  'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11, 'twelve': 12, 'thirteen': 13,
  'fourteen': 14, 'fifteen': 15, 'sixteen': 16, 'seventeen': 17, 'eighteen': 18,
  'nineteen': 19, //
};
const _tens = <String, int>{
  'twenty': 20,
  'thirty': 30,
  'forty': 40,
  'fifty': 50,
  'sixty': 60,
  'seventy': 70,
  'eighty': 80, 'ninety': 90, //
};
const _scales = <String, int>{
  'hundred': 100,
  'hundreds': 100,
  'thousand': 1000,
  'lakh': 100000,
  'lakhs': 100000,
  'lac': 100000, 'lacs': 100000, 'crore': 10000000, 'crores': 10000000, //
};
const _months = <String, int>{
  'january': 1,
  'february': 2,
  'march': 3,
  'april': 4,
  'may': 5,
  'june': 6,
  'july': 7,
  'august': 8, 'september': 9, 'october': 10, 'november': 11, 'december': 12,
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'sept': 9, 'oct': 10, 'nov': 11, 'dec': 12, //
};
const _currency = {'rupees', 'rupee', 'rs', 'inr', 'rupaye', 'bucks'};

final _digits = RegExp(r'^\d+(\.\d+)?$');
final _digitsK = RegExp(r'^(\d+(\.\d+)?)k$');
final _ordinal = RegExp(r'^\d+(st|nd|rd|th)$');

bool _isNumberToken(String low) =>
    _digits.hasMatch(low) ||
    _digitsK.hasMatch(low) ||
    _ones.containsKey(low) ||
    _tens.containsKey(low) ||
    _scales.containsKey(low);

class _Run {
  _Run(this.start, this.end, this.paise);
  final int start;
  final int end; // exclusive
  final int paise;
}

/// Reads a run of number tokens starting at [i]. Words ("four hundred fifty", "twelve
/// hundred", "two lakh"), digits ("499.50", "1.5 lakh", "2k") and the spoken shortcut "four
/// fifty" (= 450) are understood.
_Run? _readRun(List<String> tokens, int i) {
  var j = i;
  var totalPaise = 0;
  var current = 0; // rupees in the group being built (words)
  var currentPaise = 0; // paise in the group when digits were used
  var any = false;
  var lastWasOnes = false;
  var digitsUsed = false;
  while (j < tokens.length) {
    final low = tokens[j].toLowerCase();
    if (low == 'a' &&
        j + 1 < tokens.length &&
        _scales.containsKey(tokens[j + 1].toLowerCase())) {
      current = 1;
      any = true;
      j++;
      continue;
    }
    if (low == 'and' &&
        any &&
        j + 1 < tokens.length &&
        _isNumberToken(tokens[j + 1].toLowerCase())) {
      j++;
      continue;
    }
    if (_digits.hasMatch(low)) {
      if (digitsUsed ||
          (any && !digitsUsed && (current != 0 || totalPaise != 0))) {
        break;
      }
      currentPaise = parsePaise(low) ?? 0;
      digitsUsed = true;
      any = true;
      lastWasOnes = false;
      j++;
      continue;
    }
    final k = _digitsK.firstMatch(low);
    if (k != null) {
      if (any) break;
      currentPaise = (parsePaise(k.group(1)!) ?? 0) * 1000;
      digitsUsed = true;
      any = true;
      j++;
      break;
    }
    if (_ones.containsKey(low)) {
      if (digitsUsed) break;
      current += _ones[low]!;
      lastWasOnes = _ones[low]! >= 1 && _ones[low]! <= 9;
      any = true;
      j++;
      continue;
    }
    if (_tens.containsKey(low)) {
      if (digitsUsed) break;
      if (lastWasOnes && current >= 1 && current <= 9) {
        current = current * 100 + _tens[low]!; // "four fifty" is 450
      } else {
        current += _tens[low]!;
      }
      lastWasOnes = false;
      any = true;
      j++;
      continue;
    }
    if (_scales.containsKey(low)) {
      final scale = _scales[low]!;
      any = true; // "thousand rupees" on its own means one thousand
      lastWasOnes = false;
      if (scale == 100) {
        if (digitsUsed) {
          currentPaise *= 100;
        } else {
          current = (current == 0 ? 1 : current) * 100;
        }
      } else if (digitsUsed) {
        totalPaise += currentPaise * scale;
        currentPaise = 0;
        digitsUsed = false;
      } else {
        totalPaise += (current == 0 ? 1 : current) * scale * 100;
        current = 0;
      }
      j++;
      continue;
    }
    break;
  }
  if (!any) return null;
  final paise = totalPaise + (digitsUsed ? currentPaise : current * 100);
  return _Run(i, j, paise);
}

bool _isMonthAt(List<String> t, int i) =>
    i < t.length && _months.containsKey(t[i].toLowerCase());

int? _findAmount(List<String> tokens, List<bool> used) {
  final runs = <_Run>[];
  var i = 0;
  while (i < tokens.length) {
    final low = tokens[i].toLowerCase();
    if (_isNumberToken(low) || low == 'a') {
      final run = _readRun(tokens, i);
      if (run != null && run.paise > 0) {
        runs.add(run);
        i = run.end;
        continue;
      }
    }
    i++;
  }
  _Run? best;
  for (final r in runs) {
    final before = r.start > 0 ? tokens[r.start - 1].toLowerCase() : '';
    final after = r.end < tokens.length ? tokens[r.end].toLowerCase() : '';
    final isDate =
        _isMonthAt(tokens, r.end) ||
        after == 'days' ||
        after == 'day' ||
        after == 'th' ||
        before == 'ending' ||
        before == 'digits' ||
        before == 'last' && after == 'digits';
    if (isDate) continue;
    if (_currency.contains(before) || _currency.contains(after)) {
      best = r;
      break;
    }
    best ??= r;
  }
  if (best == null) return null;
  for (var k = best.start; k < best.end; k++) {
    used[k] = true;
  }
  // "four hundred rupees fifty paise" is rare; ignore the paise part.
  return best.paise;
}

// ------------------------------------------------------------- direction

const _creditWords = {
  'received',
  'receive',
  'earned',
  'earn',
  'salary',
  'credited',
  'refund',
  'refunded',
  'income', 'cashback', //
};

Direction _direction(List<String> tokens) {
  final low = tokens.map((t) => t.toLowerCase()).toList();
  for (var i = 0; i < low.length; i++) {
    if (_creditWords.contains(low[i])) return Direction.credit;
    if (low[i] == 'got' &&
        i + 1 < low.length &&
        (low[i + 1] == 'paid' || low[i + 1] == 'back')) {
      return Direction.credit;
    }
  }
  return Direction.debit;
}

// ------------------------------------------------------------------ date

const _weekdays = {
  'monday': DateTime.monday,
  'tuesday': DateTime.tuesday,
  'wednesday': DateTime.wednesday,
  'thursday': DateTime.thursday,
  'friday': DateTime.friday,
  'saturday': DateTime.saturday,
  'sunday': DateTime.sunday, //
};

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Returns a date at midnight, or null when no date was spoken (the form then uses today).
DateTime? _findDate(List<String> tokens, List<bool> used, DateTime now) {
  final today = _day(now);
  final low = tokens.map((t) => t.toLowerCase()).toList();
  void mark(int from, int to) {
    for (var k = from; k < to && k < used.length; k++) {
      used[k] = true;
    }
  }

  for (var i = 0; i < low.length; i++) {
    if (low[i] == 'day' &&
        i + 2 < low.length &&
        low[i + 1] == 'before' &&
        low[i + 2] == 'yesterday') {
      mark(i, i + 3);
      return today.subtract(const Duration(days: 2));
    }
    if (low[i] == 'yesterday') {
      mark(i, i + 1);
      return today.subtract(const Duration(days: 1));
    }
    if (low[i] == 'today') {
      mark(i, i + 1);
      return today;
    }
    if (_digits.hasMatch(low[i]) &&
        i + 2 < low.length &&
        low[i + 1] == 'days' &&
        low[i + 2] == 'ago') {
      final n = int.tryParse(low[i]);
      if (n != null && n <= 365) {
        mark(i, i + 3);
        return today.subtract(Duration(days: n));
      }
    }
    final wd = _weekdays[low[i]];
    if (wd != null) {
      final hasLast = i > 0 && low[i - 1] == 'last';
      var back = (today.weekday - wd) % 7;
      if (back == 0 && hasLast) back = 7;
      mark(hasLast ? i - 1 : i, i + 1);
      return today.subtract(Duration(days: back));
    }
    // "5th", "5th december", "december 5", "5 december"
    final ord = _ordinal.hasMatch(low[i]);
    final dayNum = ord
        ? int.tryParse(low[i].replaceAll(RegExp(r'[a-z]'), ''))
        : null;
    if (dayNum != null && dayNum >= 1 && dayNum <= 31) {
      var month = today.month;
      var year = today.year;
      var end = i + 1;
      var start = i;
      if (end < low.length && low[end] == 'of') end++;
      if (_isMonthAt(low, end)) {
        month = _months[low[end]]!;
        end++;
      } else if (i > 0 && _isMonthAt(low, i - 1)) {
        month = _months[low[i - 1]]!;
        start = i - 1;
      } else {
        month = -1;
      }
      return _resolveDayOfMonth(today, dayNum, month, year, used, start, end);
    }
    if (_digits.hasMatch(low[i]) &&
        i + 1 < low.length &&
        _isMonthAt(low, i + 1)) {
      final n = int.tryParse(low[i]);
      if (n != null && n >= 1 && n <= 31) {
        return _resolveDayOfMonth(
          today,
          n,
          _months[low[i + 1]]!,
          today.year,
          used,
          i,
          i + 2,
        );
      }
    }
    if (_isMonthAt(low, i) &&
        i + 1 < low.length &&
        _digits.hasMatch(low[i + 1])) {
      final n = int.tryParse(low[i + 1]);
      if (n != null && n >= 1 && n <= 31) {
        return _resolveDayOfMonth(
          today,
          n,
          _months[low[i]]!,
          today.year,
          used,
          i,
          i + 2,
        );
      }
    }
  }
  return null;
}

DateTime? _resolveDayOfMonth(
  DateTime today,
  int day,
  int month,
  int year,
  List<bool> used,
  int start,
  int end,
) {
  DateTime build(int y, int m) => DateTime(y, m, day);
  DateTime candidate;
  if (month == -1) {
    // Day only: this month if not in the future, otherwise last month.
    candidate = build(today.year, today.month);
    if (candidate.isAfter(today)) {
      candidate = today.month == 1
          ? build(today.year - 1, 12)
          : build(today.year, today.month - 1);
    }
  } else {
    candidate = build(year, month);
    if (candidate.isAfter(today)) candidate = build(year - 1, month);
  }
  // Reject impossible dates such as 31 February (DateTime would roll over).
  if (candidate.day != day) return null;
  for (var k = start; k < end && k < used.length; k++) {
    used[k] = true;
  }
  return candidate;
}

// ----------------------------------------------------------------- bank

String? _findLast4(List<String> tokens, List<bool> used) {
  for (var i = 0; i + 1 < tokens.length; i++) {
    final w = tokens[i].toLowerCase();
    if (w == 'ending' ||
        (w == 'digits' && i > 0 && tokens[i - 1].toLowerCase() == 'last')) {
      final next = tokens[i + 1];
      if (RegExp(r'^\d{4}$').hasMatch(next)) {
        used[i + 1] = true;
        return next;
      }
    }
  }
  return null;
}

const _plainBankCodes = {
  'HDFC',
  'SBI',
  'ICICI',
  'AXIS',
  'RBL',
  'KOTAK',
  'PNB',
  'BOB',
  'IDFC',
  'IDBI',
  'HSBC',
  'DBS',
  'AMEX', 'INDUSIND', 'CSB', 'DCB', 'IOB', 'UCO', //
};

class _Bank {
  const _Bank(this.code, this.kind);
  final String? code;
  final AccountKind? kind;
}

_Bank _findBank(List<String> tokens, List<bool> used) {
  final low = tokens.map((t) => t.toLowerCase()).toList();
  String? code;
  var codeEnd = -1;
  for (var i = 0; i < low.length && code == null; i++) {
    if (low[i] == 'state' && i + 1 < low.length && low[i + 1] == 'bank') {
      code = 'SBI';
      used[i] = used[i + 1] = true;
      codeEnd = i + 2;
      break;
    }
    for (final e in bankNames.entries) {
      final c = e.key.toLowerCase();
      if (low[i] != c) continue;
      final nextBank = i + 1 < low.length && low[i + 1] == 'bank';
      if (_plainBankCodes.contains(e.key) || nextBank) {
        code = e.key;
        used[i] = true;
        codeEnd = i + 1;
        if (nextBank) {
          used[i + 1] = true;
          codeEnd = i + 2;
        }
        break;
      }
    }
  }
  var kind = code == null ? null : AccountKind.savings;
  var cash = false;
  for (var i = 0; i < low.length; i++) {
    final w = low[i];
    final next = i + 1 < low.length ? low[i + 1] : '';
    if ((w == 'credit' || w == 'debit') && next == 'card') {
      kind = w == 'credit' ? AccountKind.creditCard : AccountKind.debitCard;
      used[i] = used[i + 1] = true;
    } else if (w == 'u' &&
        next == 'p' &&
        i + 2 < low.length &&
        low[i + 2] == 'i') {
      kind = AccountKind.upi; // spelled out: "U P I"
      used[i] = used[i + 1] = used[i + 2] = true;
    } else if (w == 'upi' ||
        w == 'gpay' ||
        w == 'phonepe' ||
        w == 'paytm' && code == null) {
      kind = AccountKind.upi;
      used[i] = true;
    } else if (w == 'cash') {
      cash = true;
      used[i] = true;
    }
  }
  if (cash && code == null) return const _Bank(null, null);
  if (code != null && codeEnd > 0 && kind == AccountKind.savings) {
    // "HDFC card" with no debit or credit: leave the choice to the form.
    if (codeEnd < low.length && low[codeEnd] == 'card') {
      used[codeEnd] = true;
      kind = null;
    }
  }
  if (code == null && kind != AccountKind.upi) {
    // A card named without a bank: the form needs a bank, so nothing is filled.
    return const _Bank(null, null);
  }
  return _Bank(code, kind);
}

// -------------------------------------------------------------- category

const _keywordCategory = <String, String>{
  'petrol': 'Travel',
  'diesel': 'Travel',
  'fuel': 'Travel',
  'cab': 'Travel',
  'taxi': 'Travel',
  'uber': 'Travel',
  'ola': 'Travel',
  'bus': 'Travel',
  'train': 'Travel',
  'flight': 'Travel',
  'metro': 'Travel', 'auto': 'Travel', 'toll': 'Travel', //
  'grocery': 'Groceries', 'groceries': 'Groceries', 'vegetables': 'Groceries',
  'vegetable': 'Groceries', 'fruits': 'Groceries', 'milk': 'Groceries', //
  'lunch': 'Food', 'dinner': 'Food', 'breakfast': 'Food', 'snacks': 'Food',
  'restaurant': 'Food',
  'coffee': 'Food',
  'tea': 'Food',
  'swiggy': 'Food',
  'zomato': 'Food',
  'food': 'Food', //
  'electricity': 'Bills', 'recharge': 'Bills', 'rent': 'Bills', 'wifi': 'Bills',
  'internet': 'Bills', 'bill': 'Bills', 'bills': 'Bills', 'gas': 'Bills', //
  'medicine': 'Health',
  'medicines': 'Health',
  'doctor': 'Health',
  'hospital': 'Health',
  'pharmacy': 'Health', //
  'movie': 'Entertainment',
  'movies': 'Entertainment',
  'netflix': 'Entertainment',
  'game': 'Entertainment', 'games': 'Entertainment', //
  'clothes': 'Shopping', 'shopping': 'Shopping', 'shoes': 'Shopping', //
  'salary': 'Income',
  'refund': 'Income',
  'cashback': 'Income',
  'income': 'Income', //
};

String? _findCategory(
  List<String> tokens,
  List<bool> used,
  List<String> categories,
) {
  final low = tokens.map((t) => t.toLowerCase()).toList();
  // The user's own category names win (a category called "Pets" is heard as "pets").
  for (final c in categories) {
    final cl = c.toLowerCase();
    for (var i = 0; i < low.length; i++) {
      if (low[i] == cl && !used[i]) {
        used[i] = true;
        return c;
      }
    }
  }
  for (var i = 0; i < low.length; i++) {
    final target = _keywordCategory[low[i]];
    if (target == null || used[i]) continue;
    for (final c in categories) {
      if (c.toLowerCase() == target.toLowerCase()) {
        used[i] = true;
        return c;
      }
    }
  }
  return null;
}

// -------------------------------------------------------------- merchant

const _merchantMarkers = {'at', 'to', 'from'};
const _merchantStops = {
  'on',
  'yesterday',
  'today',
  'using',
  'through',
  'via',
  'with',
  'for',
  'by',
  'last',
  'and',
  'paid', 'spent', 'in', 'ago', 'rupees', 'rs', 'note', 'because', 'card', //
};

String? _findMerchant(List<String> tokens, List<bool> used) {
  final low = tokens.map((t) => t.toLowerCase()).toList();
  for (var i = 0; i < low.length; i++) {
    if (!_merchantMarkers.contains(low[i]) || used[i]) continue;
    var j = i + 1;
    if (j < low.length && (low[j] == 'the' || low[j] == 'a')) j++;
    final words = <String>[];
    while (j < low.length &&
        words.length < 5 &&
        !used[j] &&
        !_merchantStops.contains(low[j]) &&
        !_isNumberToken(low[j]) &&
        !_merchantMarkers.contains(low[j])) {
      words.add(tokens[j]);
      j++;
    }
    if (words.isEmpty) continue;
    return words.map(_titleCase).join(' ');
  }
  return null;
}

String _titleCase(String w) {
  if (w.isEmpty) return w;
  if (w != w.toLowerCase() && w != w.toUpperCase()) {
    return w; // keep "McDonald's"
  }
  if (w == w.toUpperCase() && w.length <= 4) {
    return w; // BigBazaar stays, "KFC" stays
  }
  return w[0].toUpperCase() + w.substring(1).toLowerCase();
}
