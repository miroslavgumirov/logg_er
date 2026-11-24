abstract class LoggerInstance{
  Future<void> write();
}

class FileLogger implements LoggerInstance{
  @override
  Future<void> write(){
    throw Exception();
  }
}