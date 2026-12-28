import '../models/task_model.dart';

/// Abstraktes Interface für das Aufgaben- und Kalender-Repository im Domain-Layer.
abstract class ITaskRepository {
  /// Lädt alle gespeicherten Aufgaben/Termine
  Future<List<TaskModel>> getScheduledTasks();

  /// Speichert oder aktualisiert eine Aufgabe
  Future<void> saveTask(TaskModel task);

  /// Löscht eine Aufgabe anhand ihrer ID
  Future<void> deleteTask(String taskId);

  /// Speichert eine eingehende Aufgabe aus einem Chat lokal
  Future<void> saveIncomingTaskForCalendar(
    Map<String, dynamic> taskMap,
    String recordId,
    String senderName, {
    String? fileUrl,
    String? roomKey,
    String? roomId,
    String? photoBase64,
  });
}
