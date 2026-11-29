import 'log_message.dart';

/// An output that receives batches of log entries.
abstract class LoggerInstance {
  /// Prepares this output to accept writes.
  Future<void> start();

  /// Writes one batch in the order supplied by the logger.
  Future<void> write(List<LogMessage> logs);

  /// Finishes pending work and releases resources.
  Future<void> stop();
}
