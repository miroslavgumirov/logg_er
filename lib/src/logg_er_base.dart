// import 'dart:async';
import 'dart:isolate';

import 'loggers.dart';

enum LogSeverity { error, warning, info, debug }

class LoggerException implements Exception {
  String message;

  new(this.message);

  @override
  String toString() => message;
}

class LogMessage {
  final DateTime dateTime;
  final LogSeverity severity;
  final String message;
  final String? componentName;

  new(this.dateTime, this.severity, this.message, [this.componentName]);
}

sealed class _LoggerInterface {
  void error(String message, [String? component]);
  void warning(String message, [String? component]);
  void info(String message, [String? component]);
  void debug(String message, [String? component]);
}

class LoggerHandler implements _LoggerInterface {
  SendPort _sdPort;

  new(this._sdPort);

  void _send(LogMessage message) {
    _sdPort.send(message);
  }

  @override
  void error(String message, [String? component]) {
    _send(LogMessage(DateTime.now(), LogSeverity.error, message, component));
  }

  @override
  void warning(String message, [String? component]) {
    _send(LogMessage(DateTime.now(), LogSeverity.warning, message, component));
  }

  @override
  void info(String message, [String? component]) {
    _send(LogMessage(DateTime.now(), LogSeverity.info, message, component));
  }

  @override
  void debug(String message, [String? component]) {
    _send(LogMessage(DateTime.now(), LogSeverity.error, message, component));
  }
}

class Logger implements _LoggerInterface {
  late final LoggerHandler _handler = LoggerHandler(_rcPort.sendPort);
  LoggerHandler get handler {
    return _handler;
  }

  late ReceivePort _rcPort = ReceivePort();
  // Loggerst and log messages
  late List<LoggerInstance> _loggers;
  List<LoggerInstance>? _initLoggers;
  List<LogMessage> _logs = [];

  // Settings
  LogSeverity severity;
  Duration flushInterval;
  bool toUTC;

  new(
    List<LoggerInstance> loggers, [
    this.severity = .info,
    this.flushInterval = const Duration(seconds: 1),
    this.toUTC = false,
  ]) : _initLoggers = loggers {
    if (loggers.isEmpty) return;
  }

  Future<void> start() async {
    for (final logger in _initLoggers!) {
      try {
        await logger.start();
        _loggers.add(logger);
      } catch (e, t) {
        print('ERROR: $e: $t');
      }
    }
    _initLoggers = null;
  }

  Future<void> stop() async {
    for (final logger in _loggers) {
      try {
        await logger.stop();
      } catch (e, t) {
        print('ERROR: $e: $t');
      }
    }
  }

  void _addLog(LogMessage message) {
    if (message.severity.index >= severity.index) {
      if (toUTC) message.dateTime.toUtc();
      _logs.add(message);
    }
  }

  Future<void> _write(LogMessage message) async {
    for (final logger in _loggers) {
      try {
        await logger.write();
      } catch (e, t) {
        print('ERROR: $e: $t');
      }
    }
  }

  @override
  void error(String message, [String? component]) {
    _addLog(LogMessage(DateTime.now(), LogSeverity.error, message, component));
  }

  @override
  void warning(String message, [String? component]) {
    _addLog(LogMessage(DateTime.now(), LogSeverity.error, message, component));
  }

  @override
  void info(String message, [String? component]) {
    _addLog(LogMessage(DateTime.now(), LogSeverity.error, message, component));
  }

  @override
  void debug(String message, [String? component]) {
    _addLog(LogMessage(DateTime.now(), LogSeverity.error, message, component));
  }
}
