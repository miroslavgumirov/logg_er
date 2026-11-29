/// Severity in order from most to least urgent.
enum LogSeverity {
  /// An operation failed.
  error,

  /// A condition may require attention.
  warning,

  /// A routine application event.
  info,

  /// Detailed diagnostic information.
  debug,
}

/// A log entry with the timestamp captured in the originating isolate.
class LogMessage {
  /// Time of the event, in the originating logger's configured time zone.
  final DateTime dateTime;

  /// Importance of the event.
  final LogSeverity severity;

  /// Text supplied by the caller.
  final String message;

  /// Optional name of the component that emitted the event.
  final String? componentName;

  /// Creates an entry with the supplied timestamp and optional component name.
  LogMessage(this.dateTime, this.severity, this.message, [this.componentName]);

  /// Formats the timestamp, severity, component, and text as colon-separated fields.
  /// An omitted component appears as `null`.
  @override
  String toString() => '$dateTime:$severity:$componentName:$message';
}
