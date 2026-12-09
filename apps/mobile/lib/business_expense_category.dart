import 'package:material_ui/material_ui.dart';

import 'l10n/app_localizations.dart';

const _categories = [
  'development',
  'programmers',
  'development_tools',
  'servers',
  'databases',
  'storage',
  'backups',
  'advertising',
  'promotion',
  'creators',
  'staff',
  'subscriptions',
  'app_store',
  'google_play',
  'legal',
  'accounting',
  'domain',
  'website',
  'equipment',
  'bank_fees',
  'custom',
];

typedef BusinessCategory = ({String? code, String? custom});

String businessCategoryLabel(
  AppLocalizations text,
  String? code,
  String? custom,
) => code == 'custom' && custom != null
    ? custom
    : text.businessCategoryName(code ?? 'uncategorized');

Map<String, dynamic> expenseCategoryPayload(BusinessCategory selected) => {
  'expense_category': selected.code,
  'custom_category': selected.code == 'custom' ? selected.custom?.trim() : null,
};

class BusinessCategoryField extends StatelessWidget {
  const BusinessCategoryField({
    super.key,
    required this.code,
    required this.custom,
    required this.onChanged,
    this.enabled = true,
  });

  final String? code;
  final TextEditingController custom;
  final ValueChanged<String?> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: code ?? '',
          isExpanded: true,
          decoration: InputDecoration(labelText: text.businessCategory),
          items: [
            DropdownMenuItem(
              value: '',
              child: Text(text.businessCategoryName('uncategorized')),
            ),
            for (final item in _categories)
              DropdownMenuItem(
                value: item,
                child: Text(text.businessCategoryName(item)),
              ),
          ],
          onChanged: enabled
              ? (value) => onChanged(value == '' ? null : value)
              : null,
        ),
        if (code == 'custom')
          TextFormField(
            controller: custom,
            enabled: enabled,
            maxLength: 60,
            decoration: InputDecoration(labelText: text.businessCategoryCustom),
            validator: (_) =>
                custom.text.trim().isEmpty ? text.authInvalid : null,
          ),
      ],
    );
  }
}

Future<BusinessCategory?> chooseBusinessCategory(
  BuildContext context,
  BusinessCategory initial,
) => showDialog<BusinessCategory>(
  context: context,
  builder: (context) => _BusinessCategoryDialog(initial: initial),
);

class _BusinessCategoryDialog extends StatefulWidget {
  const _BusinessCategoryDialog({required this.initial});

  final BusinessCategory initial;

  @override
  State<_BusinessCategoryDialog> createState() =>
      _BusinessCategoryDialogState();
}

class _BusinessCategoryDialogState extends State<_BusinessCategoryDialog> {
  final _form = GlobalKey<FormState>();
  late String? _code = widget.initial.code;
  late final _custom = TextEditingController(text: widget.initial.custom);

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    return AlertDialog(
      scrollable: true,
      title: Text(text.businessCategoryEdit),
      content: Form(
        key: _form,
        child: BusinessCategoryField(
          code: _code,
          custom: _custom,
          onChanged: (value) => setState(() => _code = value),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(text.close),
        ),
        FilledButton(
          onPressed: () {
            if (_form.currentState!.validate()) {
              Navigator.pop(context, (
                code: _code,
                custom: _custom.text.trim(),
              ));
            }
          },
          child: Text(text.financeSave),
        ),
      ],
    );
  }
}
