// SPDX-License-Identifier: GPL-3.0-only
// The feedback form, given the app's store of conversations, sends a reply code and keeps it, so
// that an answer can come back to the app without an e-mail address.
import 'dart:convert';
import 'dart:io';

import 'package:c47rpn/src/app_info.dart';
import 'package:calc_shell/calc_shell.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the feedback page sends a replyToken and keeps it', (tester) async {
    HttpOverrides.global = null;
    final dir = Directory.systemTemp.createTempSync('c47_feedback');
    addTearDown(() => dir.deleteSync(recursive: true));
    final replies = feedbackRepliesIn(dir.path);
    final reports = <Map>[];
    final server = (await tester.runAsync(() => HttpServer.bind(InternetAddress.loopbackIPv4, 0)))!;
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      reports.add(jsonDecode(await utf8.decoder.bind(req).join()) as Map);
      req.response.statusCode = 201;
      await req.response.close();
    });
    final app = AppInfo(
      id: c47App.id,
      name: c47App.name,
      version: c47App.version,
      feedbackUrl: 'http://127.0.0.1:${server.port}/api/feedback',
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showFeedback(context, app: app, calculator: 'C47', state: () => {}, replies: replies),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'The DRG key reads XEQ.');
    await tester.pump();
    await tester.ensureVisible(find.text('Send'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send'));
    for (var i = 0; i < 50 && replies.load().isEmpty; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(reports, hasLength(1));
    final token = reports.single['replyToken'];
    expect(token, isA<String>());
    expect((token as String).length, greaterThanOrEqualTo(32));
    expect(replies.load().single.token, token);
    expect(replies.file.path, '${dir.path}/feedback_replies.json');
  });
}
