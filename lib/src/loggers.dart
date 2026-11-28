import 'logg_er_base.dart' show LogMessage;

abstract class LoggerInstance {
  Future<void> start();
  Future<void> stop();
  Future<void> write(List<LogMessage> logs);
}

class FileLogger implements LoggerInstance {
  @override
  Future<void> start() async {
    return;
  }

  @override
  Future<void> stop() async {
    return;
  }

  @override
  Future<void> write(List<LogMessage> logs) async {
    return;
  }
}
