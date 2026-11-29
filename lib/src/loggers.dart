import 'dart:io';

import 'log_message.dart';
import 'logger_instance.dart';

/// UTC calendar period used to rotate an active log file.
enum LogRotation {
  /// Start a new file on the first write in a later UTC hour.
  hourly,

  /// Start a new file on the first write in a later UTC day.
  daily,
}

/// Appends each batch to [path] and rotates on UTC calendar boundaries.
/// Use one writer per active path. Gzip applies only to rotated files.
/// [stop] waits for queued compression. A gzip failure is printed and the
/// uncompressed archive is kept.
class FileLogger implements LoggerInstance {
  /// Path of the active file. Relative paths are resolved at construction.
  final String path;

  /// UTC calendar period used to group batches by write time.
  final LogRotation rotation;

  /// Whether to gzip rotated files.
  final bool compress;
  final File _file;
  DateTime? _period;
  Future<void>? _started;
  Future<void>? _stopped;
  Future<void> _writes = Future.value();
  Future<void> _compression = Future.value();

  /// Creates an output with daily rotation and plain archives by default.
  FileLogger(
    this.path, {
    this.rotation = LogRotation.daily,
    this.compress = false,
  }) : _file = File(path).absolute;

  /// Creates the parent directory and reads the active file's modification time
  /// to recover its rotation period on restart.
  @override
  Future<void> start() {
    if (_stopped != null) {
      return Future.error(StateError('FileLogger is stopped.'));
    }
    return _started ??= _initialize();
  }

  Future<void> _initialize() async {
    await _file.parent.create(recursive: true);
    final modified = await _lastModifiedIfNonempty();
    if (modified != null) _period = _periodOf(modified);
  }

  Future<DateTime?> _lastModifiedIfNonempty() async {
    final stat = await _file.stat();
    if (stat.type == FileSystemEntityType.notFound) return null;
    if (stat.type != FileSystemEntityType.file) {
      throw FileSystemException('Expected a regular log file', _file.path);
    }
    return stat.size == 0 ? null : stat.modified;
  }

  DateTime _periodOf(DateTime time) {
    final utc = time.toUtc();
    final hour = rotation == LogRotation.hourly ? utc.hour : 0;
    return DateTime.utc(utc.year, utc.month, utc.day, hour);
  }

  /// Appends a UTF-8 line for each entry and closes the file after the batch.
  /// Concurrent calls are processed in order. File errors reach the caller.
  @override
  Future<void> write(List<LogMessage> logs) {
    final started = _started;
    if (started == null || _stopped != null) {
      return Future.error(StateError('FileLogger must be running to write.'));
    }
    if (logs.isEmpty) return Future.value();
    final text = StringBuffer();
    for (final record in logs) {
      text.writeln(record);
    }
    final write = _writes.then((_) async {
      await started;
      await _append(text.toString());
    });
    // Return the error to this caller and allow later appends to proceed.
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }

  Future<void> _append(String text) async {
    final current = _periodOf(DateTime.timestamp());
    final previous = _period;
    if (previous == null) {
      _period = current;
    } else if (current.isAfter(previous)) {
      await _rotate(previous);
      _period = current;
    }
    await _file.writeAsString(text, mode: FileMode.append);
  }

  Future<void> _rotate(DateTime previous) async {
    if (await _lastModifiedIfNonempty() == null) return;

    final iso = previous.toIso8601String();
    final label = rotation == LogRotation.hourly
        ? '${iso.split(':').first}Z'
        : iso.split('T').first;
    final base = '${_file.path}.$label';
    var name = base;
    var suffix = 0;
    while (await _exists(name) ||
        await _exists('$name.gz') ||
        await _exists('$name.gz.tmp')) {
      suffix++;
      name = '$base.$suffix';
    }
    final archive = await _file.rename(name);
    if (compress) {
      _compression = _compression.then((_) async {
        try {
          await _gzipArchive(archive);
        } catch (error, stack) {
          print(
            'FileLogger failed to finish gzip archive ${archive.path}: $error\n$stack',
          );
        }
      });
    }
  }

  static Future<bool> _exists(String path) async =>
      await FileSystemEntity.type(path, followLinks: false) !=
      FileSystemEntityType.notFound;

  static Future<void> _gzipArchive(File archive) async {
    final destination = '${archive.path}.gz';
    final temp = File('$destination.tmp');
    await temp.create(exclusive: true);
    try {
      final output = await temp.open(mode: FileMode.writeOnly);
      try {
        await for (final chunk in archive.openRead().transform(gzip.encoder)) {
          await output.writeFrom(chunk);
        }
      } finally {
        await output.close();
      }
      if (await _exists(destination)) {
        throw FileSystemException('Gzip archive already exists', destination);
      }
      await temp.rename(destination);
    } catch (_) {
      await temp.delete();
      rethrow;
    }
    await archive.delete();
  }

  /// Waits for accepted writes and pending gzip work to finish.
  /// Calling this before the first start is a no-op.
  @override
  Future<void> stop() {
    final started = _started;
    if (started == null) return Future.value();
    return _stopped ??= _drain(started);
  }

  Future<void> _drain(Future<void> started) async {
    await started;
    await _writes;
    await _compression;
  }
}
