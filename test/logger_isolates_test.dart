import 'dart:async';
import 'dart:isolate';

import 'package:isolate_batch_logger/isolate_batch_logger.dart';
import 'package:test/test.dart';

class _Output implements LoggerInstance {
  final Future<void>? opening;
  final written = Completer<List<LogMessage>>();
  final records = <LogMessage>[];

  _Output({this.opening});

  @override
  Future<void> start() async => await opening;

  @override
  Future<void> write(List<LogMessage> logs) async {
    records.addAll(logs);
    if (!written.isCompleted) written.complete(logs);
  }

  @override
  Future<void> stop() async {}
}

Future<DateTime> _sendFromWorker(LoggerHandler handler) => Isolate.run(() {
  handler.debug('details', 'worker');
  handler.warning('retry', 'worker');
  return DateTime.timestamp();
});

Future<void> _sendDebug(LoggerHandler handler) =>
    Isolate.run(() => handler.debug('after stop', 'worker'));

void main() {
  test(
    'flushes filtered worker records with their original metadata',
    () async {
      final output = _Output();
      final logger = Logger(
        [output],
        LogSeverity.warning,
        const Duration(milliseconds: 500),
        true,
      );
      final sent = await _sendFromWorker(logger.handler);
      await logger.stop(); // Before the first start this is a no-op.
      await logger.start();
      try {
        final record = (await output.written.future).single;
        expect(record.message, 'retry');
        expect(record.componentName, 'worker');
        expect(record.severity, LogSeverity.warning);
        expect(record.dateTime.isUtc, isTrue);
        expect(record.dateTime.isAfter(sent), isFalse);
        expect(
          record.toString(),
          '${record.dateTime}:LogSeverity.warning:worker:retry',
        );
      } finally {
        await logger.stop();
      }
    },
  );

  test(
    'prints undelivered and late records as soon as shutdown begins',
    () async {
      final release = Completer<void>();
      final output = _Output(opening: release.future);
      final logger = Logger([output], LogSeverity.error);
      final lines = <String>[];
      final duringStop = Completer<void>();
      final afterStop = Completer<void>();

      await runZoned(
        () async {
          final handler = logger.handler;
          logger.start();
          logger.error('already buffered');
          handler.info('pending', 'worker');
          final stopped = logger.stop();
          try {
            await duringStop.future.timeout(const Duration(seconds: 5));
          } finally {
            release.complete();
            await stopped;
          }
          await _sendDebug(handler);
          await afterStop.future.timeout(const Duration(seconds: 5));
        },
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) {
            lines.add(line);
            if (line.endsWith(':pending')) duringStop.complete();
            if (line.endsWith(':after stop')) afterStop.complete();
          },
        ),
      );

      expect(output.records.map((r) => r.message), ['already buffered']);
      expect(lines, [
        endsWith(':LogSeverity.info:worker:pending'),
        endsWith(':LogSeverity.debug:worker:after stop'),
      ]);
    },
  );

  test('a handler first requested after shutdown prints too', () async {
    final logger = Logger([], LogSeverity.error);
    await logger.start();
    await logger.stop();
    final printed = Completer<String>();
    await runZoned(
      () async {
        await _sendDebug(logger.handler);
        expect(
          await printed.future.timeout(const Duration(seconds: 5)),
          endsWith(':LogSeverity.debug:worker:after stop'),
        );
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) {
          printed.complete(line);
        },
      ),
    );
  });
}
