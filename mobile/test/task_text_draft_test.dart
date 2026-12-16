import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:takt_mobile/features/board/data/task_text_draft.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('Изоляция по аккаунту, проекту, задаче и режиму создания', () async {
    final store = TaskTextDraft('u', 'p');
    const a = TaskDraftData(title: 'A', description: '', requestId: 'id');
    const b = TaskDraftData(
      title: 'B',
      description: 'текст',
      requestId: 'id',
      statusId: 's',
      priority: 'high',
      assignees: ['one', 'two'],
      fileCount: 2,
    );
    await Future.wait([store.save(a), store.save(b)]);
    expect((await store.read())?.toJson(), b.toJson());
    expect(await TaskTextDraft('v', 'p').read(), isNull);
    expect(await TaskTextDraft('u', 'q').read(), isNull);
    expect(await TaskTextDraft('u', 'p', taskId: 'a').read(), isNull);
    await store.save(null);
    expect(await store.read(), isNull);
  });
  test(
    'Срок сохраняет часовой пояс, версия отделена от соседней карточки',
    () async {
      final store = TaskTextDraft('u', 'p', taskId: '1');
      final d = TaskDraftData(
        title: '',
        description: 'x',
        requestId: 'id',
        version: 'v2',
        dueAt: DateTime.parse('2026-12-17T10:00:00+03:00'),
      );
      await store.save(d);
      expect((await store.read())?.toJson(), d.toJson());
      expect(await TaskTextDraft('u', 'p', taskId: '2').read(), isNull);
    },
  );
  test('Старый текстовый черновик читается без потери ключа', () {
    final d = TaskDraftData.fromJson({
      'title': 'A',
      'description': '',
      'requestId': 'old',
    });
    expect(d.requestId, 'old');
    expect(d.assignees, isEmpty);
  });
}
