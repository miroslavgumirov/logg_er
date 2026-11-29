import 'dart:async';

import 'package:isolate_batch_logger/isolate_batch_logger.dart';
import 'package:test/test.dart';

class _Output implements LoggerInstance {
  final events = <String>[];
  final records = <LogMessage>[];
  final Future<void> Function()? onStart;
  final Future<void> Function()? onWrite;
  final Future<void> Function()? onStop;

  _Output({this.onStart, this.onWrite, this.onStop});

  @override
  Future<void> start() async {
    events.add('start');
    await onStart?.call();
  }

  @override
  Future<void> write(List<LogMessage> batch) async {
    events.add('write');
    await onWrite?.call();
    records.addAll(batch);
  }

  @override
  Future<void> stop() async {
    events.add('stop');
    await onStop?.call();
  }
}

class _EqualOutput extends _Output {
  @override
  bool operator ==(Object other) => other is _EqualOutput;

  @override
  int get hashCode => 0;
}

void main() {
  test('one slow output lets other outputs write the same batch', () async {
    final release = Completer<void>();
    final otherWriting = Completer<void>();
    final slow = _Output(onWrite: () => release.future);
    final other = _Output(onWrite: () async => otherWriting.complete());
    final logger = Logger([slow, other]);
    await logger.start();
    logger.info('shared batch');
    final stopping = logger.stop();
    try {
      await otherWriting.future.timeout(const Duration(seconds: 5));
      expect(slow.events, ['start', 'write']);
    } finally {
      release.complete();
      await stopping;
    }
    expect(slow.records.single, same(other.records.single));
    expect(slow.records.single.message, 'shared batch');
  });

  test(
    'reports failed outputs and delivers the batch to healthy outputs',
    () async {
      final failedStart = _Output(
        onStart: () async => throw StateError('opening'),
      );
      final failedWrite = _Output(
        onWrite: () async => throw StateError('writing'),
      );
      final healthy = _Output();
      final messages = <String>[];
      final logger = Logger([failedStart, failedWrite, healthy]);

      await runZoned(
        () async {
          await logger.start();
          logger.info('kept');
          await logger.stop();
        },
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => messages.add(line),
        ),
      );

      expect(failedStart.events, ['start']);
      expect(failedWrite.events, ['start', 'write', 'stop']);
      expect(healthy.records.single.message, 'kept');
      expect(messages, [
        contains('failed to start: Bad state: opening'),
        contains('failed to write: Bad state: writing'),
      ]);
    },
  );

  test(
    'snapshots outputs before startup and keeps them through stop',
    () async {
      final outputs = <LoggerInstance>[];
      final first = _Output(onStart: () async => outputs.clear());
      final second = _Output();
      final extra = _Output();
      outputs.addAll([first, second]);
      final logger = Logger(outputs);
      outputs.add(extra);

      await logger.start();
      logger.info('record');
      await logger.stop();

      for (final output in [first, second]) {
        expect(output.events, ['start', 'write', 'stop']);
        expect(output.records.single.message, 'record');
      }
      expect(extra.events, isEmpty);
    },
  );

  test('rejects the same output instance twice at construction', () {
    final output = _Output();
    expect(() => Logger([output, _Output(), output]), throwsArgumentError);
  });

  test('accepts distinct output instances that compare equal', () async {
    final first = _EqualOutput();
    final second = _EqualOutput();
    final logger = Logger([first, second]);
    await logger.start();
    logger.info('record');
    await logger.stop();
    for (final output in [first, second]) {
      expect(output.events, ['start', 'write', 'stop']);
      expect(output.records.single.message, 'record');
    }
  });

  test('concurrent starts share startup and shutdown waits for it', () async {
    final opening = Completer<void>();
    final release = Completer<void>();
    final output = _Output(
      onStart: () {
        opening.complete();
        return release.future;
      },
    );
    final logger = Logger([output]);
    final started = logger.start();
    expect(logger.start(), same(started));
    await opening.future;
    logger.info('accepted');
    final stopped = logger.stop();
    expect(() => logger.info('too late'), throwsStateError);
    expect(logger.stop(), same(stopped));
    await expectLater(logger.start(), throwsStateError);
    expect(output.events, ['start']);
    release.complete();
    await stopped;
    expect(output.events, ['start', 'write', 'stop']);
    expect(output.records.single.message, 'accepted');
  });

  test('a second stop cannot close an output during the final write', () async {
    final writing = Completer<void>();
    final release = Completer<void>();
    final output = _Output(
      onWrite: () {
        writing.complete();
        return release.future;
      },
    );
    final logger = Logger([output]);
    await logger.start();
    logger.info('final batch');
    final stopped = logger.stop();
    await writing.future;
    expect(logger.stop(), same(stopped));
    expect(() => logger.error('during drain'), throwsStateError);
    expect(output.events, ['start', 'write']);
    release.complete();
    await stopped;
    await logger.stop();
    expect(output.events, ['start', 'write', 'stop']);
    expect(output.records.single.message, 'final batch');
    expect(() => logger.info('after close'), throwsStateError);
  });

  for (final utc in [false, true]) {
    test(
      'preserves queued entries in the configured time zone (UTC: $utc)',
      () async {
        final output = _Output();
        final logger = utc
            ? Logger(
                [output],
                LogSeverity.info,
                const Duration(seconds: 1),
                true,
              )
            : Logger([output]);
        logger.info('before startup', 'component');
        await logger.stop();
        await logger.start();
        logger.warning('after startup');
        logger.debug('filtered');
        await logger.stop();
        expect(output.records.map((r) => r.message), [
          'before startup',
          'after startup',
        ]);
        expect(output.records.map((r) => r.dateTime.isUtc), [utc, utc]);
        expect(output.records.first.componentName, 'component');
      },
    );
  }

  test('repeated stops report the same close failure and close once', () async {
    final output = _Output(onStop: () async => throw StateError('close'));
    final logger = Logger([output]);
    await logger.start();
    final stopped = logger.stop();
    await expectLater(stopped, throwsA(isA<ParallelWaitError>()));
    expect(logger.stop(), same(stopped));
    await expectLater(logger.stop(), throwsA(isA<ParallelWaitError>()));
    expect(output.events, ['start', 'stop']);
  });
}
