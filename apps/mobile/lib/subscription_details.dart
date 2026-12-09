class SubscriptionDetails {
  const SubscriptionDetails({
    this.service,
    this.trialEnds,
    this.managementLink,
    this.prices = const [],
  });

  factory SubscriptionDetails.fromJson(Map<String, dynamic> row) =>
      SubscriptionDetails(
        service: row['service'] as String?,
        trialEnds: DateTime.tryParse(row['trial_ends'] as String? ?? ''),
        managementLink: row['management_link'] as String?,
        prices: (row['prices'] as List? ?? const [])
            .cast<Map<String, dynamic>>()
            .map(SubscriptionPrice.fromJson)
            .toList(),
      );

  final String? service;
  final DateTime? trialEnds;
  final String? managementLink;
  final List<SubscriptionPrice> prices;

  Map<String, dynamic> toJson() => {
    'service': service,
    'trial_ends': trialEnds?.toIso8601String(),
    'management_link': managementLink,
    'prices': prices.map((price) => price.toJson()).toList(),
  };

  SubscriptionDetails withPrices(List<SubscriptionPrice> entries) =>
      SubscriptionDetails(
        service: service,
        trialEnds: trialEnds,
        managementLink: managementLink,
        prices: entries,
      );

  static bool validLink(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }
}

class SubscriptionPrice {
  const SubscriptionPrice(this.from, this.amountMinor, this.currency);

  factory SubscriptionPrice.fromJson(Map<String, dynamic> row) =>
      SubscriptionPrice(
        DateTime.parse(row['from'] as String),
        row['amount_minor'] as int,
        row['currency'] as String,
      );

  final DateTime from;
  final int amountMinor;
  final String currency;

  Map<String, dynamic> toJson() => {
    'from': from.toIso8601String(),
    'amount_minor': amountMinor,
    'currency': currency,
  };
}
