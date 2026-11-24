import 'dart:async';
import 'dart:isolate';

import 'loggers.dart';

class LoggerException implements Exception {
  String message;

  new(this.message);

  @override
  String toString() => message;
}

enum LogSeverity { error, warning, info, debug }

class LogMessage {
  final DateTime dateTime;
  final LogSeverity severity;
  final String componentName;
  final String message;

  new(this.dateTime, this.severity, this.componentName, this.message);
}

sealed class _LoggerInterface {
  void error(LogMessage message);
  void warning(LogMessage message);
  void info(LogMessage message);
  void debug(LogMessage message);
}

class LoggerHandler implements _LoggerInterface {
  SendPort _sdPort;

  new(this._sdPort);

  @override
  void error(LogMessage message) {
    _sdPort.send(message);
  }

  @override
  void warning(LogMessage message) {
    _sdPort.send(message);
  }

  @override
  void info(LogMessage message) {
    _sdPort.send(message);
  }

  @override
  void debug(LogMessage message) {
    _sdPort.send(message);
  }
}

class Logger implements _LoggerInterface {
  late final LoggerHandler _handler = LoggerHandler(_rcPort.sendPort);
  LoggerHandler get handler {
    return _handler;
  }

  late ReceivePort _rcPort = ReceivePort();

  final List<LoggerInstance> _loggers;
  List<LogMessage> _logs = [];

  LogSeverity severity;

  new(List<LoggerInstance> loggers, [this.severity = .info])
    : _loggers = loggers {
    if (loggers.isEmpty) {
      return;
    }
  }

  void _addLog(LogMessage message) {
    _logs.add(message);
  }

  Future<void> write(LogMessage message) async {
    if (message.severity.index >= severity.index) {
      await Future.wait(_loggers.map((logger) => logger.write()));
    }
  }

  @override
  void error(LogMessage message) {
    _addLog(message);
  }

  @override
  void warning(LogMessage message) {
    _addLog(message);
  }

  @override
  void info(LogMessage message) {
    _addLog(message);
  }

  @override
  void debug(LogMessage message) {
    _addLog(message);
  }
}
