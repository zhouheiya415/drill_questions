import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'app_database.dart';
import 'models.dart';
import 'repositories.dart';

class SyncException implements Exception {
  SyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SyncLocation {
  const SyncLocation({required this.path, required this.displayName});

  final String path;
  final String displayName;
}

class SyncSummary {
  const SyncSummary({
    required this.questions,
    required this.attempts,
    required this.reviewItems,
    required this.knowledgePoints,
    required this.exportedAt,
    required this.fileName,
  });

  final int questions;
  final int attempts;
  final int reviewItems;
  final int knowledgePoints;
  final DateTime? exportedAt;
  final String fileName;
}

/// Reads and writes a mergeable snapshot inside a folder shared by Syncthing.
///
/// The snapshot is not a full database backup. It only contains user data that
/// can be merged safely: knowledge points by id/name, questions by content
/// hash, attempts by identity, and review items by most recent progress.
class SyncService {
  SyncService({
    required this.appDatabase,
    required this.questionRepository,
    required this.studyRepository,
  });

  static const String fileName = 'liti-sync.json';
  static const String methodChannel = 'liti/storage';

  final AppDatabase appDatabase;
  final QuestionRepository questionRepository;
  final StudyRepository studyRepository;

  static const String _folderKey = 'syncthing_folder';
  static const String _folderLabelKey = 'syncthing_folder_label';

  Future<SyncLocation?> loadSavedFolder() async {
    final path = await appDatabase.readSetting(_folderKey);
    if (path == null || path.trim().isEmpty) return null;
    final label = await appDatabase.readSetting(_folderLabelKey);
    return SyncLocation(
      path: path,
      displayName: label == null || label.trim().isEmpty
          ? _displayName(path)
          : label,
    );
  }

  Future<void> saveFolder(SyncLocation folder) async {
    await appDatabase.writeSetting(_folderKey, folder.path);
    await appDatabase.writeSetting(_folderLabelKey, folder.displayName);
  }

  Future<void> clearFolder() async {
    await appDatabase.writeSetting(_folderKey, '');
    await appDatabase.writeSetting(_folderLabelKey, '');
  }

  static Future<SyncLocation?> pickFolder() async {
    if (Platform.isAndroid) {
      final raw = await const MethodChannel(methodChannel)
          .invokeMethod<String>('pickFolder');
      if (raw == null || raw.trim().isEmpty) return null;
      return SyncLocation(path: raw, displayName: _displayName(raw));
    }
    final uri = await FilePicker.pickDirectory(
      dialogTitle: '选择 Syncthing 共享文件夹',
    );
    if (uri == null) return null;
    final path = uri.isScheme('file') ? uri.toFilePath() : uri.toString();
    return SyncLocation(path: path, displayName: _displayName(path));
  }

  static String _displayName(String path) {
    final cleaned = path.replaceAll(RegExp(r'/+$'), '');
    if (Uri.tryParse(cleaned)?.scheme == 'content') {
      final decoded = Uri.decodeComponent(cleaned);
      final index = decoded.indexOf(':');
      if (index >= 0 && index + 1 < decoded.length) {
        return decoded.substring(index + 1);
      }
    }
    final name = p.basename(cleaned);
    return name.isEmpty ? cleaned : name;
  }

  /// Merges a snapshot JSON string. Exposed for testing; [sync] uses the same
  /// path for both Windows folders and Android SAF trees.
  Future<SyncSummary> mergeSnapshotJson(
    String? raw, {
    String label = '测试',
  }) async {
    Map<String, dynamic>? remote;
    if (raw != null && raw.trim().isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map) remote = Map<String, dynamic>.from(decoded);
    }
    final local = await _buildLocalSnapshot();
    final merged = _merge(local, remote);
    final applied = await _apply(merged);
    return SyncSummary(
      questions: applied.questions,
      attempts: applied.attempts,
      reviewItems: applied.reviewItems,
      knowledgePoints: applied.knowledgePoints,
      exportedAt: DateTime.tryParse(merged['exportedAt']?.toString() ?? ''),
      fileName: label,
    );
  }

  Future<SyncSummary?> sync({
    required String folderPath,
    required String folderLabel,
  }) async {
    final target = _targetFor(folderPath);
    final local = await _buildLocalSnapshot();
    Map<String, dynamic>? remote;
    try {
      if (await target.exists()) {
        final raw = await _readText(target);
        if (raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) remote = Map<String, dynamic>.from(decoded);
        }
      }
    } catch (error) {
      if (error is FormatException) {
        throw SyncException('同步文件格式异常，未覆盖原文件。请先备份或删除 $fileName 后重试。');
      }
      rethrow;
    }

