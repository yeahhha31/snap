import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snap_mobile/local_ledger.dart';
import 'package:snap_mobile/membership.dart';
import 'package:snap_mobile/offline_journal.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('ad policy respects Free, consent, placement, targeting and format', () {
    final policy = AdvertisingPolicy.fromJson({
      'enabled': true,
      'native': true,
      'interstitial': true,
      'rewarded': true,
      'history_every': 12,
      'minimum_interval_minutes': 7,
      'placements': ['history', 'home', 'quickEntry'],
      'platforms': ['ios'],
      'countries': ['BY'],
      'min_build': 3,
      'max_build': 8,
    });
    final now = DateTime.utc(2028, 1, 1);
    bool eligible({
      AdFormat format = AdFormat.native,
      AdLocation where = AdLocation.history,
      bool plus = false,
      bool consented = true,
      bool action = false,
      bool reward = false,
      int position = 12,
      DateTime? last,
      String platform = 'ios',
      String country = 'BY',
      int? build = 4,
    }) => policy.permits(
      format: format,
      location: where,
      now: now,
      plus: plus,
      consented: consented,
      historyPosition: position,
      completedAction: action,
      optedInToReward: reward,
      lastInterstitial: last,
      platform: platform,
      country: country,
      buildNumber: build,
    );
    expect(eligible(), isTrue);
    expect(eligible(plus: true), isFalse);
    expect(eligible(consented: false), isFalse);
    expect(eligible(where: AdLocation.quickEntry), isFalse);
    expect(eligible(position: 11), isFalse);
    expect(eligible(platform: 'android'), isFalse);
    expect(eligible(country: 'PL'), isFalse);
    expect(eligible(build: 9), isFalse);
    expect(eligible(build: null), isFalse);
    expect(eligible(format: AdFormat.interstitial), isFalse);
    expect(
      eligible(
        format: AdFormat.interstitial,
        action: true,
        last: now.subtract(const Duration(minutes: 6, seconds: 59)),
      ),
      isFalse,
    );
    expect(
      eligible(
        format: AdFormat.interstitial,
        action: true,
        last: now.subtract(const Duration(minutes: 7)),
      ),
      isTrue,
    );
    expect(eligible(format: AdFormat.rewarded), isFalse);
    expect(eligible(format: AdFormat.rewarded, reward: true), isTrue);
  });

  test(
    'Free prevents expanding over-limit data and preserves existing operations',
    () async {
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('snap-tier-');
      addTearDown(() => dir.delete(recursive: true));
      final journal = OfflineJournal.open(
        '${dir.path}/test.db',
        await AesGcm.with256bits().newSecretKey(),
        factory: databaseFactoryFfi,
      );
      addTearDown(journal.close);
      var plus = false;
      final ledger = LocalLedger(() async => journal, enforceFreeTier: true)
        ..bindPlusAccess(() => plus);
      Map<String, dynamic> account(
        String id, {
        String currency = 'EUR',
        bool goal = false,
      }) => {
        'id': id,
        'name': id,
        'currency': currency,
        'opening_minor': 1000,
        if (goal) 'goal_target_minor': 2000,
      };
      await ledger.createAccount(account('cash'));
      await ledger.createAccount(account('goal', goal: true));
      await expectLater(
        ledger.createAccount(account('card')),
        throwsA(LedgerInvalid.freeTier),
      );
      await expectLater(
        ledger.createAccount(account('goal2', goal: true)),
        throwsA(LedgerInvalid.freeTier),
      );

      plus = true;
      await ledger.createAccount(account('card', currency: 'USD'));
      plus = false;
      await ledger.updateAccount('card', {'name': 'Existing account'});
      await ledger.record({
        'client_id': 'expense-1',
        'kind': 'expense',
        'account_id': 'card',
        'amount_minor': 20,
        'occurred_at': '2028-01-01T00:00:00Z',
      });
      final existing = (await ledger.read())!;
      expect(
        existing.accounts.singleWhere(
          (a) => a['id'] == 'card',
        )['balance_minor'],
        980,
      );
      expect(existing.operations, hasLength(1));
      expect(existing.accounts, hasLength(3));
    },
  );
}
