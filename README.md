# isolate_batch_logger

Collect logs from a native Dart application and its worker isolates in one place. The logger writes batches to one or more outputs. The built-in file output supports hourly or daily rotation and optional gzip compression.

## Getting started

Use Dart 3.14.1 or later in the 3.x series. Add the package with `dart pub add isolate_batch_logger`.

```dart
import 'package:isolate_batch_logger/isolate_batch_logger.dart';

Future<void> main() async {
  final logger = Logger([
    FileLogger('logs/app.log', rotation: LogRotation.hourly, compress: true),
  ]);
  await logger.start();
  try {
    logger.info('Service started', 'main');
  } finally {
    await logger.stop();
  }
}
```

The default severity is `LogSeverity.info`, and batches flush once per second. You can change `logger.severity` while running. Set the flush interval (at least 500 ms) and UTC timestamp preference when constructing the logger. Await `stop()` to flush the final batch and finish any pending compression.

## Workers and outputs

Pass `logger.handler` to a worker isolate and call its `debug`, `info`, `warning`, or `error` methods there. The worker captures each entry's timestamp. Once shutdown begins, newly received worker entries go to `print()`. Run `dart run example/isolate_batch_logger_example.dart` from the repository to see the handler with `Isolate.run`.

Use one `FileLogger` per active file path. Rotation happens on the first write in a new UTC period. For hourly rotation, a file such as `app.log` produces archives such as `app.log.2026-11-29T14Z.gz` when compression is enabled. Daily rotation and uncompressed archives are the defaults.

To add another output, implement `LoggerInstance` and supply it to `Logger`. Its `write` method receives a batch of `LogMessage` objects.

## Development

Run `dart test` to execute the suite and `dart doc` to generate the API reference.
Use `dart test --coverage=coverage` to collect VM coverage locally.

## License

BSD-3-Clause. The full license is included in the package's `LICENSE` file.
