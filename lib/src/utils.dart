import './logg_er_base.dart' show LogMessage;

String formatLog(LogMessage message) {
  return '${message.dateTime}:${message.severity}:${message.componentName}:${message.message}';
}
