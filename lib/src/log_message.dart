/// Severity in order from most to least urgent.
enum LogSeverity { error, warning, info, debug }

/// A log entry with the timestamp captured in the originating isolate.
class LogMessage {
  final DateTime dateTime;
  final LogSeverity severity;
  final String message;
  final String? componentName;

  LogMessage(this.dateTime, this.severity, this.message, [this.componentName]);

  @override
  String toString() => '$dateTime:$severity:$componentName:$message';
}
