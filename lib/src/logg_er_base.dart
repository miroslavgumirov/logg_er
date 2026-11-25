import 'dart:async';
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
  final String? componentName;
  final String message;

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

  final List<LoggerInstance> _loggers;
  List<LogMessage> _logs = [];

  LogSeverity severity;
  Duration flushInterval;
  bool toUTC;

  new(
    List<LoggerInstance> loggers, [
    this.severity = .info,
    this.flushInterval = Duration(seconds: 1),
    this.toUTC = false,
  ]) : _loggers = loggers {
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
