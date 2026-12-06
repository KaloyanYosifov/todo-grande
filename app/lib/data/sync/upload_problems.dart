import 'package:powersync/powersync.dart';
import 'package:uuid/uuid.dart';

/// The local-only table of the writes that the server rejected. PowerSync
/// does not upload it.
const uploadProblemsTable = Table.localOnly('upload_problems', [
  Column.text('table_name'),
  Column.text('row_id'),
  Column.text('op'),
  Column.text('data'),
  Column.text('code'),
  Column.text('message'),
  Column.text('created_at'),
]);

/// A write that the server will never accept.
class UploadProblem {
  const UploadProblem({
    this.id = '',
    required this.tableName,
    required this.rowId,
    required this.op,
    required this.data,
    required this.code,
    required this.message,
  });

  factory UploadProblem.fromRow(Map<String, Object?> r) => UploadProblem(
    id: r['id']! as String,
    tableName: r['table_name']! as String,
    rowId: r['row_id']! as String,
    op: r['op']! as String,
    data: r['data'] as String? ?? '{}',
    code: r['code'] as String? ?? '',
    message: r['message'] as String? ?? '',
  );

  final String id;
  final String tableName;
  final String rowId;
  final String op;

  /// The JSON of the row change.
  final String data;
  final String code;
  final String message;
}

abstract interface class ProblemSink {
  Future<void> add(UploadProblem p);
}

/// The stored problems, for the sync problems screen.
abstract interface class ProblemStore {
  Stream<List<UploadProblem>> watch();
  Future<void> remove(String id);
}

class UploadProblems implements ProblemSink, ProblemStore {
  UploadProblems(this.db);

  final PowerSyncDatabase db;

  @override
  Future<void> add(UploadProblem p) => db.execute(
    'INSERT INTO upload_problems (id, table_name, row_id, op, data, code, message, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    [
      const Uuid().v4(),
      p.tableName,
      p.rowId,
      p.op,
      p.data,
      p.code,
      p.message,
      DateTime.now().toUtc().toIso8601String(),
    ],
  );

  @override
  Stream<List<UploadProblem>> watch() => db
      .watch('SELECT * FROM upload_problems ORDER BY created_at')
      .map((rows) => [for (final r in rows) UploadProblem.fromRow(r)]);

  Stream<int> watchCount() => db
      .watch('SELECT count(*) AS n FROM upload_problems')
      .map((rows) => rows.first['n'] as int);

  @override
  Future<void> remove(String id) =>
      db.execute('DELETE FROM upload_problems WHERE id = ?', [id]);
}
