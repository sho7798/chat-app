import 'dart:typed_data';

class ChatMessage {
  final String from;
  final String text;
  final Uint8List? imageBytes;
  final DateTime time;

  ChatMessage({
    required this.from,
    required this.text,
    this.imageBytes,
    required this.time,
  });

  bool get isImage => imageBytes != null;
}
