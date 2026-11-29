import 'dart:async';

import 'package:isolate_batch_logger/isolate_batch_logger.dart';
import 'package:test/test.dart';

class _FirstBatchOutput implements LoggerInstance {
  final firstBatch = Completer<List<LogMessage>>();

  @override
  Future<void> start() async {}

  @override
  Future<void> write(List<LogMessage> logs) async {
    if (!firstBatch.isCompleted) firstBatch.complete(logs);
  }

  @override
  Future<void> stop() async {}
}

void main() {
  test('rejects flush intervals below 500 ms at construction', () {
    for (final interval in const [
      Duration(milliseconds: -1),
      Duration.zero,
      Duration(microseconds: 499999),
    ]) {
      expect(() => Logger([], LogSeverity.info, interval), throwsArgumentError);
    }
  });

  test(
    'each logger schedules periodic writes at its constructor interval',
    () async {
      final defaultOutput = _FirstBatchOutput();
      final customOutput = _FirstBatchOutput();
      final defaultLogger = Logger([defaultOutput]);
      const customPeriod = Duration(milliseconds: 500);
      final customLogger = Logger(
        [customOutput],
        LogSeverity.info,
        customPeriod,
      );
      final periods = <Duration>[];

      await runZoned(
        () async {
          await defaultLogger.start();
          await customLogger.start();
          try {
            defaultLogger.info('default');
            customLogger.info('custom');
            final batches = await Future.wait([
              defaultOutput.firstBatch.future,
              customOutput.firstBatch.future,
            ]).timeout(const Duration(seconds: 5));
            expect(batches.map((batch) => batch.single.message), [
              'default',
              'custom',
            ]);
            expect(periods, [const Duration(seconds: 1), customPeriod]);
          } finally {
            await Future.wait([defaultLogger.stop(), customLogger.stop()]);
          }
        },
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (self, parent, zone, duration, callback) {
            periods.add(duration);
            return parent.createPeriodicTimer(zone, duration, callback);
          },
        ),
      );
    },
  );
}
