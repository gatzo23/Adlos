import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart';
import '../../core/crypto/encryption_helper.dart';

// --- AUDIO BUBBLE ---
class AudioBubble extends StatefulWidget {
  final String fileUrl;
  final String? roomKey;
  const AudioBubble({super.key, required this.fileUrl, this.roomKey});

  @override
  State<AudioBubble> createState() => _AudioBubbleState();
}

class _AudioBubbleState extends State<AudioBubble> {
  late AudioPlayer _audioPlayer;
  bool _isPlaying = false;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  
  File? _decryptedFile;
  bool _isDecrypting = false;
  String? _decryptError;

  Source _getSource() {
    if (widget.roomKey != null && _decryptedFile != null) {
      return DeviceFileSource(_decryptedFile!.path);
    }
    if (widget.fileUrl.startsWith('http://') || widget.fileUrl.startsWith('https://')) {
      return UrlSource(widget.fileUrl);
    } else {
      return DeviceFileSource(widget.fileUrl);
    }
  }

  @override
  void initState() {
    super.initState();
    _audioPlayer = AudioPlayer();
    
    if (widget.roomKey != null) {
      _loadAndDecrypt();
    } else {
      _audioPlayer.setSource(_getSource()).catchError((_) {});
    }

    _audioPlayer.onPlayerStateChanged.listen((state) {
      if (mounted) {
        setState(() {
          _isPlaying = state == PlayerState.playing;
        });
      }
    });

    _audioPlayer.onDurationChanged.listen((newDuration) {
      if (mounted) setState(() => _duration = newDuration);
    });

    _audioPlayer.onPositionChanged.listen((newPosition) {
      if (mounted) setState(() => _position = newPosition);
    });

    _audioPlayer.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() {
          _isPlaying = false;
          _position = Duration.zero;
        });
      }
    });
  }

  Future<void> _loadAndDecrypt() async {
    if (widget.roomKey == null) return;
    setState(() {
      _isDecrypting = true;
      _decryptError = null;
    });

    try {
      String cleanPath = widget.fileUrl.startsWith('file://') ? widget.fileUrl.replaceFirst('file://', '') : widget.fileUrl;
      if (!kIsWeb && cleanPath.startsWith('/') && File(cleanPath).existsSync()) {
        final localFile = File(cleanPath);
        final bytes = await localFile.readAsBytes();
        // Check if WAV header (RIFF)
        final isPlainWav = (bytes.length >= 4 && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46);
        if (isPlainWav || widget.roomKey == null) {
          if (mounted) {
            setState(() {
              _decryptedFile = localFile;
              _isDecrypting = false;
            });
            _audioPlayer.setSource(DeviceFileSource(localFile.path)).catchError((_) {});
          }
          return;
        } else {
          try {
            final decryptedBytes = EncryptionHelper.decryptBytes(bytes, widget.roomKey!);
            final tempDir = await getTemporaryDirectory();
            final tempDecrypted = File('${tempDir.path}/decrypted_audio_${DateTime.now().millisecondsSinceEpoch}.wav');
            await tempDecrypted.writeAsBytes(decryptedBytes);
            if (mounted) {
              setState(() {
                _decryptedFile = tempDecrypted;
                _isDecrypting = false;
              });
              _audioPlayer.setSource(DeviceFileSource(tempDecrypted.path)).catchError((_) {});
            }
            return;
          } catch (_) {
            if (mounted) {
              setState(() {
                _decryptedFile = localFile;
                _isDecrypting = false;
              });
              _audioPlayer.setSource(DeviceFileSource(localFile.path)).catchError((_) {});
            }
            return;
          }
        }
      }

      final urlBytes = utf8.encode(widget.fileUrl);
      final urlHash = sha256.convert(urlBytes).toString();
      final tempDir = await getTemporaryDirectory();
      final localFile = File('${tempDir.path}/decrypted_audio_$urlHash.wav');

      if (await localFile.exists()) {
        if (mounted) {
          setState(() {
            _decryptedFile = localFile;
            _isDecrypting = false;
          });
          _audioPlayer.setSource(DeviceFileSource(localFile.path)).catchError((_) {});
        }
        return;
      }

      final response = await http.get(Uri.parse(widget.fileUrl));
      if (response.statusCode != 200) {
        throw Exception('Download failed: ${response.statusCode}');
      }

      final decryptedBytes = EncryptionHelper.decryptBytes(response.bodyBytes, widget.roomKey!);
      await localFile.writeAsBytes(decryptedBytes);

      if (mounted) {
        setState(() {
          _decryptedFile = localFile;
          _isDecrypting = false;
        });
        _audioPlayer.setSource(DeviceFileSource(localFile.path)).catchError((_) {});
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _decryptError = e.toString();
          _isDecrypting = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _audioPlayer.dispose();
    super.dispose();
  }

  void _playPause() async {
    if (_isDecrypting) return;
    if (_isPlaying) {
      await _audioPlayer.pause();
    } else {
      if (_position == Duration.zero || (_duration != Duration.zero && _position >= _duration)) {
        await _audioPlayer.play(_getSource());
      } else {
        await _audioPlayer.resume();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget playIcon = _isDecrypting
        ? const SizedBox(
            width: 36,
            height: 36,
            child: Padding(
              padding: EdgeInsets.all(8.0),
              child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF00E5FF)),
            ),
          )
        : IconButton(
            icon: Icon(_isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled, size: 36),
            color: _decryptError != null ? Colors.redAccent : const Color(0xFF00E5FF),
            onPressed: _playPause,
          );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        playIcon,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 150,
              child: Slider(
                min: 0.0,
                max: _duration.inMilliseconds > 0 ? _duration.inMilliseconds.toDouble() : 1.0,
                value: _duration.inMilliseconds > 0 
                    ? _position.inMilliseconds.toDouble().clamp(0.0, _duration.inMilliseconds.toDouble())
                    : 0.0,
                onChanged: (value) async {
                  if (_duration.inMilliseconds > 0) {
                    await _audioPlayer.seek(Duration(milliseconds: value.toInt()));
                  }
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 8.0),
              child: Text(
                "${_position.inMinutes}:${(_position.inSeconds % 60).toString().padLeft(2, '0')} / ${_duration.inMinutes}:${(_duration.inSeconds % 60).toString().padLeft(2, '0')}",
                style: const TextStyle(fontSize: 10, color: Colors.white70),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