    final merged = _merge(local, remote);
    await _writeText(
      target,
      const JsonEncoder.withIndent('  ').convert(merged),
    );
    final applied = await _apply(merged);
    return SyncSummary(
      questions: applied.questions,
      attempts: applied.attempts,
      reviewItems: applied.reviewItems,
      knowledgePoints: applied.knowledgePoints,
      exportedAt: DateTime.tryParse(merged['exportedAt']?.toString() ?? ''),
      fileName: folderLabel,
    );
  }

  Future<Map<String, dynamic>> _buildLocalSnapshot() async {
    return {
      'format': 'liti-sync',
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'device': Platform.operatingSystem,
      'knowledge_points': await questionRepository.exportKnowledgePointRows(),
      'questions': await questionRepository.exportQuestionRows(),
      'attempts': await studyRepository.exportAttempts(),
      'review_items': await studyRepository.exportReviewItems(),
    };
  }

  Map<String, dynamic> _merge(
    Map<String, dynamic> local,
    Map<String, dynamic>? remote,
  ) {
    if (remote == null) return local;
    final localQuestions = _listOfMaps(local['questions']);
    final remoteQuestions = _listOfMaps(remote['questions']);
    final questions = <String, Map<String, dynamic>>{};
    final updatedByKey = <String, int>{};
    for (final question in [...remoteQuestions, ...localQuestions]) {
      final hash = question['content_hash']?.toString() ?? '';
      final key = hash.isNotEmpty ? hash : question['id']?.toString() ?? '';
      if (key.isEmpty) continue;
      final updated = _intValue(question['updated_at']);
      if (!questions.containsKey(key) || updated > (updatedByKey[key] ?? -1)) {
        questions[key] = question;
        updatedByKey[key] = updated;
      }
    }
    final attempts = _mergeByIdentity(
      _listOfMaps(remote['attempts']),
      _listOfMaps(local['attempts']),
      identity: (item) => [
        item['question_id'],
        item['session_id'],
        item['created_at'],
      ].join('|'),
    );
    final reviewItems = _mergeByQuestion(
      _listOfMaps(remote['review_items']),
      _listOfMaps(local['review_items']),
    );
    final knowledgePoints = _mergeByIdentity(
      _listOfMaps(remote['knowledge_points']),
      _listOfMaps(local['knowledge_points']),
      identity: (item) => item['id']?.toString() ?? '',
    );
    return {
      'format': 'liti-sync',
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'device': local['device'],
      'knowledge_points': knowledgePoints,
      'questions': questions.values.toList(),
      'attempts': attempts,
      'review_items': reviewItems,
    };
  }

  List<Map<String, dynamic>> _mergeByIdentity(
    List<Map<String, dynamic>> first,
    List<Map<String, dynamic>> second, {
    required String Function(Map<String, dynamic>) identity,
  }) {
    final merged = <String, Map<String, dynamic>>{};
    for (final item in [...first, ...second]) {
      final key = identity(item);
      if (key.trim().isEmpty) continue;
      merged[key] = item;
    }
    return merged.values.toList();
  }

  List<Map<String, dynamic>> _mergeByQuestion(
    List<Map<String, dynamic>> first,
    List<Map<String, dynamic>> second,
  ) {
    final merged = <String, Map<String, dynamic>>{};
    for (final item in [...first, ...second]) {
      final key = item['question_id']?.toString() ?? '';
      if (key.isEmpty) continue;
      final existing = merged[key];
      if (existing == null) {
        merged[key] = item;
        continue;
      }
      final incomingWrong = _intValue(item['wrong_count']);
      final existingWrong = _intValue(existing['wrong_count']);
      if (incomingWrong > existingWrong) {
        merged[key] = item;
        continue;
      }
      if (incomingWrong < existingWrong) continue;
      // Same progress: keep the earlier due date so sync never postpones a
      // review that one device already scheduled sooner.
      final incomingDue = _intValue(item['next_review_at']);
      final existingDue = _intValue(existing['next_review_at']);
      if (incomingDue > 0 && (existingDue == 0 || incomingDue < existingDue)) {
        merged[key] = item;
      }
    }
    return merged.values.toList();
  }

  Future<({int questions, int attempts, int reviewItems, int knowledgePoints})>
  _apply(Map<String, dynamic> snapshot) async {
    final knowledgePoints = await questionRepository.mergeKnowledgePointRows(
      _listOfMaps(snapshot['knowledge_points']),
    );
    final questions = _listOfMaps(snapshot['questions']);
    final newQuestions = <Question>[];
    final existing = await questionRepository.existingHashes();
    for (final raw in questions) {
      try {
        final question = Question.fromDbMap(raw);
        if (question.contentHash.isEmpty ||
            existing.contains(question.contentHash)) {
          continue;
        }
        existing.add(question.contentHash);
        newQuestions.add(question);
      } catch (_) {
        continue;
      }
    }
    if (newQuestions.isNotEmpty) {
      await questionRepository.insertQuestions(newQuestions);
    }

    final attemptCount = await studyRepository.mergeAttempts(
      _listOfMaps(snapshot['attempts']),
    );
    final reviewCount = await studyRepository.mergeReviewItems(
      _listOfMaps(snapshot['review_items']),
    );
    return (
      questions: newQuestions.length,
      attempts: attemptCount,
      reviewItems: reviewCount,
      knowledgePoints: knowledgePoints,
    );
  }

  dynamic _targetFor(String folderPath) {
    if (folderPath.startsWith('content://') ||
        folderPath.startsWith('file://')) {
      return _SafTarget(folderPath, fileName);
    }
    return _FileTarget(File(p.join(folderPath, fileName)));
  }

  Future<String> _readText(dynamic target) async {
    if (target is _SafTarget) {
      final value = await const MethodChannel(methodChannel)
          .invokeMethod<String>('readFile', {'uri': target.uri});
      return value ?? '';
    }
    return (target as _FileTarget).file.readAsString();
  }

  Future<void> _writeText(dynamic target, String content) async {
    if (target is _SafTarget) {
      await const MethodChannel(methodChannel).invokeMethod<void>('writeFile', {
        'uri': target.uri,
        'name': target.name,
        'content': content,
      });
      return;
    }
    final file = (target as _FileTarget).file;
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
  }

  List<Map<String, dynamic>> _listOfMaps(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  int _intValue(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}

class _FileTarget {
  const _FileTarget(this.file);

  final File file;

  Future<bool> exists() => file.exists();
}

class _SafTarget {
  const _SafTarget(this.uri, this.name);

  final String uri;
  final String name;

  Future<bool> exists() async {
    final value = await const MethodChannel(SyncService.methodChannel)
        .invokeMethod<bool>('exists', {'uri': uri, 'name': name});
    return value ?? false;
  }
}
