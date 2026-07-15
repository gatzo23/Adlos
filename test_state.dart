import 'package:audioplayers/audioplayers.dart';

void main() {
  final player = AudioPlayer();
  print(player.state == PlayerState.completed);
}
