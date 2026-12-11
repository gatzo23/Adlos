import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart';
import '../../core/crypto/encryption_helper.dart';
import '../../core/services/audio_autoplay_service.dart';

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
  Uint8List? _decryptedBytes;
  bool _isDecrypting = false;
  String? _decryptError;

  static const List<String> _supportedExts = ['.wav', '.mp3', '.ogg', '.m4a', '.aac', '.flac'];

  Source _getSource() {
    if (_decryptedBytes != null && kIsWeb) {
      return BytesSource(_decryptedBytes!);
    }
    if (_decryptedFile != null) {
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

    if (widget.roomKey != null || widget.fileUrl.startsWith('data:')) {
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

  Future<File> _writeTempAudio(Uint8List bytes, String keyHash, {String? fileNameOrUrl}) async {
    final ext = detectAudioExtension(bytes, fileNameOrUrl: fileNameOrUrl);
    final tempDir = await getTemporaryDirectory();
    final outFile = File('${tempDir.path}/decrypted_audio_$keyHash$ext');
    await outFile.writeAsBytes(bytes, flush: true);
    return outFile;
  }

  Future<File?> _findCachedAudio(String keyHash) async {
    final tempDir = await getTemporaryDirectory();
    for (final ext in _supportedExts) {
      final candidate = File('${tempDir.path}/decrypted_audio_$keyHash$ext');
      if (await candidate.exists()) {
        return candidate;
      }
    }
    return null;
  }

  Future<void> _loadAndDecrypt() async {
    setState(() {
      _isDecrypting = true;
      _decryptError = null;
    });

    try {
      // 1. Data URI (e.g., Web or synced inline audio)
      if (widget.fileUrl.startsWith('data:') && widget.fileUrl.contains(',')) {
        Uint8List rawBytes = base64Decode(widget.fileUrl.split(',').last);
        if (!isKnownPlainAudioBytes(rawBytes) && widget.roomKey != null && widget.roomKey!.isNotEmpty) {
          rawBytes = EncryptionHelper.decryptBytes(rawBytes, widget.roomKey!);
        }
        if (kIsWeb) {
          if (mounted) {
            setState(() {
              _decryptedBytes = rawBytes;
              _isDecrypting = false;
            });
            _audioPlayer.setSource(BytesSource(rawBytes)).catchError((_) {});
          }
          return;
        }
        final hash = sha256.convert(utf8.encode(widget.fileUrl)).toString();
        final tempFile = await _writeTempAudio(rawBytes, hash, fileNameOrUrl: widget.fileUrl);
        if (mounted) {
          setState(() {
            _decryptedFile = tempFile;
            _isDecrypting = false;
          });
          _audioPlayer.setSource(DeviceFileSource(tempFile.path)).catchError((_) {});
        }
        return;
      }

      // 2. Local file path
      final cleanPath = widget.fileUrl.startsWith('file://')
          ? widget.fileUrl.replaceFirst('file://', '')
          : widget.fileUrl;
      if (cleanPath.startsWith('/') && !kIsWeb && File(cleanPath).existsSync()) {
        final localFile = File(cleanPath);
        final bytes = await localFile.readAsBytes();
        final isPlain = isKnownPlainAudioBytes(bytes);

        if (isPlain || widget.roomKey == null || widget.roomKey!.isEmpty) {
          final ext = detectAudioExtension(bytes, fileNameOrUrl: cleanPath);
          File playableFile = localFile;
          if (!cleanPath.toLowerCase().endsWith(ext)) {
            final hash = sha256.convert(utf8.encode(cleanPath)).toString();
            playableFile = await _writeTempAudio(bytes, hash, fileNameOrUrl: cleanPath);
          }
          if (mounted) {
            setState(() {
              _decryptedFile = playableFile;
              _isDecrypting = false;
            });
            _audioPlayer.setSource(DeviceFileSource(playableFile.path)).catchError((_) {});
          }
          return;
        } else {
          try {
            final decryptedBytes = EncryptionHelper.decryptBytes(bytes, widget.roomKey!);
            final hash = sha256.convert(utf8.encode(cleanPath)).toString();
            final tempDecrypted = await _writeTempAudio(
              decryptedBytes,
              hash,
              fileNameOrUrl: cleanPath,
            );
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

      // 3. Remote HTTP/HTTPS URL
      final urlBytes = utf8.encode(widget.fileUrl);
      final urlHash = sha256.convert(urlBytes).toString();

      if (!kIsWeb) {
        final cachedFile = await _findCachedAudio(urlHash);
        if (cachedFile != null) {
          if (mounted) {
            setState(() {
              _decryptedFile = cachedFile;
              _isDecrypting = false;
            });
            _audioPlayer.setSource(DeviceFileSource(cachedFile.path)).catchError((_) {});
          }
          return;
        }
      }

      final response = await http.get(Uri.parse(widget.fileUrl));
      if (response.statusCode != 200) {
        throw Exception('Download failed: ${response.statusCode}');
      }

      Uint8List audioBytes = response.bodyBytes;
      if (!isKnownPlainAudioBytes(audioBytes) && widget.roomKey != null && widget.roomKey!.isNotEmpty) {
        audioBytes = EncryptionHelper.decryptBytes(audioBytes, widget.roomKey!);
      }

      if (kIsWeb) {
        if (mounted) {
          setState(() {
            _decryptedBytes = audioBytes;
            _isDecrypting = false;
          });
          _audioPlayer.setSource(BytesSource(audioBytes)).catchError((_) {});
        }
        return;
      }

      final localFile = await _writeTempAudio(
        audioBytes,
        urlHash,
        fileNameOrUrl: widget.fileUrl,
      );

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
