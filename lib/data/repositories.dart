import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import '../domain/review_scheduler.dart';
import 'app_database.dart';
import 'models.dart';

class QuestionRepository {
  QuestionRepository(this.appDatabase);

  final AppDatabase appDatabase;

  Database get _db => appDatabase.db;

  Future<List<Question>> getQuestions({
    String? moduleId,
    String? knowledgePointId,
    String? search,
    bool missingExplanationOnly = false,
    int? limit,
    int offset = 0,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    if (moduleId != null && moduleId.isNotEmpty) {
      where.add('module_id = ?');
      args.add(moduleId);
    }
    if (knowledgePointId != null && knowledgePointId.isNotEmpty) {
      where.add('knowledge_point_id = ?');
      args.add(knowledgePointId);
    }
    if (search != null && search.trim().isNotEmpty) {
      where.add('(stem LIKE ? OR material LIKE ? OR source LIKE ?)');
      final like = '%${search.trim()}%';
      args.addAll([like, like, like]);
    }
    if (missingExplanationOnly) {
      where.add("TRIM(COALESCE(explanation, '')) = ''");
    }
    final rows = await _db.query(
      'questions',
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'rowid ASC',
      limit: limit,
      offset: offset == 0 ? null : offset,
    );
    return rows.map(Question.fromDbMap).toList();
  }

  Future<List<Question>> getQuestionsByIds(List<String> ids) async {
    if (ids.isEmpty) return [];
    final unique = ids.toSet().toList();
    final placeholders = List.filled(unique.length, '?').join(',');
    final rows = await _db.query(
      'questions',
      where: 'id IN ($placeholders)',
      whereArgs: unique,
    );
    final byId = {
      for (final row in rows) row['id'].toString(): Question.fromDbMap(row),
    };
    return [
      for (final id in ids)
        if (byId[id] != null) byId[id]!,
    ];
  }

  Future<Question?> getQuestion(String id) async {
    final rows = await _db.query(
      'questions',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Question.fromDbMap(rows.first);
  }

  Future<int> countQuestions({bool missingExplanationOnly = false}) async {
    final result = await _db.rawQuery(
      missingExplanationOnly
          ? "SELECT COUNT(*) AS c FROM questions "
                "WHERE TRIM(COALESCE(explanation, '')) = ''"
          : 'SELECT COUNT(*) AS c FROM questions',
    );
    return (result.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<Map<String, int>> countByModule() async {
    final rows = await _db.rawQuery(
      'SELECT module_id, COUNT(*) AS c FROM questions GROUP BY module_id',
    );
    return {
      for (final row in rows)
        row['module_id'].toString(): (row['c'] as num?)?.toInt() ?? 0,
    };
  }

  Future<Map<String, int>> countByKnowledgePoint() async {
    final rows = await _db.rawQuery(
      'SELECT knowledge_point_id, COUNT(*) AS c FROM questions '
      'GROUP BY knowledge_point_id',
    );
    return {
      for (final row in rows)
        row['knowledge_point_id'].toString(): (row['c'] as num?)?.toInt() ?? 0,
    };
  }

  Future<List<Map<String, Object?>>> exportKnowledgePointRows() async {
    final rows = await _db.query('knowledge_points', orderBy: 'rowid ASC');
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  /// Merges knowledge points by id or by (module, name) so sync never creates
  /// duplicate points when both devices already have the same list.
  Future<int> mergeKnowledgePointRows(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return 0;
    var inserted = 0;
    await _db.transaction((txn) async {
      for (final row in rows) {
        final id = row['id']?.toString() ?? '';
        final moduleId = row['module_id']?.toString() ?? '';
        final name = row['name']?.toString().trim() ?? '';
        if (id.isEmpty || moduleId.isEmpty || name.isEmpty) continue;
        final existing = await txn.query(
          'knowledge_points',
          columns: ['id'],
          where: 'id = ? OR (module_id = ? AND name = ?)',
          whereArgs: [id, moduleId, name],
          limit: 1,
        );
        if (existing.isNotEmpty) continue;
        await txn.insert('knowledge_points', {
          'id': id,
          'module_id': moduleId,
          'name': name,
          'summary': row['summary']?.toString() ?? '',
          'tips_json': row['tips_json']?.toString() ?? '[]',
          'estimated_minutes': _intValue(row['estimated_minutes']),
          'sort_order': _intValue(row['sort_order']),
          'is_builtin': _intValue(row['is_builtin']),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        inserted++;
      }
    });
    return inserted;
  }

  /// Raw rows used by Syncthing sync so timestamps stay stable across devices.
  Future<List<Map<String, Object?>>> exportQuestionRows() async {
    final rows = await _db.query('questions', orderBy: 'rowid ASC');
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Future<Set<String>> existingHashes() async {
    final rows = await _db.query('questions', columns: ['content_hash']);
    return rows.map((row) => row['content_hash'].toString()).toSet();
  }

  Future<void> insertQuestions(
    List<Question> questions, {
    ConflictAlgorithm conflict = ConflictAlgorithm.ignore,
  }) async {
    if (questions.isEmpty) return;
    final batch = _db.batch();
    for (final question in questions) {
      batch.insert(
        'questions',
        question.toDbMap(),
        conflictAlgorithm: conflict,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> updateExplanation(
    String questionId,
    String explanation, {
    String source = 'manual',
  }) async {
    await _db.update(
      'questions',
      {
        'explanation': explanation.trim(),
        'explanation_source': source,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [questionId],
    );
  }

  Future<List<KnowledgePoint>> getKnowledgePoints() async {
    final rows = await _db.query(
      'knowledge_points',
      orderBy: 'module_id ASC, sort_order ASC, name ASC',
    );
    return rows.map(KnowledgePoint.fromDbMap).toList();
  }

  Future<KnowledgePoint?> findKnowledgePointByName(
    String moduleId,
    String name,
  ) async {
    final rows = await _db.query(
      'knowledge_points',
      where: 'module_id = ? AND name = ?',
      whereArgs: [moduleId, name.trim()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return KnowledgePoint.fromDbMap(rows.first);
  }

  Future<List<KnowledgePoint>> ensureKnowledgePoints(
    Iterable<KnowledgePoint> points,
  ) async {
    final result = <KnowledgePoint>[];
    for (final point in points) {
      final existing = await findKnowledgePointByName(
        point.moduleId,
        point.name,
      );
      if (existing != null) {
        result.add(existing);
        continue;
      }
      final id = point.id.isNotEmpty
          ? point.id
          : 'custom-${DateTime.now().millisecondsSinceEpoch}-${result.length}';
      final created = KnowledgePoint(
        id: id,
        moduleId: point.moduleId,
        name: point.name,
        summary: point.summary,
        tips: point.tips,
        estimatedMinutes: point.estimatedMinutes,
        sortOrder: point.sortOrder,
        isBuiltin: point.isBuiltin,
      );
      await _db.insert(
        'knowledge_points',
        created.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      result.add(created);
    }
    return result;
  }

  Future<void> insertBuiltInKnowledgePoints(List<KnowledgePoint> points) async {
    final batch = _db.batch();
    for (final point in points) {
      batch.insert(
        'knowledge_points',
        point.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<Paper>> getPapers() async {
    final rows = await _db.query('papers', orderBy: 'rowid ASC');
    return rows.map(Paper.fromDbMap).toList();
  }

  Future<Paper?> getPaper(String id) async {
    final rows = await _db.query(
      'papers',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Paper.fromDbMap(rows.first);
  }

  Future<void> upsertPapers(List<Paper> papers) async {
    if (papers.isEmpty) return;
    final batch = _db.batch();
    for (final paper in papers) {
      batch.insert(
        'papers',
        paper.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  int _intValue(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<void> deleteKnowledgePoint(String id) async {
    await _db.delete(
      'knowledge_points',
      where: 'id = ? AND is_builtin = 0',
      whereArgs: [id],
    );
  }
}

class StudyRepository {
  StudyRepository(this.appDatabase);

  final AppDatabase appDatabase;

  Database get _db => appDatabase.db;

  Future<List<Attempt>> getAllAttempts() async {
    final rows = await _db.query('attempts', orderBy: 'created_at ASC');
    return rows.map(Attempt.fromDbMap).toList();
  }

  Future<List<Attempt>> getAttemptsSince(DateTime since) async {
    final rows = await _db.query(
      'attempts',
      where: 'created_at >= ?',
      whereArgs: [since.millisecondsSinceEpoch],
      orderBy: 'created_at ASC',
    );
    return rows.map(Attempt.fromDbMap).toList();
  }

  Future<List<ReviewItem>> getReviewItems() async {
    final rows = await _db.query('review_items', orderBy: 'next_review_at ASC');
    return rows.map(ReviewItem.fromDbMap).toList();
  }

  Future<ReviewItem?> getReviewItem(String questionId) async {
    final rows = await _db.query(
      'review_items',
      where: 'question_id = ?',
      whereArgs: [questionId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ReviewItem.fromDbMap(rows.first);
  }

  Future<void> recordAnswer({
    required String questionId,
    required String sessionId,
    required String selectedAnswer,
    required bool isCorrect,
    required int elapsedMs,
    required PracticeMode mode,
    DateTime? at,
  }) async {
    final now = at ?? DateTime.now();
    await _db.transaction((txn) async {
      await txn.insert('attempts', {
        'question_id': questionId,
        'session_id': sessionId,
        'selected_answer': selectedAnswer,
        'is_correct': isCorrect ? 1 : 0,
        'elapsed_ms': elapsedMs,
        'mode': mode.storageValue,
        'created_at': now.millisecondsSinceEpoch,
      });
      await _updateReviewInTransaction(
        txn,
        questionId,
        isCorrect: isCorrect,
        at: now,
      );
    });
  }

  Future<void> recordAnswers(
    List<
      ({
        String questionId,
        String selectedAnswer,
        bool isCorrect,
        int elapsedMs,
      })
    >
    answers, {
    required String sessionId,
    required PracticeMode mode,
    DateTime? at,
  }) async {
    if (answers.isEmpty) return;
    final now = at ?? DateTime.now();
    await _db.transaction((txn) async {
      for (final answer in answers) {
        await txn.insert('attempts', {
          'question_id': answer.questionId,
          'session_id': sessionId,
          'selected_answer': answer.selectedAnswer,
          'is_correct': answer.isCorrect ? 1 : 0,
          'elapsed_ms': answer.elapsedMs,
          'mode': mode.storageValue,
          'created_at': now.millisecondsSinceEpoch,
        });
        await _updateReviewInTransaction(
          txn,
          answer.questionId,
          isCorrect: answer.isCorrect,
          at: now,
        );
      }
    });
  }

  Future<void> _updateReviewInTransaction(
    Transaction txn,
    String questionId, {
    required bool isCorrect,
    required DateTime at,
  }) async {
    final rows = await txn.query(
      'review_items',
      where: 'question_id = ?',
      whereArgs: [questionId],
      limit: 1,
    );
    final existing = rows.isEmpty ? null : ReviewItem.fromDbMap(rows.first);
    if (isCorrect) {
      final updated = ReviewScheduler.onCorrect(existing, now: at);
      if (updated != null) {
        await txn.insert(
          'review_items',
          updated.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    } else {
      final updated = ReviewScheduler.onWrong(questionId, existing, now: at);
      await txn.insert(
        'review_items',
        updated.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  Future<void> saveActiveSession(PracticeState state) async {
    await _db.insert('practice_sessions', {
      'id': state.id,
      'status': state.completedAt == null ? 'active' : 'completed',
      'title': state.config.title,
      'mode': state.config.mode.storageValue,
      'started_at': state.startedAt.millisecondsSinceEpoch,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
      'completed_at': state.completedAt?.millisecondsSinceEpoch,
      'state_json': jsonEncode(state.toJson()),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> abandonActiveSessions({String? exceptId}) async {
    await _db.update(
      'practice_sessions',
      {'status': 'abandoned'},
      where: exceptId == null
          ? "status = 'active'"
          : "status = 'active' AND id <> ?",
      whereArgs: exceptId == null ? null : [exceptId],
    );
  }

  Future<PracticeState?> getLatestActiveSession() async {
    final rows = await _db.query(
      'practice_sessions',
      where: 'status = ?',
      whereArgs: ['active'],
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    try {
      final decoded = jsonDecode(rows.first['state_json'].toString()) as Map;
      return PracticeState.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  Future<void> deleteSession(String id) async {
    await _db.delete('practice_sessions', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> countAnswers() async {
    final rows = await _db.rawQuery('SELECT COUNT(*) AS c FROM attempts');
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<List<Map<String, Object?>>> exportAttempts() async {
    final rows = await _db.query('attempts', orderBy: 'created_at ASC');
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Future<List<Map<String, Object?>>> exportReviewItems() async {
    final rows = await _db.query('review_items', orderBy: 'next_review_at ASC');
    return rows.map((row) => Map<String, Object?>.from(row)).toList();
  }

  /// Inserts attempts that do not exist yet. Attempts are append-only, so a
  /// stable identity is enough to merge two devices without overwriting.
  Future<int> mergeAttempts(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return 0;
    var inserted = 0;
    await _db.transaction((txn) async {
      for (final row in rows) {
        final questionId = row['question_id']?.toString() ?? '';
        final sessionId = row['session_id']?.toString() ?? '';
        final createdAt = _intValue(row['created_at']);
        if (questionId.isEmpty || sessionId.isEmpty || createdAt <= 0) continue;
        final existing = await txn.query(
          'attempts',
          columns: ['id'],
          where: 'question_id = ? AND session_id = ? AND created_at = ?',
          whereArgs: [questionId, sessionId, createdAt],
          limit: 1,
        );
        if (existing.isNotEmpty) continue;
        await txn.insert('attempts', {
          'question_id': questionId,
          'session_id': sessionId,
          'selected_answer': row['selected_answer']?.toString() ?? '',
          'is_correct': _intValue(row['is_correct']),
          'elapsed_ms': _intValue(row['elapsed_ms']),
          'mode': row['mode']?.toString() ?? 'fragment',
          'created_at': createdAt,
        });
        inserted++;
      }
    });
    return inserted;
  }

  /// Review items are merged by question, keeping the record with more wrong
  /// answers and the earlier due date so a device cannot postpone reviews.
  Future<int> mergeReviewItems(List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return 0;
    var applied = 0;
    await _db.transaction((txn) async {
      for (final row in rows) {
        final questionId = row['question_id']?.toString() ?? '';
        if (questionId.isEmpty) continue;
        final existingRows = await txn.query(
          'review_items',
          where: 'question_id = ?',
          whereArgs: [questionId],
          limit: 1,
        );
        final incomingWrong = _intValue(row['wrong_count']);
        final incomingDue = _intValue(row['next_review_at']);
        if (existingRows.isEmpty) {
          await txn.insert('review_items', {
            'question_id': questionId,
            'stage': _intValue(row['stage']),
            'next_review_at': incomingDue,
            'last_reviewed_at': _intValue(row['last_reviewed_at']),
            'correct_streak': _intValue(row['correct_streak']),
            'wrong_count': incomingWrong,
            'status': row['status']?.toString() ?? 'learning',
          });
          applied++;
          continue;
        }
        final existing = existingRows.first;
        final existingWrong = _intValue(existing['wrong_count']);
        final existingDue = _intValue(existing['next_review_at']);
        final shouldReplace =
            incomingWrong > existingWrong ||
            (incomingWrong == existingWrong &&
                incomingDue > 0 &&
                (existingDue == 0 || incomingDue < existingDue));
        if (!shouldReplace) continue;
        await txn.update(
          'review_items',
          {
            'stage': _intValue(row['stage']),
            'next_review_at': incomingDue,
            'last_reviewed_at': _intValue(row['last_reviewed_at']),
            'correct_streak': _intValue(row['correct_streak']),
            'wrong_count': incomingWrong,
            'status': row['status']?.toString() ?? 'learning',
          },
          where: 'question_id = ?',
          whereArgs: [questionId],
        );
        applied++;
      }
    });
    return applied;
  }

  int _intValue(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<Map<String, Object?>> exportRawData() async {
    return {
      'settings': await _db.query('settings'),
      'knowledge_points': await _db.query('knowledge_points'),
      'questions': await _db.query('questions'),
      'papers': await _db.query('papers'),
      'attempts': await _db.query('attempts'),
      'review_items': await _db.query('review_items'),
    };
  }

  Future<void> replaceAllData(Map<String, dynamic> data) async {
    final tables = [
      'attempts',
      'review_items',
      'practice_sessions',
      'papers',
      'questions',
      'knowledge_points',
      'settings',
    ];
    await _db.transaction((txn) async {
      for (final table in tables) {
        await txn.delete(table);
      }
      await _insertList(txn, 'settings', data['settings']);
      await _insertList(txn, 'knowledge_points', data['knowledge_points']);
      await _insertList(txn, 'questions', data['questions']);
      await _insertList(txn, 'papers', data['papers']);
      await _insertList(txn, 'attempts', data['attempts']);
      await _insertList(txn, 'review_items', data['review_items']);
    });
  }

  Future<void> _insertList(Transaction txn, String table, Object? raw) async {
    if (raw is! List) return;
    for (final item in raw) {
      if (item is Map) {
        await txn.insert(
          table,
          Map<String, Object?>.from(item),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }
  }
}

class SettingsRepository {
  SettingsRepository(this.appDatabase);

  final AppDatabase appDatabase;
  static const _settingsKey = 'app_settings';

  Future<AppSettings> load() async {
    final raw = await appDatabase.readSetting(_settingsKey);
    if (raw == null || raw.trim().isEmpty) return AppSettings.defaults();
    try {
      final decoded = jsonDecode(raw) as Map;
      return AppSettings.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return AppSettings.defaults();
    }
  }

  Future<void> save(AppSettings settings) async {
    await appDatabase.writeSetting(_settingsKey, jsonEncode(settings.toJson()));
  }
}

class AiConfigRepository {
  AiConfigRepository(this.appDatabase, {FlutterSecureStorage? secureStorage})
    : _secureStorage = secureStorage ?? const FlutterSecureStorage();

  final AppDatabase appDatabase;
  final FlutterSecureStorage _secureStorage;
  static const _configKey = 'ai_config';
  static const _secretKey = 'liti_ai_api_key';

  Future<AiConfig> loadConfig() async {
    final raw = await appDatabase.readSetting(_configKey);
    if (raw == null || raw.trim().isEmpty) return const AiConfig();
    try {
      final decoded = jsonDecode(raw) as Map;
      return AiConfig.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return const AiConfig();
    }
  }

  Future<void> saveConfig(AiConfig config, {String? apiKey}) async {
    await appDatabase.writeSetting(_configKey, jsonEncode(config.toJson()));
    if (apiKey != null) {
      if (apiKey.trim().isEmpty) {
        await _secureStorage.delete(key: _secretKey);
      } else {
        await _secureStorage.write(key: _secretKey, value: apiKey.trim());
      }
    }
  }

  Future<String?> loadApiKey() async {
    try {
      return await _secureStorage.read(key: _secretKey);
    } catch (_) {
      return null;
    }
  }

  Future<bool> hasApiKey() async {
    final key = await loadApiKey();
    return key != null && key.trim().isNotEmpty;
  }

  Future<void> clearApiKey() async {
    try {
      await _secureStorage.delete(key: _secretKey);
    } catch (_) {}
  }
}

String newId() => const Uuid().v4();
