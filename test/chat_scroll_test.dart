import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:milos/ai_chat_page.dart';

void main() {
  testWidgets('streaming phases stay inside the anchored chat scroll region', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    var thinking = 'Short summary';
    var answer = '';
    late StateSetter rebuild;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: StatefulBuilder(
                  builder: (context, setState) {
                    rebuild = setState;
                    return buildChatMessageScrollView(
                      controller: controller,
                      messages: const [],
                      sending: true,
                      thinking: thinking,
                      answer: answer,
                      arabic: false,
                      empty: const SizedBox.shrink(),
                    );
                  },
                ),
              ),
              const TextField(),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    final list = find.byType(ListView);
    expect(list, findsOneWidget);
    expect(
      find.descendant(of: list, matching: find.text('Short summary')),
      findsOneWidget,
    );
    final inputTop = tester.getTopLeft(find.byType(TextField)).dy;

    rebuild(() {
      thinking = 'Short summary';
      answer = 'Final response';
    });
    await tester.pump();
    expect(
      find.descendant(of: list, matching: find.text('Final response')),
      findsOneWidget,
    );
    expect(tester.getTopLeft(find.byType(TextField)).dy, inputTop);
  });
}
