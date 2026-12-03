import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' show databaseFactorySqflitePlugin;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class AppDatabase {
  AppDatabase._(this.db);

  final Database db;

  static Future<AppDatabase> open({String? overridePath}) async {
    late final DatabaseFactory factory;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      factory = databaseFactoryFfi;
    } else {
      factory = databaseFactorySqflitePlugin;
    }

    String databasePath;
    if (overridePath != null) {
      databasePath = overridePath;
    } else {
      final directory = await getApplicationSupportDirectory();
      await directory.create(recursive: true);
      databasePath = p.join(directory.path, 'liti.db');
    }

    final database = await factory.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _createSchema,
      ),
    );
    return AppDatabase._(database);
  }

  static Future<AppDatabase> inMemory() async {
    sqfliteFfiInit();
    final database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _createSchema,
      ),
    );
    return AppDatabase._(database);
  }

  static Future<void> _createSchema(Database db, int version) async {
    final batch = db.batch();
    batch.execute('''
      CREATE TABLE settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    batch.execute('''
      CREATE TABLE knowledge_points (
        id TEXT PRIMARY KEY,
        module_id TEXT NOT NULL,
        name TEXT NOT NULL,
        summary TEXT NOT NULL DEFAULT '',
        tips_json TEXT NOT NULL DEFAULT '[]',
        estimated_minutes INTEGER NOT NULL DEFAULT 30,
        sort_order INTEGER NOT NULL DEFAULT 0,
        is_builtin INTEGER NOT NULL DEFAULT 0,
        UNIQUE(module_id, name)
      )
    ''');
    batch.execute('''
      CREATE TABLE questions (
        id TEXT PRIMARY KEY,
        module_id TEXT NOT NULL,
        knowledge_point_id TEXT NOT NULL,
        material TEXT,
        stem TEXT NOT NULL,
        options_json TEXT NOT NULL,
        answer TEXT NOT NULL,
        explanation TEXT NOT NULL DEFAULT '',
        explanation_source TEXT NOT NULL DEFAULT 'original',
        source TEXT,
        year INTEGER,
        region TEXT,
        difficulty INTEGER NOT NULL DEFAULT 2,
        type TEXT NOT NULL DEFAULT 'single',
        tags_json TEXT NOT NULL DEFAULT '[]',
        image_url TEXT,
        content_hash TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    batch.execute('CREATE INDEX idx_questions_module ON questions(module_id)');
    batch.execute(
      'CREATE INDEX idx_questions_knowledge_point '
      'ON questions(knowledge_point_id)',
    );
    batch.execute('CREATE INDEX idx_questions_hash ON questions(content_hash)');
    batch.execute('''
      CREATE TABLE papers (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        duration_minutes INTEGER NOT NULL DEFAULT 30,
        year INTEGER,
        region TEXT,
        exam_type TEXT NOT NULL DEFAULT '行测',
        question_ids_json TEXT NOT NULL
      )
    ''');
    batch.execute('''
      CREATE TABLE attempts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        question_id TEXT NOT NULL,
        session_id TEXT NOT NULL,
        selected_answer TEXT NOT NULL DEFAULT '',
        is_correct INTEGER NOT NULL DEFAULT 0,
        elapsed_ms INTEGER NOT NULL DEFAULT 0,
        mode TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        FOREIGN KEY(question_id) REFERENCES questions(id) ON DELETE CASCADE
      )
    ''');
    batch.execute(
      'CREATE INDEX idx_attempts_created_at ON attempts(created_at)',
    );
    batch.execute(
      'CREATE INDEX idx_attempts_question ON attempts(question_id)',
    );
    batch.execute('''
      CREATE TABLE review_items (
        question_id TEXT PRIMARY KEY,
        stage INTEGER NOT NULL DEFAULT 0,
        next_review_at INTEGER NOT NULL,
        last_reviewed_at INTEGER,
        correct_streak INTEGER NOT NULL DEFAULT 0,
        wrong_count INTEGER NOT NULL DEFAULT 1,
        status TEXT NOT NULL DEFAULT 'learning',
        FOREIGN KEY(question_id) REFERENCES questions(id) ON DELETE CASCADE
      )
    ''');
    batch.execute(
      'CREATE INDEX idx_review_due ON review_items(next_review_at)',
    );
    batch.execute('''
      CREATE TABLE practice_sessions (
        id TEXT PRIMARY KEY,
        status TEXT NOT NULL,
        title TEXT NOT NULL,
        mode TEXT NOT NULL,
        started_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        completed_at INTEGER,
        state_json TEXT NOT NULL
      )
    ''');
    await batch.commit(noResult: true);
  }

  Future<Map<String, String>> loadAllSettings() async {
    final rows = await db.query('settings');
    return {
      for (final row in rows) row['key'].toString(): row['value'].toString(),
    };
  }

  Future<String?> readSetting(String key) async {
    final rows = await db.query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value']?.toString();
  }

  Future<void> writeSetting(String key, String value) async {
    await db.insert('settings', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> close() => db.close();
}
