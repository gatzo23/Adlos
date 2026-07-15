import 'package:pocketbase/pocketbase.dart';

void main() async {
  final pb = PocketBase('https://pbase.zuhause-pc.de');
  await pb.admins.authWithPassword('kai.eichinger@gmail.com', 'K8e1#2024');
  
  final rooms = await pb.collection('rooms').getList(perPage: 1);
  if (rooms.items.isEmpty) return;
  
  final room = rooms.items.first;
  print('Room ID: ${room.id}');
  
  final messages = await pb.collection('messages').getList(
    filter: 'room="${room.id}"',
    sort: '-created',
    perPage: 1
  );
  
  if (messages.items.isNotEmpty) {
    print('Latest message created at: ${messages.items.first.created}');
    
    // Try to filter with a date from 1 hour ago
    final oneHourAgo = DateTime.now().toUtc().subtract(Duration(hours: 1)).toIso8601String().replaceFirst('T', ' ');
    print('Testing filter with: created > "$oneHourAgo"');
    
    final unread = await pb.collection('messages').getList(
      filter: 'room="${room.id}" && created > "$oneHourAgo"',
      perPage: 1
    );
    print('Found unread count: ${unread.totalItems}');
  }
}
