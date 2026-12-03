import 'dart:convert';

import 'package:crypto/crypto.dart';

String normalizeAnswer(String? value) {
  final cleaned = (value ?? '').toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '');
  final chars = cleaned.split('')..sort();
  return chars.join();
}

String localDateKey(DateTime value) {
  final local = value.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}

DateTime startOfDay(DateTime value) {
  final local = value.toLocal();
  return DateTime(local.year, local.month, local.day);
}

String stableQuestionHash({
  required String moduleId,
  required String stem,
  required List<QuestionOption> options,
}) {
  final optionText = options
      .map((option) => '${option.key}:${option.text.trim()}')
      .join('|');
  final payload = '${moduleId.trim()}|${stem.trim()}|$optionText';
  return sha256.convert(utf8.encode(payload)).toString();
}

class QuestionOption {
  const QuestionOption({required this.key, required this.text});

  final String key;
  final String text;

  factory QuestionOption.fromJson(Map<String, dynamic> json) {
    return QuestionOption(
      key: (json['key'] ?? '').toString().trim().toUpperCase(),
      text: (json['text'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toJson() => {'key': key, 'text': text};
}

class Question {
  const Question({
    required this.id,
    required this.moduleId,
    required this.knowledgePointId,
    required this.stem,
    required this.options,
    required this.answer,
    required this.difficulty,
    this.material,
    this.explanation = '',
    this.explanationSource = 'original',
    this.source,
    this.year,
    this.region,
    this.type = 'single',
    this.tags = const [],
    this.imageUrl,
    this.contentHash = '',
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String moduleId;
  final String knowledgePointId;
  final String? material;
  final String stem;
  final List<QuestionOption> options;
  final String answer;
  final String explanation;
  final String explanationSource;
  final String? source;
  final int? year;
  final String? region;
  final int difficulty;
  final String type;
  final List<String> tags;
  final String? imageUrl;
  final String contentHash;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isMultiple => type == 'multiple';
  bool get hasExplanation => explanation.trim().isNotEmpty;
  bool get isAiExplanation => explanationSource == 'ai';
  bool get isManualExplanation => explanationSource == 'manual';

  int get answerCount => normalizeAnswer(answer).length;

  bool checkAnswer(String? selected) {
    final expected = normalizeAnswer(answer);
    final actual = normalizeAnswer(selected);
    if (expected.isEmpty) return false;
    return expected == actual;
  }

  Question copyWith({
    String? explanation,
    String? explanationSource,
    String? contentHash,
    DateTime? updatedAt,
    int? difficulty,
    List<String>? tags,
  }) {
    return Question(
      id: id,
      moduleId: moduleId,
      knowledgePointId: knowledgePointId,
      material: material,
      stem: stem,
      options: options,
      answer: answer,
      explanation: explanation ?? this.explanation,
      explanationSource: explanationSource ?? this.explanationSource,
      source: source,
      year: year,
      region: region,
      difficulty: difficulty ?? this.difficulty,
      type: type,
      tags: tags ?? this.tags,
      imageUrl: imageUrl,
      contentHash: contentHash ?? this.contentHash,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory Question.fromJson(Map<String, dynamic> json) {
    final options = <QuestionOption>[];
    final rawOptions = json['options'];
    if (rawOptions is List) {
      for (final item in rawOptions) {
        if (item is Map) {
          options.add(QuestionOption.fromJson(Map<String, dynamic>.from(item)));
        } else if (item is String) {
          options.add(
            QuestionOption(
              key: String.fromCharCode(65 + options.length),
              text: item,
            ),
          );
        }
      }
    }
    final tags = <String>[];
    if (json['tags'] is List) {
      tags.addAll((json['tags'] as List).map((item) => item.toString()));
    }
    return Question(
      id: (json['id'] ?? '').toString(),
      moduleId: (json['moduleId'] ?? json['module_id'] ?? '').toString(),
      knowledgePointId:
          (json['knowledgePointId'] ?? json['knowledge_point_id'] ?? '')
              .toString(),
      material: _nullableString(json['material']),
      stem: (json['stem'] ?? json['题干'] ?? '').toString().trim(),
      options: options,
      answer: normalizeAnswer((json['answer'] ?? json['答案'] ?? '').toString()),
      explanation: (json['explanation'] ?? json['解析'] ?? '').toString().trim(),
      explanationSource: (json['explanationSource'] ?? 'original').toString(),
      source: _nullableString(json['source'] ?? json['来源']),
      year: _nullableInt(json['year'] ?? json['年份']),
      region: _nullableString(json['region'] ?? json['地区']),
      difficulty: _nullableInt(json['difficulty'] ?? json['难度']) ?? 2,
      type: (json['type'] ?? 'single').toString(),
      tags: tags,
      imageUrl: _nullableString(json['imageUrl'] ?? json['图片']),
      contentHash: (json['contentHash'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'moduleId': moduleId,
    'knowledgePointId': knowledgePointId,
    if (material != null) 'material': material,
    'stem': stem,
    'options': options.map((option) => option.toJson()).toList(),
    'answer': answer,
    'explanation': explanation,
    'explanationSource': explanationSource,
    if (source != null) 'source': source,
    if (year != null) 'year': year,
    if (region != null) 'region': region,
    'difficulty': difficulty,
    'type': type,
    'tags': tags,
    if (imageUrl != null) 'imageUrl': imageUrl,
    if (contentHash.isNotEmpty) 'contentHash': contentHash,
  };

  Map<String, Object?> toDbMap() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return {
      'id': id,
      'module_id': moduleId,
      'knowledge_point_id': knowledgePointId,
      'material': material,
      'stem': stem,
      'options_json': jsonEncode(
        options.map((option) => option.toJson()).toList(),
      ),
      'answer': normalizeAnswer(answer),
      'explanation': explanation,
      'explanation_source': explanationSource,
      'source': source,
      'year': year,
      'region': region,
      'difficulty': difficulty,
      'type': type,
      'tags_json': jsonEncode(tags),
      'image_url': imageUrl,
      'content_hash': contentHash.isEmpty
          ? stableQuestionHash(moduleId: moduleId, stem: stem, options: options)
          : contentHash,
      'created_at': createdAt?.millisecondsSinceEpoch ?? now,
      'updated_at': updatedAt?.millisecondsSinceEpoch ?? now,
    };
  }

  factory Question.fromDbMap(Map<String, Object?> map) {
    final list = <QuestionOption>[];
    final raw = map['options_json']?.toString() ?? '[]';
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map) {
            list.add(QuestionOption.fromJson(Map<String, dynamic>.from(item)));
          }
        }
      }
    } catch (_) {
      // A malformed option list should not crash the whole library.
    }
    var tags = <String>[];
    try {
      final decoded = jsonDecode(map['tags_json']?.toString() ?? '[]');
      if (decoded is List) {
        tags = decoded.map((item) => item.toString()).toList();
      }
    } catch (_) {}
    return Question(
      id: map['id']?.toString() ?? '',
      moduleId: map['module_id']?.toString() ?? '',
      knowledgePointId: map['knowledge_point_id']?.toString() ?? '',
      material: _nullableString(map['material']),
      stem: map['stem']?.toString() ?? '',
      options: list,
      answer: map['answer']?.toString() ?? '',
      explanation: map['explanation']?.toString() ?? '',
      explanationSource: map['explanation_source']?.toString() ?? 'original',
      source: _nullableString(map['source']),
      year: _nullableInt(map['year']),
      region: _nullableString(map['region']),
      difficulty: _nullableInt(map['difficulty']) ?? 2,
      type: map['type']?.toString() ?? 'single',
      tags: tags,
      imageUrl: _nullableString(map['image_url']),
      contentHash: map['content_hash']?.toString() ?? '',
      createdAt: _dateFromEpoch(map['created_at']),
      updatedAt: _dateFromEpoch(map['updated_at']),
    );
  }
}

class KnowledgePoint {
  const KnowledgePoint({
    required this.id,
    required this.moduleId,
    required this.name,
    this.summary = '',
    this.tips = const [],
    this.estimatedMinutes = 30,
    this.sortOrder = 0,
    this.isBuiltin = false,
  });

  final String id;
  final String moduleId;
  final String name;
  final String summary;
  final List<String> tips;
  final int estimatedMinutes;
  final int sortOrder;
  final bool isBuiltin;

  factory KnowledgePoint.fromJson(
    Map<String, dynamic> json, {
    int sortOrder = 0,
    String? moduleId,
  }) {
    final tips = <String>[];
    if (json['tips'] is List) {
      tips.addAll((json['tips'] as List).map((item) => item.toString()));
    }
    return KnowledgePoint(
      id: json['id']?.toString() ?? '',
      moduleId: moduleId ?? json['moduleId']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      summary: json['summary']?.toString() ?? '',
      tips: tips,
      estimatedMinutes: _nullableInt(json['estimatedMinutes']) ?? 30,
      sortOrder: sortOrder,
      isBuiltin: true,
    );
  }

  Map<String, Object?> toDbMap() => {
    'id': id,
    'module_id': moduleId,
    'name': name,
    'summary': summary,
    'tips_json': jsonEncode(tips),
    'estimated_minutes': estimatedMinutes,
    'sort_order': sortOrder,
    'is_builtin': isBuiltin ? 1 : 0,
  };

  factory KnowledgePoint.fromDbMap(Map<String, Object?> map) {
    var tips = <String>[];
    try {
      final decoded = jsonDecode(map['tips_json']?.toString() ?? '[]');
      if (decoded is List) {
        tips = decoded.map((item) => item.toString()).toList();
      }
    } catch (_) {}
    return KnowledgePoint(
      id: map['id']?.toString() ?? '',
      moduleId: map['module_id']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      summary: map['summary']?.toString() ?? '',
      tips: tips,
      estimatedMinutes: _nullableInt(map['estimated_minutes']) ?? 30,
      sortOrder: _nullableInt(map['sort_order']) ?? 0,
      isBuiltin: (_nullableInt(map['is_builtin']) ?? 0) == 1,
    );
  }
}

class ContentModule {
  const ContentModule({
    required this.id,
    required this.name,
    required this.shortName,
    required this.description,
    required this.color,
    required this.icon,
    required this.knowledgePoints,
  });

  final String id;
  final String name;
  final String shortName;
  final String description;
  final String color;
  final String icon;
  final List<KnowledgePoint> knowledgePoints;

  factory ContentModule.fromJson(Map<String, dynamic> json) {
    final moduleId = json['id']?.toString() ?? '';
    final points = <KnowledgePoint>[];
    final rawPoints = json['knowledgePoints'];
    if (rawPoints is List) {
      for (var i = 0; i < rawPoints.length; i++) {
        if (rawPoints[i] is Map) {
          points.add(
            KnowledgePoint.fromJson(
              Map<String, dynamic>.from(rawPoints[i] as Map),
              sortOrder: i,
              moduleId: moduleId,
            ),
          );
        }
      }
    }
    return ContentModule(
      id: moduleId,
      name: json['name']?.toString() ?? '',
      shortName: json['shortName']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      color: json['color']?.toString() ?? '#356859',
      icon: json['icon']?.toString() ?? 'book',
      knowledgePoints: points,
    );
  }
}

class PhaseInfo {
  const PhaseInfo({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.description,
  });

  final String id;
  final String name;
  final String subtitle;
  final String description;

  factory PhaseInfo.fromJson(Map<String, dynamic> json) => PhaseInfo(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    subtitle: json['subtitle']?.toString() ?? '',
    description: json['description']?.toString() ?? '',
  );
}

class ContentCatalog {
  const ContentCatalog({required this.modules, required this.phases});

  final List<ContentModule> modules;
  final List<PhaseInfo> phases;

  factory ContentCatalog.fromJson(Map<String, dynamic> json) {
    final modules = <ContentModule>[];
    if (json['modules'] is List) {
      for (final item in json['modules'] as List) {
        if (item is Map) {
          modules.add(ContentModule.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final phases = <PhaseInfo>[];
    if (json['phases'] is List) {
      for (final item in json['phases'] as List) {
        if (item is Map) {
          phases.add(PhaseInfo.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    return ContentCatalog(modules: modules, phases: phases);
  }

  ContentModule? moduleById(String id) {
    for (final module in modules) {
      if (module.id == id) return module;
    }
    return null;
  }

  KnowledgePoint? knowledgePointById(String id) {
    for (final module in modules) {
      for (final point in module.knowledgePoints) {
        if (point.id == id) return point;
      }
    }
    return null;
  }

  ContentModule? moduleForKnowledgePoint(String id) {
    for (final module in modules) {
      if (module.knowledgePoints.any((point) => point.id == id)) {
        return module;
      }
    }
    return null;
  }

  List<KnowledgePoint> get allKnowledgePoints =>
      modules.expand((module) => module.knowledgePoints).toList();
}

class Paper {
  const Paper({
    required this.id,
    required this.title,
    required this.questionIds,
    required this.durationMinutes,
    this.description = '',
    this.year,
    this.region,
    this.examType = '行测',
  });

  final String id;
  final String title;
  final String description;
  final int durationMinutes;
  final int? year;
  final String? region;
  final String examType;
  final List<String> questionIds;

  factory Paper.fromJson(Map<String, dynamic> json) {
    final ids = <String>[];
    if (json['questionIds'] is List) {
      ids.addAll((json['questionIds'] as List).map((item) => item.toString()));
    }
    return Paper(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      durationMinutes: _nullableInt(json['durationMinutes']) ?? 30,
      year: _nullableInt(json['year']),
      region: _nullableString(json['region']),
      examType: json['examType']?.toString() ?? '行测',
      questionIds: ids,
    );
  }

  Map<String, Object?> toDbMap() => {
    'id': id,
    'title': title,
    'description': description,
    'duration_minutes': durationMinutes,
    'year': year,
    'region': region,
    'exam_type': examType,
    'question_ids_json': jsonEncode(questionIds),
  };

  factory Paper.fromDbMap(Map<String, Object?> map) {
    var ids = <String>[];
    try {
      final decoded = jsonDecode(map['question_ids_json']?.toString() ?? '[]');
      if (decoded is List) {
        ids = decoded.map((item) => item.toString()).toList();
      }
    } catch (_) {}
    return Paper(
      id: map['id']?.toString() ?? '',
      title: map['title']?.toString() ?? '',
      description: map['description']?.toString() ?? '',
      durationMinutes: _nullableInt(map['duration_minutes']) ?? 30,
      year: _nullableInt(map['year']),
      region: _nullableString(map['region']),
      examType: map['exam_type']?.toString() ?? '行测',
      questionIds: ids,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'description': description,
    'durationMinutes': durationMinutes,
    if (year != null) 'year': year,
    if (region != null) 'region': region,
    'examType': examType,
    'questionIds': questionIds,
  };

  Paper copyWith({List<String>? questionIds, String? description}) => Paper(
    id: id,
    title: title,
    description: description ?? this.description,
    durationMinutes: durationMinutes,
    year: year,
    region: region,
    examType: examType,
    questionIds: questionIds ?? this.questionIds,
  );
}

class SampleBank {
  const SampleBank({required this.questions, required this.papers});

  final List<Question> questions;
  final List<Paper> papers;

  factory SampleBank.fromJson(Map<String, dynamic> json) {
    final questions = <Question>[];
    if (json['questions'] is List) {
      for (final item in json['questions'] as List) {
        if (item is Map) {
          questions.add(Question.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final papers = <Paper>[];
    if (json['papers'] is List) {
      for (final item in json['papers'] as List) {
        if (item is Map) {
          papers.add(Paper.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    return SampleBank(questions: questions, papers: papers);
  }
}

enum ThemePreference { system, light, dark }

class AppSettings {
  const AppSettings({
    required this.onboarded,
    required this.targetExam,
    required this.targetDate,
    required this.dailyMinutes,
    required this.dailyGoalQuestions,
    required this.diagnosticDone,
    required this.theme,
  });

  final bool onboarded;
  final String targetExam;
  final DateTime targetDate;
  final int dailyMinutes;
  final int dailyGoalQuestions;
  final bool diagnosticDone;
  final ThemePreference theme;

  factory AppSettings.defaults() {
    final now = DateTime.now();
    return AppSettings(
      onboarded: false,
      targetExam: '国考',
      targetDate: DateTime(
        now.year,
        now.month,
        now.day,
      ).add(const Duration(days: 90)),
      dailyMinutes: 30,
      dailyGoalQuestions: 20,
      diagnosticDone: false,
      theme: ThemePreference.system,
    );
  }

  int get targetDaysLeft {
    final today = startOfDay(DateTime.now());
    final target = startOfDay(targetDate);
    return target.difference(today).inDays;
  }

  AppSettings copyWith({
    bool? onboarded,
    String? targetExam,
    DateTime? targetDate,
    int? dailyMinutes,
    int? dailyGoalQuestions,
    bool? diagnosticDone,
    ThemePreference? theme,
  }) {
    return AppSettings(
      onboarded: onboarded ?? this.onboarded,
      targetExam: targetExam ?? this.targetExam,
      targetDate: targetDate ?? this.targetDate,
      dailyMinutes: dailyMinutes ?? this.dailyMinutes,
      dailyGoalQuestions: dailyGoalQuestions ?? this.dailyGoalQuestions,
      diagnosticDone: diagnosticDone ?? this.diagnosticDone,
      theme: theme ?? this.theme,
    );
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final defaults = AppSettings.defaults();
    final rawTheme = json['theme']?.toString();
    return AppSettings(
      onboarded: json['onboarded'] == true,
      targetExam: (json['targetExam'] ?? defaults.targetExam).toString(),
      targetDate: _dateFromEpoch(json['targetDate']) ?? defaults.targetDate,
      dailyMinutes: _nullableInt(json['dailyMinutes']) ?? defaults.dailyMinutes,
      dailyGoalQuestions:
          _nullableInt(json['dailyGoalQuestions']) ??
          defaults.dailyGoalQuestions,
      diagnosticDone: json['diagnosticDone'] == true,
      theme: ThemePreference.values.firstWhere(
        (value) => value.name == rawTheme,
        orElse: () => ThemePreference.system,
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'onboarded': onboarded,
    'targetExam': targetExam,
    'targetDate': targetDate.millisecondsSinceEpoch,
    'dailyMinutes': dailyMinutes,
    'dailyGoalQuestions': dailyGoalQuestions,
    'diagnosticDone': diagnosticDone,
    'theme': theme.name,
  };
}

class AiConfig {
  const AiConfig({
    this.baseUrl = 'https://api.deepseek.com/v1',
    this.model = 'deepseek-chat',
    this.enabled = false,
  });

  final String baseUrl;
  final String model;
  final bool enabled;

  bool get isConfigured =>
      enabled && baseUrl.trim().isNotEmpty && model.trim().isNotEmpty;

  factory AiConfig.fromJson(Map<String, dynamic> json) => AiConfig(
    baseUrl: (json['baseUrl'] ?? 'https://api.deepseek.com/v1').toString(),
    model: (json['model'] ?? 'deepseek-chat').toString(),
    enabled: json['enabled'] == true,
  );

  Map<String, dynamic> toJson() => {
    'baseUrl': baseUrl,
    'model': model,
    'enabled': enabled,
  };

  AiConfig copyWith({String? baseUrl, String? model, bool? enabled}) =>
      AiConfig(
        baseUrl: baseUrl ?? this.baseUrl,
        model: model ?? this.model,
        enabled: enabled ?? this.enabled,
      );
}

enum PracticeMode { fragment, timed, review }

extension PracticeModeX on PracticeMode {
  String get label => switch (this) {
    PracticeMode.fragment => '碎片快刷',
    PracticeMode.timed => '计时训练',
    PracticeMode.review => '错题复习',
  };

  String get storageValue => name;

  bool get instantFeedback => this != PracticeMode.timed;
}

enum SessionPurpose { normal, diagnostic }

class PracticeConfig {
  PracticeConfig({
    required this.title,
    required this.mode,
    required this.questionIds,
    this.sourceType = 'smart',
    this.sourceId,
    this.durationSeconds,
    this.purpose = SessionPurpose.normal,
  });

  final String title;
  final PracticeMode mode;
  final List<String> questionIds;
  final String sourceType;
  final String? sourceId;
  final int? durationSeconds;
  final SessionPurpose purpose;

  bool get isTimed => mode == PracticeMode.timed;

  factory PracticeConfig.fromJson(Map<String, dynamic> json) {
    final ids = <String>[];
    if (json['questionIds'] is List) {
      ids.addAll((json['questionIds'] as List).map((item) => item.toString()));
    }
    return PracticeConfig(
      title: (json['title'] ?? '练习').toString(),
      mode: PracticeMode.values.firstWhere(
        (value) => value.name == json['mode'],
        orElse: () => PracticeMode.fragment,
      ),
      questionIds: ids,
      sourceType: (json['sourceType'] ?? 'smart').toString(),
      sourceId: json['sourceId']?.toString(),
      durationSeconds: _nullableInt(json['durationSeconds']),
      purpose: SessionPurpose.values.firstWhere(
        (value) => value.name == json['purpose'],
        orElse: () => SessionPurpose.normal,
      ),
    );
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'mode': mode.name,
    'questionIds': questionIds,
    'sourceType': sourceType,
    if (sourceId != null) 'sourceId': sourceId,
    if (durationSeconds != null) 'durationSeconds': durationSeconds,
    'purpose': purpose.name,
  };
}

class AnswerState {
  const AnswerState({
    required this.selected,
    required this.isCorrect,
    this.elapsedMs = 0,
  });

  final String selected;
  final bool isCorrect;
  final int elapsedMs;

  factory AnswerState.fromJson(Map<String, dynamic> json) => AnswerState(
    selected: (json['selected'] ?? '').toString(),
    isCorrect: json['isCorrect'] == true,
    elapsedMs: _nullableInt(json['elapsedMs']) ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'selected': selected,
    'isCorrect': isCorrect,
    'elapsedMs': elapsedMs,
  };
}

class PracticeState {
  PracticeState({
    required this.id,
    required this.config,
    required this.queueIds,
    required this.startedAt,
    this.currentIndex = 0,
    Map<String, String>? selections,
    Map<String, AnswerState>? firstAnswers,
    Map<String, AnswerState>? latestAnswers,
    Map<String, int>? elapsedByQuestion,
    this.feedbackVisible = false,
    this.completedAt,
  }) : selections = selections ?? {},
       firstAnswers = firstAnswers ?? {},
       latestAnswers = latestAnswers ?? {},
       elapsedByQuestion = elapsedByQuestion ?? {};

  final String id;
  final PracticeConfig config;
  final List<String> queueIds;
  int currentIndex;
  Map<String, String> selections;
  Map<String, AnswerState> firstAnswers;
  Map<String, AnswerState> latestAnswers;
  Map<String, int> elapsedByQuestion;
  DateTime startedAt;
  DateTime? completedAt;
  bool feedbackVisible;

  String? get currentQuestionId {
    if (currentIndex < 0 || currentIndex >= queueIds.length) return null;
    return queueIds[currentIndex];
  }

  String? get selectedForCurrent =>
      currentQuestionId == null ? null : selections[currentQuestionId];

  bool get isCompleted => completedAt != null;

  int get answeredBaseCount =>
      config.questionIds.where((id) => firstAnswers.containsKey(id)).length;

  int get baseCount => config.questionIds.length;

  double get baseProgress {
    if (baseCount == 0) return 0;
    return (answeredBaseCount / baseCount).clamp(0.0, 1.0);
  }

  DateDuration get elapsed {
    final end = completedAt ?? DateTime.now();
    return DateDuration(end.difference(startedAt));
  }

  bool get isTimerExpired {
    if (!config.isTimed || config.durationSeconds == null) return false;
    return DateTime.now().isAfter(
      startedAt.add(Duration(seconds: config.durationSeconds!)),
    );
  }

  Duration get remaining {
    if (!config.isTimed || config.durationSeconds == null) {
      return Duration.zero;
    }
    final end = startedAt.add(Duration(seconds: config.durationSeconds!));
    final left = end.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  factory PracticeState.fresh({
    required String id,
    required PracticeConfig config,
    required DateTime startedAt,
  }) {
    return PracticeState(
      id: id,
      config: config,
      queueIds: List<String>.from(config.questionIds),
      startedAt: startedAt,
    );
  }

  factory PracticeState.fromJson(Map<String, dynamic> json) {
    Map<String, String> selections = {};
    final rawSelections = json['selections'];
    if (rawSelections is Map) {
      rawSelections.forEach((key, value) {
        selections[key.toString()] = value?.toString() ?? '';
      });
    }
    final first = <String, AnswerState>{};
    final rawFirst = json['firstAnswers'];
    if (rawFirst is Map) {
      rawFirst.forEach((key, value) {
        if (value is Map) {
          first[key.toString()] = AnswerState.fromJson(
            Map<String, dynamic>.from(value),
          );
        }
      });
    }
    final latest = <String, AnswerState>{};
    final rawLatest = json['latestAnswers'];
    if (rawLatest is Map) {
      rawLatest.forEach((key, value) {
        if (value is Map) {
          latest[key.toString()] = AnswerState.fromJson(
            Map<String, dynamic>.from(value),
          );
        }
      });
    }
    final elapsed = <String, int>{};
    final rawElapsed = json['elapsedByQuestion'];
    if (rawElapsed is Map) {
      rawElapsed.forEach((key, value) {
        elapsed[key.toString()] = _nullableInt(value) ?? 0;
      });
    }
    final queue = <String>[];
    if (json['queueIds'] is List) {
      queue.addAll((json['queueIds'] as List).map((item) => item.toString()));
    }
    return PracticeState(
      id: (json['id'] ?? '').toString(),
      config: PracticeConfig.fromJson(
        Map<String, dynamic>.from(json['config'] as Map? ?? {}),
      ),
      queueIds: queue,
      currentIndex: _nullableInt(json['currentIndex']) ?? 0,
      selections: selections,
      firstAnswers: first,
      latestAnswers: latest,
      elapsedByQuestion: elapsed,
      startedAt: _dateFromEpoch(json['startedAt']) ?? DateTime.now(),
      feedbackVisible: json['feedbackVisible'] == true,
      completedAt: _dateFromEpoch(json['completedAt']),
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'id': id,
    'config': config.toJson(),
    'queueIds': queueIds,
    'currentIndex': currentIndex,
    'selections': selections,
    'firstAnswers': {
      for (final entry in firstAnswers.entries) entry.key: entry.value.toJson(),
    },
    'latestAnswers': {
      for (final entry in latestAnswers.entries)
        entry.key: entry.value.toJson(),
    },
    'elapsedByQuestion': elapsedByQuestion,
    'feedbackVisible': feedbackVisible,
    'startedAt': startedAt.millisecondsSinceEpoch,
    if (completedAt != null) 'completedAt': completedAt!.millisecondsSinceEpoch,
  };
}

class DateDuration {
  const DateDuration(this.value);
  final Duration value;
}

class Attempt {
  const Attempt({
    required this.questionId,
    required this.sessionId,
    required this.selectedAnswer,
    required this.isCorrect,
    required this.elapsedMs,
    required this.mode,
    required this.createdAt,
    this.id,
  });

  final int? id;
  final String questionId;
  final String sessionId;
  final String selectedAnswer;
  final bool isCorrect;
  final int elapsedMs;
  final String mode;
  final DateTime createdAt;

  Map<String, Object?> toDbMap() => {
    'question_id': questionId,
    'session_id': sessionId,
    'selected_answer': selectedAnswer,
    'is_correct': isCorrect ? 1 : 0,
    'elapsed_ms': elapsedMs,
    'mode': mode,
    'created_at': createdAt.millisecondsSinceEpoch,
  };

  factory Attempt.fromDbMap(Map<String, Object?> map) => Attempt(
    id: _nullableInt(map['id']),
    questionId: map['question_id']?.toString() ?? '',
    sessionId: map['session_id']?.toString() ?? '',
    selectedAnswer: map['selected_answer']?.toString() ?? '',
    isCorrect: (_nullableInt(map['is_correct']) ?? 0) == 1,
    elapsedMs: _nullableInt(map['elapsed_ms']) ?? 0,
    mode: map['mode']?.toString() ?? 'fragment',
    createdAt: _dateFromEpoch(map['created_at']) ?? DateTime.now(),
  );
}

class ReviewItem {
  const ReviewItem({
    required this.questionId,
    required this.stage,
    required this.nextReviewAt,
    required this.correctStreak,
    required this.wrongCount,
    required this.status,
    this.lastReviewedAt,
  });

  final String questionId;
  final int stage;
  final DateTime nextReviewAt;
  final DateTime? lastReviewedAt;
  final int correctStreak;
  final int wrongCount;
  final String status;

  bool get isMastered => status == 'mastered';

  bool isDue([DateTime? at]) {
    return nextReviewAt.isBefore(at ?? DateTime.now()) ||
        nextReviewAt.isAtSameMomentAs(at ?? DateTime.now());
  }

  factory ReviewItem.fromDbMap(Map<String, Object?> map) => ReviewItem(
    questionId: map['question_id']?.toString() ?? '',
    stage: _nullableInt(map['stage']) ?? 0,
    nextReviewAt: _dateFromEpoch(map['next_review_at']) ?? DateTime.now(),
    lastReviewedAt: _dateFromEpoch(map['last_reviewed_at']),
    correctStreak: _nullableInt(map['correct_streak']) ?? 0,
    wrongCount: _nullableInt(map['wrong_count']) ?? 0,
    status: map['status']?.toString() ?? 'learning',
  );

  Map<String, Object?> toDbMap() => {
    'question_id': questionId,
    'stage': stage,
    'next_review_at': nextReviewAt.millisecondsSinceEpoch,
    'last_reviewed_at': lastReviewedAt?.millisecondsSinceEpoch,
    'correct_streak': correctStreak,
    'wrong_count': wrongCount,
    'status': status,
  };

  ReviewItem copyWith({
    int? stage,
    DateTime? nextReviewAt,
    DateTime? lastReviewedAt,
    int? correctStreak,
    int? wrongCount,
    String? status,
  }) {
    return ReviewItem(
      questionId: questionId,
      stage: stage ?? this.stage,
      nextReviewAt: nextReviewAt ?? this.nextReviewAt,
      lastReviewedAt: lastReviewedAt ?? this.lastReviewedAt,
      correctStreak: correctStreak ?? this.correctStreak,
      wrongCount: wrongCount ?? this.wrongCount,
      status: status ?? this.status,
    );
  }
}

String? _nullableString(Object? value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

int? _nullableInt(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString().trim());
}

DateTime? _dateFromEpoch(Object? value) {
  final millis = _nullableInt(value);
  if (millis == null) return null;
  return DateTime.fromMillisecondsSinceEpoch(millis);
}
