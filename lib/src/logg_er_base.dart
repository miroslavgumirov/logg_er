import 'dart:async';
import 'dart:isolate';

import 'loggers.dart';
import 'utils.dart';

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

  @override
  String toString() => formatLog(this);
}

sealed class _LoggerInterface {
  void error(String message, [String? component]);
  void warning(String message, [String? component]);
  void info(String message, [String? component]);
  void debug(String message, [String? component]);
}

class LoggerHandler implements _LoggerInterface {
  final SendPort _sdPort;
  final bool _toUTC;

  new(this._sdPort, this._toUTC);

  void _send(LogSeverity level, String message, String? component) {
    _sdPort.send(LogMessage(getTime(_toUTC), level, message, component));
  }

  @override
  void error(String message, [String? component]) {
    _send(LogSeverity.error, message, component);
  }

  @override
  void warning(String message, [String? component]) {
    _send(LogSeverity.warning, message, component);
  }

  @override
  void info(String message, [String? component]) {
    _send(LogSeverity.info, message, component);
  }

  @override
  void debug(String message, [String? component]) {
    _send(LogSeverity.debug, message, component);
  }
}

class Logger implements _LoggerInterface {
  /// Starts listening on first access. The same handler works after [stop].
  late final LoggerHandler handler = _createHandler();
  StreamSubscription<LogMessage>? _workerMessages;

  final List<LoggerInstance> _loggers = [];
  List<LoggerInstance>? _initLoggers;
  final List<LogMessage> _logs = [];
  Future<void>? _startFuture;
  Future<void>? _stopFuture;
  final bool _toUTC;
  final Duration flushInterval;

  // Flush timer
  late final Timer _timer;
  Future<void>? _activeWrite;

  // Settings
  LogSeverity severity;

  /// Copies [loggers] in order. Each output instance may appear only once.
  /// The minimum [flushInterval] is 500 milliseconds.
  new(
    List<LoggerInstance> loggers, [
    this.severity = .info,
    this.flushInterval = const Duration(seconds: 1),
    bool toUTC = false,
  ]) : _toUTC = toUTC {
    if (flushInterval < const Duration(milliseconds: 500)) {
      throw ArgumentError.value(
        flushInterval,
        'flushInterval',
        'Must be at least 500 ms.',
      );
    }

    final outputs = List.of(loggers, growable: false);
    final seen = Set<LoggerInstance>.identity();
    for (final output in outputs) {
      if (!seen.add(output)) {
        throw ArgumentError(
          'Each output instance may appear only once in loggers.',
        );
      }
    }
    _initLoggers = outputs;
  }

  LoggerHandler _createHandler() {
    final port = ReceivePort.fromRawReceivePort(
      RawReceivePort()..keepIsolateAlive = false,
    );
    _workerMessages = port.cast<LogMessage>().listen(
      _stopFuture == null ? _receive : print,
    );
    return LoggerHandler(port.sendPort, _toUTC);
  }

  void _receive(LogMessage record) {
    if (_accepts(record.severity)) _logs.add(record);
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
  /// Worker records received from this point on are printed at every severity.
  /// Calling this before the first start is a no-op.
  Future<void> stop() {
    final started = _startFuture;
    if (started == null) return Future<void>.value();
    return _stopFuture ??= _stopOutputs(started);
  }

  Future<void> _stopOutputs(Future<void> started) async {
    _workerMessages?.onData(print);
    await started;
    _timer.cancel();
    await _activeWrite;
    await _write();
    await _loggers.map((output) async => output.stop()).wait;
  }

  bool _accepts(LogSeverity level) => level.index <= severity.index;

  void _addLog(LogSeverity level, String message, String? component) {
    if (_stopFuture != null) {
      throw StateError('Cannot log after shutdown has begun.');
    }
    if (!_accepts(level)) return;
    _logs.add(LogMessage(getTime(_toUTC), level, message, component));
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
