import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:isolate_batch_logger/isolate_batch_logger.dart';
import 'package:test/test.dart';

final _old = DateTime.utc(2020, 6, 1, 23, 45);

LogMessage _record(String message) =>
    LogMessage(_old, LogSeverity.info, message, 'test');

enum _GzipOutcome { success, writeFailure, existingDestination }

// Gate only the temporary gzip output. All other operations use the real disk.
class _GatedTempFile implements File {
  final File file;
  final Future<void> Function() beforeOpen;

  _GatedTempFile(this.file, this.beforeOpen);

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async {
    await beforeOpen();
    return file.open(mode: mode);
  }

  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) =>
      file.create(recursive: recursive, exclusive: exclusive);
  @override
  Future<File> rename(String newPath) => file.rename(newPath);
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      file.delete(recursive: recursive);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory dir;
  late File active;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('logg_er_test_');
    active = File('${dir.path}/app.log');
  });
  tearDown(() => dir.delete(recursive: true));

  test('rejects a directory as the active file at startup', () async {
    await Directory(active.path).create();
    await expectLater(
      FileLogger(active.path).start(),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('a stop before startup is harmless and a stopped file output cannot restart', () async {
    final output = FileLogger(active.path);
    await output.stop();
    await expectLater(output.write([_record('early')]), throwsStateError);
    await output.start();
    await output.write([_record('accepted')]);
    await output.stop();
    await expectLater(output.start(), throwsStateError);
    expect(await active.readAsLines(), [_record('accepted').toString()]);
  });

  test(
    'Logger flushes formatted UTF-8 records to a nested path on stop',
    () async {
      final nested = File('${dir.path}/logs/service/app.log');
      final output = FileLogger(nested.path);
      final logger = Logger(
        [output],
        LogSeverity.info,
        const Duration(hours: 1),
        true,
      );
      await logger.start();
      expect(await nested.parent.exists(), isTrue);
      expect(await nested.exists(), isFalse);
      logger.info('café', 'worker');
      logger.error('second', 'worker');
      await logger.stop();
      expect(await nested.readAsLines(), [
        endsWith('Z:LogSeverity.info:worker:café'),
        endsWith('Z:LogSeverity.error:worker:second'),
      ]);
      expect(output.rotation, LogRotation.daily);
      expect(output.compress, isFalse);
    },
  );

  test(
    'reopens the path for each batch and preserves overlapping call order',
    () async {
      final output = FileLogger(active.path);
      await output.start();
      await output.write([]);
      expect(await active.exists(), isFalse);
      final a = _record('first'), b = _record('second'), c = _record('third');
      await output.write([a]);
      final moved = await active.rename('${active.path}.moved');
      final first = output.write([b]);
      final second = output.write([c]);
      await output.stop();
      await Future.wait([first, second]);
      expect(await moved.readAsString(), '$a\n');
      expect(await active.readAsString(), '$b\n$c\n');
      await expectLater(output.write([a]), throwsStateError);
    },
  );

  for (final rotation in LogRotation.values) {
    test(
      'rotates a nonempty file at the next write (${rotation.name})',
      () async {
        await active.writeAsString('previous period\n');
        await active.setLastModified(_old);
        final output = FileLogger(active.path, rotation: rotation);
        await output.start();
        await output.write([]);
        expect(await active.readAsString(), 'previous period\n');

        final label = rotation == LogRotation.hourly
            ? '2020-06-01T23Z'
            : '2020-06-01';
        final archive = File('${active.path}.$label');
        final record = _record('late record');
        await output.write([record]);
        await output.write([record]);
        await output.stop();
        expect(await archive.readAsString(), 'previous period\n');
        expect(await active.readAsString(), '$record\n$record\n');
        expect(await dir.list().length, 2);
      },
    );
  }

  test('restarts on an empty stale file without archiving it', () async {
    await active.create();
    await active.setLastModified(_old);
    final output = FileLogger(active.path, compress: true);
    await output.start();
    await output.write([_record('first')]);
    await output.stop();
    expect(await dir.list().length, 1);
    expect(await active.readAsLines(), ['${_record('first')}']);
  });

  test('preserves occupied plain, gzip and temporary archive names', () async {
    await active.writeAsString('original');
    await active.setLastModified(_old);
    final base = '${active.path}.2020-06-01';
    final occupied = [File(base), File('$base.1.gz'), File('$base.2.gz.tmp')];
    for (final file in occupied) {
      await file.writeAsString('existing');
    }
    final output = FileLogger(active.path, compress: true);
    await output.start();
    await output.write([_record('next')]);
    await output.stop();
    expect(
      utf8.decode(gzip.decode(await File('$base.3.gz').readAsBytes())),
      'original',
    );
    for (final file in occupied) {
      expect(await file.readAsString(), 'existing');
    }
    expect(await dir.list().length, 5);
  });

  for (final outcome in _GzipOutcome.values) {
    test(
      'drains pending gzip and preserves archive data (${outcome.name})',
      () async {
        final archive = File('${active.path}.2020-06-01');
        final bytes = List.generate(140000, (i) => i % 251);
        await active.writeAsBytes(bytes);
        await active.setLastModified(_old);
        final entered = Completer<void>(), release = Completer<void>();
        final prints = <String>[];
        final outer = Zone.current;
        await runZoned(
          () => IOOverrides.runZoned(
            () async {
              final output = FileLogger(active.path, compress: true);
              await output.start();
              final record = _record('next');
              const timeout = Duration(seconds: 5);
              try {
                await output.write([record]).timeout(timeout);
                await entered.future.timeout(timeout);
                await output.write([record]).timeout(timeout);
                expect(await active.readAsString(), '$record\n$record\n');
                var closed = false;
                final stopping = output.stop().then((_) => closed = true);
                await Future<void>.delayed(Duration.zero);
                expect(closed, isFalse);
                release.complete();
                await stopping;
              } finally {
                if (!release.isCompleted) release.complete();
                await output.stop();
              }
            },
            createFile: (path) {
              final file = outer.run(() => File(path));
              if (path != '${archive.path}.gz.tmp') return file;
              return _GatedTempFile(file, () async {
                entered.complete();
                await release.future;
                if (outcome == _GzipOutcome.writeFailure) {
                  throw FileSystemException('injected gzip failure', path);
                }
                if (outcome == _GzipOutcome.existingDestination) {
                  await File('${archive.path}.gz')
                      .writeAsString('existing archive');
                }
              });
            },
          ),
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => prints.add(line),
          ),
        );

        final compressed = File('${archive.path}.gz');
        expect(await File('${compressed.path}.tmp').exists(), isFalse);
        switch (outcome) {
          case _GzipOutcome.success:
            expect(gzip.decode(await compressed.readAsBytes()), bytes);
            expect(await archive.exists(), isFalse);
            expect(prints, isEmpty);
          case _GzipOutcome.writeFailure:
            expect(await archive.readAsBytes(), bytes);
            expect(await compressed.exists(), isFalse);
            expect(prints.single, contains('injected gzip failure'));
          case _GzipOutcome.existingDestination:
            expect(await archive.readAsBytes(), bytes);
            expect(await compressed.readAsString(), 'existing archive');
            expect(prints.single, contains('Gzip archive already exists'));
        }
      },
    );
  }

  test(
    'a failed append reaches the caller and the next batch can succeed',
    () async {
      final output = FileLogger(active.path);
      await output.start();
      final blocker = await Directory(active.path).create();
      await expectLater(
        output.write([_record('first')]),
        throwsA(isA<FileSystemException>()),
      );
      await blocker.delete();
      final next = _record('second');
      await output.write([next]);
      await output.stop();
      expect(await active.readAsString(), '$next\n');
    },
  );
}
