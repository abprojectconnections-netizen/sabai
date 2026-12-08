import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/errors/api_error.dart';
import '../../core/util/external_links.dart';

/// Opens a commission tax invoice in the browser (print or save as PDF there). [link] asks the server for a
/// short-lived link, so the full tax IDs never pass through the app.
Future<void> openTaxDocument(BuildContext context, Future<Uri> Function() link) async {
  final messenger = ScaffoldMessenger.of(context)..clearSnackBars();
  final opener = context.read<UrlOpener>();
  String? problem;
  try {
    if (!await opener(await link())) problem = 'เปิดเบราว์เซอร์ไม่ได้ ลองอีกครั้ง';
  } on ApiError catch (e) {
    problem = e.code == 'PRINT_NEEDS_SERVER' ? 'โหมดสาธิต: เปิดใบกำกับภาษีได้เมื่อเชื่อมต่อเซิร์ฟเวอร์จริง' : describeApiErrorTh(e);
  } catch (e) {
    problem = describeApiErrorTh(e);
  }
  if (problem != null) messenger.showSnackBar(SnackBar(content: Text(problem, key: const Key('taxDocProblem'))));
}
