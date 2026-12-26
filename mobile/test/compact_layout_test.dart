import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:takt_mobile/core/theme.dart';
import 'package:takt_mobile/features/onboarding/onboarding_page.dart';
import 'package:takt_mobile/features/shell/takt_bottom_nav.dart';
import 'package:takt_mobile/shared/widgets/app_icon.dart';
import 'package:takt_mobile/shared/widgets/takt_app_bar.dart';

void main() {
  for (final scale in [1.0, 2.4]) {
    for (final size in [const Size(320, 568), const Size(667, 320)]) {
      testWidgets('Навигация и вводные экраны $size × $scale', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        Widget app(Widget child) => MaterialApp(
          theme: buildLightTheme(),
          builder: (context, body) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: body!,
          ),
          home: child,
        );
        await tester.pumpWidget(app(const OnboardingPage()));
        await tester.pumpAndSettle();
        for (var i = 0; i < 2; i++) {
          await tester.tap(find.text('Далее'));
          await tester.pumpAndSettle();
        }
        expect(find.text('Начать'), findsOneWidget);
        expect(find.text('Takt · сейчас'), findsOneWidget);
        expect(find.text('Застрял'), findsOneWidget);
        if (size.width > size.height) {
          final lastAction = tester.getBottomLeft(find.text('Застрял'));
          expect(lastAction.dy, lessThan(tester.getTopLeft(find.text('Начать')).dy));
          expect(lastAction.dx, greaterThan(size.width / 2));
        }
        await tester.pumpWidget(app(Scaffold(
          appBar: const TaktAppBar(title: 'Мои задачи', subtitle: 'Подготовка к новому семестру'),
          bottomNavigationBar: TaktBottomNav(items: [
            for (final label in ['Главная', 'Доска', 'Мои задачи', 'Сводка', 'Профиль'])
              TaktBottomNavItem(label: label, icon: AppIcons.home, selected: false, onTap: () {}),
          ]),
        )));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }
}
