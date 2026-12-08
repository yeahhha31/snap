import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import 'auth_page.dart';
import 'l10n/app_localizations.dart';
import 'membership.dart';
import 'snap_admin_page.dart';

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
      appBar: AppBar(title: Text(text.snapPlus)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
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
          Text(text.plusBenefits, style: theme.textTheme.titleLarge),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.block_outlined),
            title: Text(text.plusNoAds),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.donut_large_outlined),
            title: Text(text.advancedAnalytics),
          ),
          Text(text.plusStorePending),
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
