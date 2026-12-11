import 'package:pocketbase/pocketbase.dart';

/// Parses any PocketBase or ISO-8601 timestamp string into a UTC [DateTime].
///
/// PocketBase uses `YYYY-MM-DD HH:MM:SS.SSSZ` (space instead of `T`).
/// Returns epoch 0 UTC if parsing fails.
DateTime parseMessageTimestampUtc(String? raw) {
  if (raw == null) return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }
  final normalized = trimmed.replaceFirst(' ', 'T');
  final parsed = DateTime.tryParse(normalized);
  if (parsed == null) {
    return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  }
  return parsed.toUtc();
}

/// Formats a [DateTime] as fixed-width UTC ISO-8601 (`YYYY-MM-DDTHH:MM:SS.mmmmmmZ`)
/// so lexicographical SQLite ordering matches exact chronological UTC order.
String formatUtcIso8601(DateTime dt) {
  final utc = dt.toUtc();
  final y = utc.year.toString().padLeft(4, '0');
  final m = utc.month.toString().padLeft(2, '0');
  final d = utc.day.toString().padLeft(2, '0');
  final h = utc.hour.toString().padLeft(2, '0');
  final min = utc.minute.toString().padLeft(2, '0');
  final s = utc.second.toString().padLeft(2, '0');
  final micros = (utc.millisecond * 1000 + utc.microsecond).toString().padLeft(6, '0');
  return '$y-$m-${d}T$h:$min:$s.${micros}Z';
}

/// Normalizes any timestamp string into canonical UTC ISO-8601 format.
String normalizeUtcTimestamp(String? raw, {DateTime? fallback}) {
  if (raw != null && raw.trim().isNotEmpty) {
    final normalized = raw.trim().replaceFirst(' ', 'T');
    final parsed = DateTime.tryParse(normalized);
    if (parsed != null) {
      return formatUtcIso8601(parsed.toUtc());
    }
  }
  return formatUtcIso8601((fallback ?? DateTime.now()).toUtc());
}

/// Deterministic descending comparator (newest first) by parsed UTC timestamp,
/// falling back to message ID descending when timestamps are equal.
int compareTimestampsDesc(
  String? createdA,
  String idA,
  String? createdB,
  String idB,
) {
  final dtA = parseMessageTimestampUtc(createdA);
  final dtB = parseMessageTimestampUtc(createdB);
  final cmp = dtB.compareTo(dtA);
  if (cmp != 0) return cmp;
  return idB.compareTo(idA);
}

/// Sorts a list of PocketBase [RecordModel] messages deterministically (newest first).
void sortRecordModelsDesc(List<RecordModel> records) {
  records.sort((a, b) => compareTimestampsDesc(
        a.getStringValue('created'),
        a.id,
        b.getStringValue('created'),
        b.id,
      ));
}
