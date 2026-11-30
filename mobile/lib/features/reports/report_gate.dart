import '../transfers/providers.dart';
import 'report.dart';

/// The suggestions a report must ask about before it shows totals: those still waiting for an
/// answer whose money moved inside the report's range. A suggestion counts when its main
/// transaction or its pair falls in the range.
List<TransferItem> unconfirmedInRange(
  List<TransferItem> pending,
  ReportRange range,
) => [
  for (final i in pending)
    if (range.contains(i.main.transaction.occurredAt) ||
        (i.paired != null && range.contains(i.paired!.transaction.occurredAt)))
      i,
];
