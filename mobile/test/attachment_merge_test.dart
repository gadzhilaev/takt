import 'package:flutter_test/flutter_test.dart';
import 'package:takt_mobile/features/board/data/attachment_merge.dart';
import 'package:takt_mobile/shared/models/models.dart';

void main() {
  test('Файл не меняет версию формы и не перезаписывает правки коллеги', () {
    const base = TaskItem(
      id: 'a',
      title: 'A',
      position: 0,
      priority: 'medium',
      statusId: 's',
      updatedAt: 'v1',
    );
    final response = base.copyWith(
      title: 'B',
      updatedAt: 'v2',
      attachments: [
        TaskAttachment.fromJson({'id': 'file'}),
      ],
    );
    final form = mergeAttachments(base, response);
    expect(form.attachments.single.id, 'file');
    expect(form.title, 'A');
    expect(editFields(form, form.copyWith(description: 'new')), {
      'expected_updated_at': 'v1',
      'description': 'new',
    });
  });
}
