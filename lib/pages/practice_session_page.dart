import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/models.dart';
import '../providers.dart';
import 'practice_result_page.dart';
import 'question_widgets.dart';

class PracticeSessionPage extends ConsumerStatefulWidget {
  const PracticeSessionPage({
    super.key,
    required this.initialState,
    required this.questions,
  });

  final PracticeState initialState;
  final List<Question> questions;

  @override
  ConsumerState<PracticeSessionPage> createState() =>
      _PracticeSessionPageState();
}

class _PracticeSessionPageState extends ConsumerState<PracticeSessionPage>
    with WidgetsBindingObserver {
  late PracticeState _state;
  late Map<String, Question> _questionById;
  Timer? _ticker;
  final _scrollController = ScrollController();
  DateTime _questionStartedAt = DateTime.now();
  bool _busy = false;
  bool _finishing = false;

  int get _fragmentElapsedMs {
    var total = _state.elapsedByQuestion.values.fold<int>(0, (a, b) => a + b);
    if (!_state.feedbackVisible) {
      total += DateTime.now().difference(_questionStartedAt).inMilliseconds;
    }
    return total;
  }

  Question? get _currentQuestion {
    final id = _state.currentQuestionId;
    if (id == null) return null;
    return _questionById[id];
  }

  @override
  void initState() {
    super.initState();
    _state = widget.initialState;
    _questionById = {
      for (final question in widget.questions) question.id: question,
    };
    _questionStartedAt = DateTime.now();
    WidgetsBinding.instance.addObserver(this);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      if (_state.config.isTimed &&
          _state.remaining == Duration.zero &&
          !_finishing) {
        _finishTimed(autoSubmit: true);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_state.config.isTimed && _state.isTimerExpired) {
        _finishTimed(autoSubmit: true);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _flushTimedElapsed();
      _persist();
    } else if (state == AppLifecycleState.resumed) {
      if (_state.config.isTimed && _state.isTimerExpired && !_finishing) {
        _finishTimed(autoSubmit: true);
      } else {
        setState(() {});
      }
    }
  }

  void _flushTimedElapsed() {
    if (!_state.config.isTimed) return;
    final id = _state.currentQuestionId;
    if (id == null) return;
    final diff = DateTime.now().difference(_questionStartedAt).inMilliseconds;
    if (diff <= 0) return;
    _state.elapsedByQuestion[id] = (_state.elapsedByQuestion[id] ?? 0) + diff;
    _questionStartedAt = DateTime.now();
  }

  Future<void> _persist() async {
    await ref.read(studyRepositoryProvider).saveActiveSession(_state);
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  void _selectOption(Question question, String key) {
    if (_state.feedbackVisible || _busy) return;
    final id = question.id;
    final current = _state.selections[id] ?? '';
    if (question.isMultiple) {
      final values = current.split('').toSet();
      if (values.contains(key)) {
        values.remove(key);
      } else {
        values.add(key);
      }
      final sorted = values.toList()..sort();
      _state.selections[id] = sorted.join();
    } else {
      _state.selections[id] = key;
    }
    setState(() {});
    unawaited(_persist());
  }

  Future<void> _submitCurrent({bool blank = false}) async {
    if (_busy || _state.feedbackVisible) return;
    final question = _currentQuestion;
    if (question == null) return;
    final qid = question.id;
    final selected = blank ? '' : (_state.selections[qid] ?? '');
    if (!blank && selected.isEmpty) {
      showAppSnack(context, '先选择一个答案，或者直接查看解析。');
      return;
    }
    setState(() => _busy = true);
    try {
      final elapsed = math.max(
        0,
        DateTime.now().difference(_questionStartedAt).inMilliseconds,
      );
      final totalElapsed = (_state.elapsedByQuestion[qid] ?? 0) + elapsed;
      _state.elapsedByQuestion[qid] = totalElapsed;
      _questionStartedAt = DateTime.now();
      final isCorrect = question.checkAnswer(selected);
      final answer = AnswerState(
        selected: selected,
        isCorrect: isCorrect,
        elapsedMs: totalElapsed,
      );
      _state.latestAnswers[qid] = answer;
      _state.firstAnswers.putIfAbsent(qid, () => answer);
      _state.feedbackVisible = true;
      final appearances = _state.queueIds.where((id) => id == qid).length;
      if (!isCorrect && appearances < 3 && !_state.config.isTimed) {
        _state.queueIds.add(qid);
      }
      await ref
          .read(studyRepositoryProvider)
          .recordAnswer(
            questionId: qid,
            sessionId: _state.id,
            selectedAnswer: selected,
            isCorrect: isCorrect,
            elapsedMs: elapsed,
            mode: _state.config.mode,
          );
      await _persist();
      if (mounted) setState(() {});
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _goTo(int index) {
    if (index < 0 || index >= _state.queueIds.length || _busy) return;
    if (_state.config.isTimed) _flushTimedElapsed();
    _state.currentIndex = index;
    _state.feedbackVisible = false;
    _questionStartedAt = DateTime.now();
    setState(() {});
    unawaited(_persist());
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToTop());
  }

  void _next() {
    if (_state.currentIndex >= _state.queueIds.length - 1) {
      if (_state.config.isTimed) {
        _confirmSubmitTimed();
      } else {
        _finishFragment();
      }
      return;
    }
    _goTo(_state.currentIndex + 1);
  }

  Future<void> _confirmSubmitTimed() async {
    final unanswered = _state.config.questionIds
        .where((id) => (_state.selections[id] ?? '').isEmpty)
        .length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认交卷？'),
        content: Text(
          unanswered == 0
              ? '交卷后将立即判分并生成错题复习计划。'
              : '还有 $unanswered 道题未作答，未作答题目会按错误计入本次训练。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('继续检查'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认交卷'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _finishTimed(autoSubmit: false);
    }
  }

  Future<void> _finishTimed({required bool autoSubmit}) async {
    if (_finishing) return;
    setState(() => _finishing = true);
    _ticker?.cancel();
    _flushTimedElapsed();
    final answers =
        <
          ({
            String questionId,
            String selectedAnswer,
            bool isCorrect,
            int elapsedMs,
          })
        >[];
    for (final id in _state.config.questionIds) {
      final question = _questionById[id];
      if (question == null) continue;
      final selected = _state.selections[id] ?? '';
      final isCorrect = question.checkAnswer(selected);
      final elapsed = _state.elapsedByQuestion[id] ?? 0;
      final answer = AnswerState(
        selected: selected,
        isCorrect: isCorrect,
        elapsedMs: elapsed,
      );
      _state.firstAnswers.putIfAbsent(id, () => answer);
      _state.latestAnswers[id] = answer;
      answers.add((
        questionId: id,
        selectedAnswer: selected,
        isCorrect: isCorrect,
        elapsedMs: elapsed,
      ));
    }
    _state.completedAt = DateTime.now();
    try {
      await ref
          .read(studyRepositoryProvider)
          .recordAnswers(
            answers,
            sessionId: _state.id,
            mode: _state.config.mode,
          );
      if (_state.config.purpose == SessionPurpose.diagnostic) {
        final settings = ref.read(settingsControllerProvider).valueOrNull;
        if (settings != null && !settings.diagnosticDone) {
          await ref
              .read(settingsControllerProvider.notifier)
              .markDiagnosticDone();
        }
      }
      await _persist();
      refreshStudyData(ref);
      if (!mounted) return;
      if (autoSubmit) {
        showAppSnack(context, '计时结束，已自动交卷。');
      }
      _openResult();
    } catch (error) {
      if (mounted) {
        showAppSnack(context, '交卷失败：$error', error: true);
        setState(() => _finishing = false);
        _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) setState(() {});
        });
      }
    }
  }

  Future<void> _finishFragment() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    _state.completedAt = DateTime.now();
    try {
      await _persist();
      refreshStudyData(ref);
      if (!mounted) return;
      _openResult();
    } catch (error) {
      if (mounted) {
        showAppSnack(context, '保存结果失败：$error', error: true);
        setState(() => _finishing = false);
      }
    }
  }

  void _openResult() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) =>
            PracticeResultPage(state: _state, questions: widget.questions),
      ),
    );
  }

  Future<void> _handleClose() async {
    if (_busy || _finishing) return;
    final timed = _state.config.isTimed;
    final action = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('要暂时离开吗？'),
        content: Text(
          timed
              ? '本场计时练习会保存当前进度，但计时不会暂停；下次打开后按真实剩余时间继续。'
              : '当前进度会保存，下次可以从首页继续。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('继续练习'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'end'),
            child: Text(timed ? '提前交卷' : '结束本轮'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'save'),
            child: const Text('保存并退出'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'end') {
      if (timed) {
        await _finishTimed(autoSubmit: false);
      } else {
        await _finishFragment();
      }
      return;
    }
    if (action == 'save') {
      _flushTimedElapsed();
      await _persist();
      if (mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _showAnswerSheet() async {
    final answered = _state.selections.entries
        .where((entry) => entry.value.isNotEmpty)
        .map((entry) => entry.key)
        .toSet();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final scheme = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '答题卡',
                      style: Theme.of(sheetContext).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const Spacer(),
                    Text(
                      '已答 ${answered.length}/${_state.config.questionIds.length}',
                      style: Theme.of(sheetContext).textTheme.labelMedium
                          ?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.5),
                          ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Flexible(
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 9,
                      runSpacing: 9,
                      children: [
                        for (
                          var i = 0;
                          i < _state.config.questionIds.length;
                          i++
                        )
                          _AnswerSheetButton(
                            number: i + 1,
                            answered:
                                _state.selections[_state
                                    .config
                                    .questionIds[i]] !=
                                null,
                            current: _state.currentIndex == i,
                            onTap: () {
                              Navigator.pop(sheetContext);
                              _goTo(i);
                            },
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _confirmSubmitTimed();
                    },
                    child: const Text('交卷并查看结果'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showMore() async {
    final value = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ActionTile(
                icon: Icons.flag_outlined,
                title: _state.config.isTimed ? '提前交卷' : '提前结束本轮',
                subtitle: '已作答的题目会保留，未作答题目不会计入错题本',
                onTap: () => Navigator.pop(
                  context,
                  _state.config.isTimed ? 'submit' : 'finish',
                ),
              ),
              ActionTile(
                icon: Icons.save_outlined,
                title: '保存并退出',
                onTap: () => Navigator.pop(context, 'exit'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || value == null) return;
    if (value == 'submit') {
      await _confirmSubmitTimed();
    } else if (value == 'finish') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('提前结束本轮？'),
          content: const Text('已作答的题目会正常记录，错题复习计划也会保留。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('继续练习'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('结束'),
            ),
          ],
        ),
      );
      if (ok == true) await _finishFragment();
    } else if (value == 'exit') {
      _flushTimedElapsed();
      await _persist();
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final question = _currentQuestion;
    final catalog = ref.watch(contentCatalogProvider);
    final module = question == null
        ? null
        : catalog.moduleById(question.moduleId);
    final kp = question == null
        ? null
        : catalog.knowledgePointById(question.knowledgePointId);
    final isTimed = _state.config.isTimed;
    final displayIndex = _state.currentIndex + 1;
    final total = _state.queueIds.length;
    final progress = isTimed
        ? (_state.selections.entries
                      .where(
                        (entry) =>
                            entry.value.isNotEmpty &&
                            _state.config.questionIds.contains(entry.key),
                      )
                      .length /
                  _state.config.questionIds.length)
              .clamp(0.0, 1.0)
        : _state.baseProgress;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleClose();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: IconButton(
            onPressed: _handleClose,
            icon: const Icon(Icons.close_rounded),
          ),
          titleSpacing: 0,
          title: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _state.config.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      isTimed ? '计时训练 · 交卷后统一查看解析' : '碎片快刷 · 答错题会在本轮再次出现',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (isTimed)
                _TimerBadge(
                  label: formatClock(_state.remaining),
                  urgent: _state.remaining.inSeconds <= 300,
                )
              else
                _TimerBadge(
                  label: formatClock(
                    Duration(milliseconds: _fragmentElapsedMs),
                  ),
                  neutral: true,
                ),
            ],
          ),
          actions: [
            if (isTimed)
              IconButton(
                tooltip: '答题卡',
                onPressed: _showAnswerSheet,
                icon: const Icon(Icons.grid_view_rounded),
              ),
            IconButton(
              tooltip: '更多',
              onPressed: _showMore,
              icon: const Icon(Icons.more_horiz_rounded),
            ),
            const SizedBox(width: 4),
          ],
        ),
        bottomNavigationBar: question == null
            ? null
            : _buildBottomBar(context, question),
        body: question == null
            ? const Center(child: Text('题目数据缺失'))
            : SafeArea(
                top: false,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 960;
                    return SingleChildScrollView(
                      controller: _scrollController,
                      padding: EdgeInsets.fromLTRB(
                        wide ? 28 : 16,
                        12,
                        wide ? 28 : 16,
                        28,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1120),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          isTimed
                                              ? '已答 ${_state.selections.values.where((value) => value.isNotEmpty).length} / ${_state.config.questionIds.length}'
                                              : '已完成 ${_state.answeredBaseCount} / ${_state.baseCount} 道基础题',
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                                color: scheme.onSurface
                                                    .withValues(alpha: 0.52),
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                        const SizedBox(height: 8),
                                        ThinProgressBar(value: progress),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Text(
                                    isTimed
                                        ? '第 $displayIndex / ${_state.config.questionIds.length} 题'
                                        : '第 $displayIndex / $total 题',
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                          color: scheme.onSurface.withValues(
                                            alpha: 0.45,
                                          ),
                                        ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              if (wide)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: _buildQuestionColumn(
                                        context,
                                        question,
                                        module?.name ?? question.moduleId,
                                        kp?.name ?? question.knowledgePointId,
                                        module?.id ?? question.moduleId,
                                      ),
                                    ),
                                    const SizedBox(width: 18),
                                    SizedBox(
                                      width: 272,
                                      child: _buildSidebar(context),
                                    ),
                                  ],
                                )
                              else
                                _buildQuestionColumn(
                                  context,
                                  question,
                                  module?.name ?? question.moduleId,
                                  kp?.name ?? question.knowledgePointId,
                                  module?.id ?? question.moduleId,
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context, Question question) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 11, 24, 11),
              child: _buildFooterActions(
                context,
                question,
                _state.feedbackVisible,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuestionColumn(
    BuildContext context,
    Question question,
    String moduleName,
    String pointName,
    String moduleId,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent = AppColors.moduleColor(moduleId);
    final selected = _state.selections[question.id] ?? '';
    final feedback = _state.feedbackVisible;
    final answer = _state.latestAnswers[question.id];
    final isCorrect = answer?.isCorrect ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SurfaceCard(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              QuestionMeta(
                question: question,
                moduleLabel: moduleName,
                pointLabel: pointName,
                color: accent,
              ),
              if (question.material != null &&
                  question.material!.trim().isNotEmpty) ...[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(15),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(
                      alpha: 0.5,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '材料',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurface.withValues(alpha: 0.45),
                          letterSpacing: 1.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 7),
                      SelectableText(
                        question.material!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          height: 1.75,
                          color: scheme.onSurface.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              SelectableText(
                question.stem,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 17,
                  height: 1.8,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (question.imageUrl != null &&
                  question.imageUrl!.trim().isNotEmpty) ...[
                const SizedBox(height: 14),
                QuestionImage(url: question.imageUrl!),
              ],
              if (question.type == 'multiple') ...[
                const SizedBox(height: 10),
                Text(
                  '多选题：选出所有正确选项后提交',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.secondary,
                  ),
                ),
              ],
              const SizedBox(height: 18),
              for (final option in question.options)
                AnswerOptionTile(
                  label: option.key,
                  text: option.text,
                  state: _optionState(
                    option.key,
                    question,
                    selected,
                    feedback,
                    isCorrect,
                  ),
                  onTap: feedback
                      ? null
                      : () => _selectOption(question, option.key),
                  trailing:
                      feedback &&
                          normalizeAnswer(question.answer).contains(option.key)
                      ? Icon(
                          Icons.check_circle_rounded,
                          size: 20,
                          color: AppColors.success,
                        )
                      : null,
                ),
            ],
          ),
        ),
        if (feedback) ...[
          const SizedBox(height: 14),
          ExplanationPanel(
            question: question,
            selectedAnswer: selected,
            isCorrect: isCorrect,
            onUpdated: (updated) {
              setState(() => _questionById[updated.id] = updated);
            },
          ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  OptionVisualState _optionState(
    String key,
    Question question,
    String selected,
    bool feedback,
    bool isCorrect,
  ) {
    final selectedKeys = normalizeAnswer(selected);
    final correctKeys = normalizeAnswer(question.answer);
    if (feedback) {
      if (correctKeys.contains(key)) return OptionVisualState.correct;
      if (selectedKeys.contains(key)) return OptionVisualState.wrong;
      return OptionVisualState.muted;
    }
    if (selectedKeys.contains(key)) return OptionVisualState.selected;
    return OptionVisualState.normal;
  }

  Widget _buildFooterActions(
    BuildContext context,
    Question question,
    bool feedback,
  ) {
    final isTimed = _state.config.isTimed;
    final isLast = _state.currentIndex >= _state.queueIds.length - 1;
    if (isTimed) {
      return Row(
        children: [
          OutlinedButton.icon(
            onPressed: _state.currentIndex == 0
                ? null
                : () => _goTo(_state.currentIndex - 1),
            icon: const Icon(Icons.arrow_back_rounded, size: 18),
            label: const Text('上一题'),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton.icon(
              onPressed: isLast ? _confirmSubmitTimed : _next,
              icon: Icon(
                isLast ? Icons.done_all_rounded : Icons.arrow_forward_rounded,
                size: 18,
              ),
              label: Text(isLast ? '交卷' : '下一题'),
            ),
          ),
        ],
      );
    }
    if (!feedback) {
      return Row(
        children: [
          TextButton(
            onPressed: _busy ? null : () => _submitCurrent(blank: true),
            child: const Text('不会，直接看解析'),
          ),
          const Spacer(),
          FilledButton.icon(
            onPressed: (_busy || (_state.selections[question.id] ?? '').isEmpty)
                ? null
                : _submitCurrent,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_rounded, size: 19),
            label: const Text('确认答案'),
          ),
        ],
      );
    }
    return Row(
      children: [
        if (_state.currentIndex == 0)
          OutlinedButton(onPressed: _handleClose, child: const Text('暂时离开'))
        else
          OutlinedButton.icon(
            onPressed: () => _goTo(_state.currentIndex - 1),
            icon: const Icon(Icons.arrow_back_rounded, size: 18),
            label: const Text('上一题'),
          ),
        const Spacer(),
        FilledButton.icon(
          onPressed: isLast ? _finishFragment : _next,
          icon: Icon(
            isLast ? Icons.done_all_rounded : Icons.arrow_forward_rounded,
            size: 18,
          ),
          label: Text(isLast ? '查看结果' : '下一题'),
        ),
      ],
    );
  }

  Widget _buildSidebar(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (_state.config.isTimed) {
      final answered = _state.selections.entries
          .where(
            (entry) =>
                entry.value.isNotEmpty &&
                _state.config.questionIds.contains(entry.key),
          )
          .length;
      return Column(
        children: [
          SurfaceCard(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '答题卡',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '$answered/${_state.config.questionIds.length}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < _state.config.questionIds.length; i++)
                      _AnswerSheetButton(
                        number: i + 1,
                        answered:
                            (_state.selections[_state.config.questionIds[i]] ??
                                    '')
                                .isNotEmpty,
                        current: _state.currentIndex == i,
                        onTap: () => _goTo(i),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: _confirmSubmitTimed,
                  icon: const Icon(Icons.done_all_rounded, size: 18),
                  label: const Text('交卷'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 44),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const InfoBanner(
            message: '计时结束会自动交卷。交卷前可以先跳题检查，不会因为切题损失剩余时间。',
            icon: Icons.timer_outlined,
          ),
        ],
      );
    }
    final wrongQueued =
        _state.queueIds.length - _state.config.questionIds.length;
    return Column(
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '本轮概览',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 14),
              StatLine(
                label: '基础题完成',
                value: '${_state.answeredBaseCount}/${_state.baseCount}',
              ),
              const SizedBox(height: 8),
              StatLine(label: '错题回炉', value: '$wrongQueued 道'),
              const SizedBox(height: 8),
              StatLine(label: '当前轮次', value: '第 ${_state.currentIndex + 1} 题'),
              const SizedBox(height: 16),
              const InfoBanner(
                message: '答错的题会在本轮末尾再次出现，最多再练两次，帮助你在遗忘前重新提取一次。',
                icon: Icons.replay_rounded,
                color: AppColors.cinnabar,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SurfaceCard(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const SoftIcon(icon: Icons.touch_app_outlined, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '先自己判断，再点“确认答案”。看解析前多停一秒，记忆会更牢。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    height: 1.6,
                    color: scheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TimerBadge extends StatelessWidget {
  const _TimerBadge({
    required this.label,
    this.urgent = false,
    this.neutral = false,
  });

  final String label;
  final bool urgent;
  final bool neutral;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = urgent
        ? scheme.error
        : (neutral ? scheme.onSurface.withValues(alpha: 0.6) : scheme.primary);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.timer_outlined, size: 15, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _AnswerSheetButton extends StatelessWidget {
  const _AnswerSheetButton({
    required this.number,
    required this.answered,
    required this.current,
    required this.onTap,
  });

  final int number;
  final bool answered;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = answered
        ? scheme.primary.withValues(alpha: 0.12)
        : scheme.surfaceContainerHighest.withValues(alpha: 0.45);
    final borderColor = current
        ? scheme.primary
        : (answered
              ? scheme.primary.withValues(alpha: 0.25)
              : scheme.outlineVariant);
    return SizedBox(
      width: 38,
      height: 38,
      child: Material(
        color: background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: borderColor, width: current ? 1.6 : 1),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Center(
            child: Text(
              '$number',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: current ? FontWeight.w800 : FontWeight.w500,
                color: answered
                    ? scheme.primary
                    : scheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
