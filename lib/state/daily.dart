// 每天一次的自动任务共用的时间判断.

/// [last] 是上次成功的毫秒时间戳. 没有记录, 满一天, 或系统时间被调回过去, 都算到期.
bool dueDaily(int? last) {
  if (last == null) return true;
  final elapsed = DateTime.now().millisecondsSinceEpoch - last;
  return elapsed < 0 || elapsed >= Duration.millisecondsPerDay;
}
