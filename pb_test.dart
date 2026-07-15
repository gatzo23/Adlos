import 'package:pocketbase/pocketbase.dart';

void main() async {
  final pb = PocketBase('http://127.0.0.1:8090'); // Adjust URL if needed, I'll use default localhost
  try {
    await pb.admins.authWithPassword('kai@example.com', 'password'); // Might not know credentials, but I can fetch as admin? No.
  } catch(e) {}
  
  try {
    final collection = await pb.collections.getOne('messages');
    print(collection.schema);
  } catch (e) {
    print("Error fetching schema: $e");
  }
}
