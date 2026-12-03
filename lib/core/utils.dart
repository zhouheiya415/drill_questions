import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

String formatPercent(double value, {int decimals = 0}) {
  if (value.isNaN || value.isInfinite) return '—';
  return '${(value * 100).toStringAsFixed(decimals)}%';
}

String formatMinutes(int minutes) {
  if (minutes <= 0) return '0 分钟';
  if (minutes < 60) return '$minutes 分钟';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? '$hours 小时' : '$hours 小时 $rest 分';
}

String formatStudyDuration(int milliseconds) {
  final minutes = (milliseconds / 60000).round();
  if (minutes < 1) return '不到 1 分钟';
  return formatMinutes(minutes);
}

String formatClock(Duration duration) {
  final safe = duration.isNegative ? Duration.zero : duration;
  final minutes = safe.inMinutes;
  final seconds = safe.inSeconds % 60;
  return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}

String formatShortDate(DateTime date) => DateFormat('M月d日').format(date);

String formatFullDate(DateTime date) => DateFormat('yyyy年M月d日').format(date);

String formatWeekday(DateTime date) {
  const weekdays = ['一', '二', '三', '四', '五', '六', '日'];
  return '周${weekdays[date.weekday - 1]}';
}

String formatRelativeDate(DateTime date, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final day = DateTime(current.year, current.month, current.day);
  final target = DateTime(date.year, date.month, date.day);
  final diff = day.difference(target).inDays;
  if (diff == 0) return '今天';
  if (diff == 1) return '昨天';
  if (diff > 1 && diff < 7) return '$diff 天前';
  return formatShortDate(date);
}

String formatTargetCountdown(int days) {
  if (days < 0) return '目标日期已过';
  if (days == 0) return '今天上考场';
  return '距目标还有 $days 天';
}

String difficultyLabel(int difficulty) {
  final value = difficulty.clamp(1, 5);
  return '难度 ${'●' * value}${'○' * (5 - value)}';
}

IconData moduleIcon(String icon) => switch (icon) {
  'forum' => Icons.forum_rounded,
  'calculate' => Icons.calculate_rounded,
  'account_tree' => Icons.account_tree_rounded,
  'bar_chart' => Icons.bar_chart_rounded,
  'public' => Icons.public_rounded,
  _ => Icons.menu_book_rounded,
};

String equipmentShort(String modeName) => switch (modeName) {
  'timed' => '计时',
  'review' => '复习',
  _ => '快刷',
};

void showAppSnack(BuildContext context, String message, {bool error = false}) {
  final scheme = Theme.of(context).colorScheme;
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              error ? Icons.error_outline_rounded : Icons.info_outline_rounded,
              color: error ? const Color(0xFFFFDAD4) : Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: error
            ? scheme.error
            : Theme.of(context).snackBarTheme.backgroundColor,
      ),
    );
}

int daysUntil(DateTime target, {DateTime? from}) {
  final now = from ?? DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(target.year, target.month, target.day);
  return day.difference(today).inDays;
}
