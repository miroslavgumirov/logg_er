// TODO: Put public facing types in this file.

import 'dart:async';
import 'dart:io';

import 'loggers.dart';

/// Checks if you are awesome. Spoiler: you are.
class Awesome {
  bool get isAwesome => true;
}

class LoggerException implements Exception{
  
}

enum LogSeverity {error, warning, info, debug}

class LogMessage{
  final DateTime dateTime;
  final LogSeverity severity;
  final String componentName;
  final String message;

  new(this.dateTime, this.severity, this.componentName, this.message);
}

sealed class _LoggerInterface{
  Future<void> error(LogMessage message);
  Future<void> warning(LogMessage message);
  Future<void> info(LogMessage message);
  Future<void> debug(LogMessage message);
}

class LoggerHandler implements _LoggerInterface{}

class Logger implements _LoggerInterface{
  late final LoggerHandler _handler = LoggerHandler();
  LoggerHandler get handler {
    return _handler;
    }
  
  final List<LoggerInstance> _loggers;

  LogSeverity severity;

  new(List<LoggerInstance> loggers, [this.severity = .info]): _loggers = loggers {
    if (loggers.isEmpty) {
      throw Exception();
    }
  }

  Future<void> write(LogMessage message) async {
    if (message.severity.index >= severity.index) {
      await Future.wait(_loggers.map((logger) => logger.write()));
    }
  }

}