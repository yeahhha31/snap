import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_page.dart';
import 'l10n/app_localizations.dart';
import 'membership.dart';
import 'snap_admin_page.dart';
import 'theme.dart';

class SnapPlusPage extends StatelessWidget {
  const SnapPlusPage({super.key, this.access});

  final MembershipAccess? access;

  @override
  Widget build(BuildContext context) => access == null
      ? _content(context, null)
      : ListenableBuilder(
          listenable: access!,
          builder: (context, _) => _content(context, access),
        );

  Widget _content(BuildContext context, MembershipAccess? controller) {
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final dates = DateFormat.yMMMd(locale);
    final state = controller?.current;
    final plus = controller?.plus == true;
    return Scaffold(
      appBar: AppBar(leading: const CloseButton()),

      body: ListView(
        padding: const EdgeInsets.all(20),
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
            (Icons.show_chart, text.advancedAnalytics),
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
          const SizedBox(height: 12),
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
                      state!.expiresAt == null
                          ? text.plusNoExpiry
                          : text.plusValidUntil(
                              dates.format(state.expiresAt!.toLocal()),
                            ),
                    ),
                    if (state.sources.isNotEmpty)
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
          const SizedBox(height: 16),
          Text(text.plusStorePending, textAlign: TextAlign.center),
          TextButton(
            onPressed: () => Navigator.maybePop(context),
            child: Text(text.close),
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
                    builder: (_) => SnapAdminPage(access: controller),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
