import 'dart:async';
import 'dart:isolate';

import 'log_message.dart';
import 'logger_instance.dart';

DateTime _timestamp(bool utc) => utc ? DateTime.timestamp() : DateTime.now();

mixin _LogMethods {
  void _log(LogSeverity level, String message, String? component);

  /// Logs an operation failure, optionally tagged with its [component].
  void error(String message, [String? component]) =>
      _log(LogSeverity.error, message, component);

  /// Logs a condition that may require attention.
  void warning(String message, [String? component]) =>
      _log(LogSeverity.warning, message, component);

  /// Logs a routine application event.
  void info(String message, [String? component]) =>
      _log(LogSeverity.info, message, component);

  /// Logs diagnostic details at the least urgent severity.
  void debug(String message, [String? component]) =>
      _log(LogSeverity.debug, message, component);
}

/// Pass [Logger.handler] to a worker isolate to send entries to its logger.
class LoggerHandler with _LogMethods {
  final SendPort _sendPort;
  final bool _toUTC;

  /// Sends timestamped [LogMessage] objects to the supplied port.
  LoggerHandler(this._sendPort, this._toUTC);

  @override
  void _log(LogSeverity level, String message, String? component) {
    _sendPort.send(LogMessage(_timestamp(_toUTC), level, message, component));
  }
}

/// Buffers local and worker entries and writes batches to the configured outputs.
class Logger with _LogMethods {
  /// Starts listening on first access. After [stop], worker entries are printed.
  late final LoggerHandler handler = _createHandler();
  StreamSubscription<LogMessage>? _workerMessages;

  final List<LoggerInstance> _outputs = [];
  late final List<LoggerInstance> _pendingOutputs;
  final List<LogMessage> _logs = [];
  Future<void>? _startFuture;
  Future<void>? _stopFuture;
  final bool _toUTC;
  late final Timer _timer;
  Future<void>? _activeWrite;

  /// Time between periodic writes.
  final Duration flushInterval;

  /// The least urgent severity to include in the output batches.
  LogSeverity severity;

  /// Copies [loggers] in order. Each output instance may appear only once.
  /// The minimum [flushInterval] is 500 milliseconds.
  /// Set [toUTC] to timestamp local and worker entries in UTC.
  Logger(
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

    _pendingOutputs = List.of(loggers);
    final seen = Set<LoggerInstance>.identity();
    for (final output in _pendingOutputs) {
      if (!seen.add(output)) {
        throw ArgumentError(
          'Each output instance may appear only once in loggers.',
        );
      }
    }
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
  /// If an output fails to start, its error is printed and the others continue.
  Future<void> start() {
    if (_stopFuture != null) {
      return Future<void>.error(StateError('Logger shutdown has begun.'));
    }
    // Publish the future before invoking any user-supplied output.
    return _startFuture ??= Future<void>.microtask(_startOutputs);
  }

  Future<void> _startOutputs() async {
    for (final output in _pendingOutputs) {
      try {
        await output.start();
        _outputs.add(output);
      } catch (error, stack) {
        print('${output.runtimeType} failed to start: $error\n$stack');
      }
    }
    _pendingOutputs.clear();

    _timer = Timer.periodic(flushInterval, (_) {
      _activeWrite ??= _flush().whenComplete(() {
        _activeWrite = null;
      });
    });
  }

  /// Stops accepting local entries, drains pending writes and closes the outputs.
  /// Worker records received from this point on are printed at every severity.
  /// Calling this before the first start is a no-op.
  /// If any outputs fail to stop, the returned future reports a [ParallelWaitError].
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
    await _flush();
    await _outputs.map((output) async => output.stop()).wait;
  }

  bool _accepts(LogSeverity level) => level.index <= severity.index;

  @override
  void _log(LogSeverity level, String message, String? component) {
    if (_stopFuture != null) {
      throw StateError('Cannot log after shutdown has begun.');
    }
    if (!_accepts(level)) return;
    _logs.add(LogMessage(_timestamp(_toUTC), level, message, component));
  }

  Future<void> _flush() async {
    if (_logs.isEmpty) return;

    final batch = List<LogMessage>.unmodifiable(_logs);
    _logs.clear();

    final errors = await Future.wait<String?>(
      _outputs.map((output) async {
        try {
          await output.write(batch);
          return null;
        } catch (error, stack) {
          return '${output.runtimeType} failed to write: $error\n$stack';
        }
      }),
    );

    for (final error in errors.whereType<String>()) {
      print(error);
    }
  }
}
