import 'package:board_shared/attachment_ui.dart' as shared;

import 'attachments.dart';

class AttachmentEditor extends shared.AttachmentEditor {
  AttachmentEditor({super.key, required super.files, required super.onChanged})
    : super(actions: attachmentStore);
}

class AttachmentList extends shared.AttachmentList {
  AttachmentList({super.key, required super.files, super.onRemove})
    : super(actions: attachmentStore);
}
