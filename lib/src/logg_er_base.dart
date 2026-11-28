// import 'dart:async';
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
  final List<LoggerInstance> _loggers = [];
  List<LoggerInstance>? _initLoggers;
  List<LogMessage> _logs = [];
  Future<void>? _startFuture;
  Future<void>? _stopFuture;

  // Flush timer
  late final Timer _timer;
  Future<void>? _activeWrite;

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

  /// Starts each output once. A stopped Logger cannot be restarted.
  Future<void> start() {
    if (_stopFuture != null) {
      return Future<void>.error(StateError('Logger shutdown has begun.'));
    }
    // Publish the future before invoking any user-supplied output.
    return _startFuture ??= Future<void>.microtask(_startOutputs);
  }

  Future<void> _startOutputs() async {
    for (final logger in _initLoggers!) {
      try {
        await logger.start();
        _loggers.add(logger);
      } catch (error, stack) {
        print('${logger.runtimeType} failed to start: $error\n$stack');
      }
    }
    _initLoggers = null;

    _timer = Timer.periodic(flushInterval, (_) {
      _activeWrite ??= _write().whenComplete(() {
        _activeWrite = null;
      });
    });
  }

  /// Stops accepting local entries, drains pending writes and closes the outputs.
  /// Calling this before the first start is a no-op.
  Future<void> stop() {
    final started = _startFuture;
    if (started == null) return Future<void>.value();
    return _stopFuture ??= _stopOutputs(started);
  }

  Future<void> _stopOutputs(Future<void> started) async {
    await started;
    _timer.cancel();
    await _activeWrite;
    await _write();
    await _loggers.map((output) async => output.stop()).wait;
  }

  void _addLog(LogSeverity level, String message, String? component) {
    if (_stopFuture != null) {
      throw StateError('Cannot log after shutdown has begun.');
    }
    if (level.index > severity.index) return;
    final timestamp = toUTC ? DateTime.timestamp() : DateTime.now();
    _logs.add(LogMessage(timestamp, level, message, component));
  }

  Future<void> _write() async {
    if (_logs.isEmpty) return;

    final batch = List<LogMessage>.unmodifiable(_logs);
    _logs.clear();

    final errors = await Future.wait<String?>(
      _loggers.map((logger) async {
        try {
          await logger.write(batch);
          return null;
        } catch (error, stack) {
          return '${logger.runtimeType} failed to write: $error\n$stack';
        }
      }),
    );

    for (final error in errors.whereType<String>()) {
      print(error);
    }
  }

  @override
  void error(String message, [String? component]) {
    _addLog(LogSeverity.error, message, component);
  }

  @override
  void warning(String message, [String? component]) {
    _addLog(LogSeverity.warning, message, component);
  }

  @override
  void info(String message, [String? component]) {
    _addLog(LogSeverity.info, message, component);
  }

  @override
  void debug(String message, [String? component]) {
    _addLog(LogSeverity.debug, message, component);
  }
}
