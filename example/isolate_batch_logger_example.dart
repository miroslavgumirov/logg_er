import 'dart:isolate';

import 'package:isolate_batch_logger/isolate_batch_logger.dart';

Future<void> runWorker(LoggerHandler handler) => Isolate.run(() {
  handler.info('Finished background work', 'worker');
});

Future<void> main() async {
  final logger = Logger([
    FileLogger('logs/app.log', rotation: LogRotation.hourly, compress: true),
  ]);
  await logger.start();
  try {
    logger.info('Service started', 'main');
    await runWorker(logger.handler);
  } finally {
    await logger.stop();
  }
}
