import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/utils.dart';
import '../data/models.dart';
import '../data/repositories.dart';
import '../providers.dart';
import 'practice_session_page.dart';

Future<void> launchPractice(
  BuildContext context,
  WidgetRef ref,
  PracticeConfig config, {
  bool replaceCurrent = false,
}) async {
  final questionRepository = ref.read(questionRepositoryProvider);
  try {
    final questions = await questionRepository.getQuestionsByIds(
      config.questionIds,
    );
    if (questions.isEmpty) {
      if (context.mounted) {
        showAppSnack(context, '没有找到可练习的题目。', error: true);
      }
      return;
    }
    final availableIds = questions.map((question) => question.id).toList();
    final adjustedConfig = PracticeConfig(
      title: config.title,
      mode: config.mode,
      questionIds: availableIds,
      sourceType: config.sourceType,
      sourceId: config.sourceId,
      durationSeconds: config.durationSeconds,
      purpose: config.purpose,
    );
    final studyRepository = ref.read(studyRepositoryProvider);
    await studyRepository.abandonActiveSessions();
    final state = PracticeState.fresh(
      id: newId(),
      config: adjustedConfig,
      startedAt: DateTime.now(),
    );
    await studyRepository.saveActiveSession(state);
    if (!context.mounted) return;
    final route = MaterialPageRoute<void>(
      builder: (_) =>
          PracticeSessionPage(initialState: state, questions: questions),
    );
    if (replaceCurrent) {
      await Navigator.of(context).pushReplacement(route);
    } else {
      await Navigator.of(context).push(route);
    }
    refreshStudyData(ref);
  } catch (error) {
    if (context.mounted) {
      showAppSnack(context, '无法开始练习：$error', error: true);
    }
  }
}

Future<void> resumePractice(
  BuildContext context,
  WidgetRef ref,
  PracticeState state,
) async {
  final questionRepository = ref.read(questionRepositoryProvider);
  try {
    final questions = await questionRepository.getQuestionsByIds(
      state.config.questionIds,
    );
    if (questions.isEmpty) {
      if (context.mounted) {
        showAppSnack(context, '上次练习的题目已被删除，无法继续。', error: true);
      }
      await ref.read(studyRepositoryProvider).deleteSession(state.id);
      return;
    }
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            PracticeSessionPage(initialState: state, questions: questions),
      ),
    );
    refreshStudyData(ref);
  } catch (error) {
    if (context.mounted) {
      showAppSnack(context, '恢复练习失败：$error', error: true);
    }
  }
}
