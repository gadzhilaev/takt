import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:takt_mobile/core/api_client.dart';
import 'package:takt_mobile/features/board/data/board_repository.dart';

class _Client implements ApiClient {
  @override
  final dio = Dio();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('Мои задачи загружают вторую страницу после 200 карточек', () async {
    final client = _Client();
    final pages = <int>[];
    client.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (request, handler) {
        expect(request.queryParameters['mine'], true);
        final page = request.queryParameters['page'] as int;
        pages.add(page);
        handler.resolve(Response<Map<String, dynamic>>(
          requestOptions: request,
          data: {
            'total': 201,
            'page_size': 200,
            'items': List.generate(page == 1 ? 200 : 1, (i) => {
              'id': '$page-$i', 'title': 'Задача', 'status_id': 'todo',
            }),
          },
        ));
      },
    ));
    final tasks = await BoardRepository(client).listMyTasks();
    expect(pages, [1, 2]);
    expect(tasks, hasLength(201));
    expect(tasks.last.id, '2-0');
  });
}
