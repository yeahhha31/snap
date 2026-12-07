import 'package:material_ui/material_ui.dart';

import 'l10n/app_localizations.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key, required this.onComplete});

  final VoidCallback onComplete;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  static const _icons = [
    Icons.account_balance_wallet_outlined,
    Icons.bolt_outlined,
    Icons.savings_outlined,
    Icons.trending_up,
  ];
  final _pages = PageController();
  int _current = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _next() {
    if (_current == _icons.length - 1) {
      widget.onComplete();
    } else if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(_current + 1);
    } else {
      _pages.nextPage(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final titles = [
      text.welcomeRules,
      text.welcomeQuick,
      text.welcomeGoals,
      text.welcomeFuture,
    ];
    final descriptions = [
      text.describeRules,
      text.describeQuick,
      text.describeGoals,
      text.describeFuture,
    ];

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 10, 12, 0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(r'$nap', style: theme.textTheme.headlineMedium),
                      Flexible(
                        child: TextButton(
                          onPressed: widget.onComplete,
                          child: Text(text.skip),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _pages,
                    onPageChanged: (page) => setState(() => _current = page),
                    itemCount: titles.length,
                    itemBuilder: (context, index) => SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Card(
                            child: SizedBox(
                              width: double.infinity,
                              height: 168,
                              child: Icon(_icons[index], size: 78),
                            ),
                          ),
                          const SizedBox(height: 32),
                          Text(
                            titles[index],
                            style: theme.textTheme.displaySmall,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            descriptions[index],
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        value: '${_current + 1}/${titles.length}',
                        child: Row(
                          children: List.generate(
                            titles.length,
                            (index) => Container(
                              width: _current == index ? 24 : 8,
                              height: 8,
                              margin: const EdgeInsetsDirectional.only(end: 6),
                              decoration: BoxDecoration(
                                color: _current == index
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.outlineVariant,
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _next,
                        child: Text(
                          _current == titles.length - 1
                              ? text.start
                              : text.next,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
