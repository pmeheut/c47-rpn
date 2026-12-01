// SPDX-License-Identifier: GPL-3.0-only
import 'dart:io';

import 'package:calc_shell/calc_shell.dart';

/// C47 RPN as the About page and the feedback form show it. Release builds pass
/// `--dart-define=APP_VERSION=x.y.z` (and BUILD). Site and feedback server: the family's;
/// the app's own page on the site comes later.
const c47App = AppInfo(
  id: 'c47rpn',
  name: 'C47 RPN',
  version: String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0-dev'),
  build: String.fromEnvironment('BUILD'),
  models: 'C47 · R47',
  aboutLines: [
    'An independent app for the C47 and R47 calculator firmware. It runs the unchanged C47 '
        'engine, free software from the C47 team (gitlab.com/rpncalculators/c43), under the GPL v3; '
        'the app is GPL v3 too, and its source is public.',
    'Contact: wp34s@icloud.com',
  ],
  trademarks: 'C47 and R47 are the names of the C47 team\'s firmware. This app is not made, endorsed '
      'or supported by the C47 team or by SwissMicros. SwissMicros and DM42 are trademarks of their owners.',
);

/// The feedback conversations kept in the app's data folder, so that answers reach the app.
FeedbackReplies feedbackRepliesIn(String dataDir) => FeedbackReplies(File('$dataDir/feedback_replies.json'));
