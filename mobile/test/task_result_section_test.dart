import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:takt_mobile/features/board/presentation/task_result_section.dart';
import 'package:takt_mobile/shared/models/models.dart';

TaskItem task(String version, String? text) => TaskItem.fromJson({
  'id': 't',
  'title': 'Задача',
  'status_id': 'done',
  'closed_at': '2026-03-01T10:00:00Z',
  'updated_at': version,
  'result_text': text,
  'result_attachments': [],
});

void main() {
  testWidgets('В конфликте черновик остаётся до выбора версии', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final versions = <String>[];
    final saved = <String?>[];
    final item = ValueNotifier(task('v1', null));
    addTearDown(item.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ValueListenableBuilder<TaskItem>(
                valueListenable: item,
                builder: (context, current, _) => TaskResultSection(
                  task: current,
                  editable: true,
                  reload: () async => task('v2', 'Ответ коллеги'),
                  save: (text, version) async {
                    versions.add(version);
                    if (version == 'v1') {
                      final request = RequestOptions(path: '/tasks/t');
                      throw DioException(
                        requestOptions: request,
                        response: Response(
                          requestOptions: request,
                          statusCode: 409,
                        ),
                      );
                    }
                    return task('v3', text);
                  },
                  onChanged: (value) {
                    saved.add(value.resultText);
                    item.value = value;
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await tap('Добавить текст');
    await tester.enterText(find.byType(TextField), 'Мой ответ');
    await tester.pumpAndSettle();
    await tap('Сохранить текст');
    expect(find.text('Ответ коллеги'), findsOneWidget);
    expect(find.text('Мой ответ'), findsOneWidget);
    expect(saved, isEmpty);
    await tap('Оставить мой текст');
    expect(versions, ['v1']);
    await tap('Сохранить текст');
    expect(versions, ['v1', 'v2']);
    expect(saved, ['Ответ коллеги', 'Мой ответ']);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
