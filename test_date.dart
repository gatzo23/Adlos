void main() {
  print(DateTime.now().toUtc().toString());
  print(DateTime.now().toUtc().toIso8601String());
  print(DateTime.now().toUtc().toIso8601String().replaceFirst('T', ' '));
}
