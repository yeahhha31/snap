import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_page.dart';
import 'l10n/app_localizations.dart';
import 'membership.dart';
import 'snap_admin_page.dart';
import 'snap_reminders.dart';
import 'theme.dart';

class SnapPlusPage extends StatefulWidget {
  const SnapPlusPage({
    super.key,
    this.access,
    this.reminders,
    this.designPreview = const bool.fromEnvironment('SNAP_PLUS_DESIGN_PREVIEW'),
  });

  final MembershipAccess? access;
  final SnapReminders? reminders;
  final bool designPreview;

  @override
  State<SnapPlusPage> createState() => _SnapPlusPageState();
}

class _SnapPlusPageState extends State<SnapPlusPage> {
  static const _plans = [
    (months: 1, cents: 249, savings: 0),
    (months: 3, cents: 699, savings: 6),
    (months: 6, cents: 1299, savings: 13),
    (months: 12, cents: 1999, savings: 33),
  ];

  bool _web = false;
  int _months = 6;

  @override
  Widget build(BuildContext context) => widget.access == null
      ? _content(context, null)
      : ListenableBuilder(
          listenable: widget.access!,
          builder: (context, _) => _content(context, widget.access),
        );

  Widget _content(BuildContext context, MembershipAccess? controller) {
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dates = DateFormat.yMMMd(locale);
    final state = controller?.current;
    final plus = developerFullAccess || controller?.plus == true;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        actions: const [CloseButton()],
      ),

      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          Center(
            child: Container(
              width: 76,
              height: 76,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Text(
                r'$',
                style: theme.textTheme.displaySmall?.copyWith(
                  color: theme.colorScheme.onPrimary,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            r'$nap Plus',
            textAlign: TextAlign.center,
            style: theme.textTheme.displaySmall,
          ),
          const SizedBox(height: 8),
          Text(
            text.plusTagline,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 20),
          for (final (icon, label) in [
            (Icons.block_outlined, text.plusNoAds),
            (Icons.account_balance_wallet_outlined, text.plusUnlimitedAccounts),
            (Icons.bolt_outlined, text.plusAutomation),
            (Icons.show_chart, text.advancedAnalytics),
            (Icons.watch_outlined, text.plusWidgetsAndWatches),
          ])
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(icon),
              title: Text(label),
              trailing: Icon(
                Icons.check,
                color: snapPositive(theme.brightness),
              ),
            ),
          const SizedBox(height: snapCardGap),
          if (widget.designPreview && !plus)
            _planPreview(context, locale)
          else
            Text(text.plusStorePending, textAlign: TextAlign.center),
          if (!plus)
            TextButton(
              onPressed: () => Navigator.maybePop(context),
              child: Text(text.plusContinueFree),
            ),
          const SizedBox(height: snapCardGap),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text.plusCurrentPlan),
                  Text(
                    plus ? text.snapPlus : text.snapFree,
                    style: theme.textTheme.headlineMedium,
                  ),
                  if (plus) ...[
                    Text(
                      state?.expiresAt == null
                          ? text.plusNoExpiry
                          : text.plusValidUntil(
                              dates.format(state!.expiresAt!.toLocal()),
                            ),
                    ),
                    if (state != null && state.sources.isNotEmpty)
                      Text(state.sources.map(text.plusSource).join(' · ')),
                  ],
                  if (controller?.loading == true)
                    const LinearProgressIndicator(),
                  if (controller?.failed == true)
                    Text(text.plusStatusUnavailable),
                ],
              ),
            ),
          ),
          if (controller != null) ...[
            const SizedBox(height: 16),
            if (controller.account == null)
              FilledButton(
                onPressed: () async {
                  await Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => AuthPage(client: controller.auth),
                    ),
                  );
                  await controller.refresh();
                },
                child: Text(text.cloudAccount),
              )
            else
              TextButton(
                onPressed: controller.loading ? null : controller.refresh,
                child: Text(text.plusRefresh),
              ),
            if (state?.owner == true)
              ListTile(
                leading: const Icon(Icons.admin_panel_settings_outlined),
                title: Text(text.snapAdmin),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => SnapAdminPage(
                      access: controller,
                      reminders: widget.reminders,
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _planPreview(BuildContext context, String locale) {
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final prices = NumberFormat.currency(
      locale: locale,
      name: 'USD',
      symbol: r'$',
    );
    final plans = _plans.where((plan) => _web || plan.months != 12);
    final selected = plans.firstWhere((plan) => plan.months == _months);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(text.plusInApp)),
              ButtonSegment(value: true, label: Text(text.plusOnWeb)),
            ],
            selected: {_web},
            onSelectionChanged: (value) => setState(() {
              _web = value.single;
              if (!_web && _months == 12) _months = 6;
            }),
          ),
        ),
        const SizedBox(height: snapCardGap / 2),
        for (final plan in plans)
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(
                color: plan.months == _months
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.outlineVariant,
                width: plan.months == _months ? 2 : 1,
              ),
            ),
            child: ListTile(
              minTileHeight: 66,
              selected: plan.months == _months,
              leading: Icon(
                plan.months == _months
                    ? Icons.check_circle_outline
                    : Icons.radio_button_unchecked,
              ),
              title: Text(text.plusMonths(plan.months)),
              subtitle: plan.savings == 0
                  ? null
                  : Text(
                      text.plusSavings(plan.savings),
                      style: TextStyle(color: snapPositive(theme.brightness)),
                    ),
              trailing: Text(
                prices.format(plan.cents / 100),
                style: theme.textTheme.titleLarge,
              ),
              onTap: () => setState(() => _months = plan.months),
            ),
          ),
        const SizedBox(height: snapCardGap),
        FilledButton(
          onPressed: null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              children: [
                Text(text.plusSevenDays),
                Text(
                  text.plusThenPrice(
                    prices.format(selected.cents / 100),
                    text.plusMonths(selected.months),
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: snapCardGap),
        Text(text.plusAutoRenew, textAlign: TextAlign.center),
        const SizedBox(height: snapCardGap / 2),
        Text(text.plusPricingPreview, textAlign: TextAlign.center),
        TextButton(onPressed: null, child: Text(text.plusRestore)),
      ],
    );
  }
}
