import 'package:material_ui/material_ui.dart';

import 'l10n/app_localizations.dart';

Future<Map<String, dynamic>?> chooseBusinessAccount(
  BuildContext context,
  Future<Map<String, dynamic>> Function(String path) request, {
  String? currency,
}) async {
  final result = await request('business/accounts');
  if (!context.mounted) return null;
  final accounts = (result['items'] as List).cast<Map<String, dynamic>>();
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (context) {
      final text = AppLocalizations.of(context)!;
      return SimpleDialog(
        title: Text(text.businessAccounts),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, <String, dynamic>{}),
            child: Text(text.businessWithoutAccount),
          ),
          for (final account in accounts.where(
            (row) => currency == null || row['currency'] == currency,
          ))
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, account),
              child: Text("${account['name']} · ${account['currency']}"),
            ),
        ],
      );
    },
  );
}
