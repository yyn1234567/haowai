import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

Future<String> writeAttachment(Stream<List<int>> source, File target) async {
  late Digest digest;
  final hash = sha256.startChunkedConversion(
    ChunkedConversionSink<Digest>.withCallback(
      (values) => digest = values.single,
    ),
  );
  final output = target.openWrite();
  try {
    await output.addStream(
      source.map((bytes) {
        hash.add(bytes);
        return bytes;
      }),
    );
  } finally {
    await output.close();
  }
  hash.close();
  return digest.toString();
}

const maxAttachments = 5;
const maxAttachmentBytes = 25 * 1024 * 1024;
final _fileId = RegExp(r'^[0-9a-f]{64}$');

bool isAttachmentId(String id) => _fileId.hasMatch(id);

class Attachment {
  const Attachment({required this.id, required this.name, required this.size});
  final String id;
  final String name;
  final int size;
  factory Attachment.fromJson(Map<String, dynamic> json) {
    final file = Attachment(
      id: json['id'] as String,
      name: json['name'] as String,
      size: json['size'] as int,
    );
    if (!isAttachmentId(file.id) ||
        file.name.trim().isEmpty ||
        RegExp(r'[\\/\x00-\x1f]').hasMatch(file.name) ||
        file.size <= 0 ||
        file.size > maxAttachmentBytes) {
      throw const FormatException('附件信息无效');
    }
    return file;
  }

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'size': size};
  @override
  bool operator ==(Object other) =>
      other is Attachment &&
      id == other.id &&
      name == other.name &&
      size == other.size;
  @override
  int get hashCode => Object.hash(id, name, size);
}

abstract interface class AttachmentActions {
  void draft(Object owner, Iterable<Attachment>? files);
  Future<bool> cached(Attachment item);
  Future<List<Attachment>> pick(int remaining);
  Future<File> download(Attachment item, void Function(double) progress);
  Future<void> open(Attachment item, File file, {required bool save});
  String? errorMessage(Object error);
}
