"""Run against the isolated snap-plus-check Compose project with the RFC test seed."""

import base64
import hashlib
import hmac
import json
import runpy
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from uuid import uuid4

api = sys.argv[1]
project = sys.argv[3]
if (project, api) not in {
    ("snap-plus-check", "http://127.0.0.1:18081"),
    ("snap-plus-check-targeting", "http://127.0.0.1:18082"),
    ("snap-plus-check-owners", "http://127.0.0.1:18083"),
    ("snap-plus-check-payouts", "http://127.0.0.1:18084"),
    ("snap-plus-check-expenses", "http://127.0.0.1:18085"),
    ("snap-plus-check-schedule", "http://127.0.0.1:18086"),
    ("snap-plus-check-reminders", "http://127.0.0.1:18087"),
    ("snap-plus-check-attachments", "http://127.0.0.1:18088"),
    ("snap-plus-check-accounts", "http://127.0.0.1:18089"),
    ("snap-plus-check-payout-accounts", "http://127.0.0.1:18090"),
    ("snap-plus-check-transfer-fees", "http://127.0.0.1:18091"),
    ("snap-plus-check-fx", "http://127.0.0.1:18092"),
    ("snap-plus-check-reserves", "http://127.0.0.1:18093"),
    ("snap-plus-check-tax", "http://127.0.0.1:18094"),
}:
    raise SystemExit(
        "Use an isolated Snap Plus test project on its assigned loopback port."
    )

fixtures = runpy.run_path(str(Path(__file__).with_name("auth_smoke.py")))
users_api = f"{api}/api/v1/auth"
admin_api = f"{api}/api/v1/admin"
membership_api = f"{api}/api/v1/membership"


def call(url, token=None, *, status=200, method=None, body=None, admin=None):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    if admin:
        headers["X-Snap-Admin-Token"] = admin
    data = None if body is None else json.dumps(body).encode()
    try:
        with urlopen(Request(url, data, headers, method=method), timeout=5) as response:
            result = response.status
            text = response.read()
    except HTTPError as error:
        result = error.code
        text = error.read()
    expected = status if isinstance(status, tuple) else (status,)
    assert result in expected, (url, status, result)
    return json.loads(text) if text else None


def container(*command):
    subprocess.run(
        ["docker", "compose", "-p", project, "exec", "-T", "api", *command],
        check=True,
        stdout=subprocess.DEVNULL,
    )


def current_code() -> str:
    seed = base64.b32decode("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ")
    counter = int(time.time()) // 30
    digest = hmac.new(seed, counter.to_bytes(8, "big"), hashlib.sha1).digest()
    start = digest[-1] & 15
    value = int.from_bytes(digest[start : start + 4], "big") & 0x7FFFFFFF
    return f"{value % 1_000_000:06d}"


owner_email = fixtures["user"]["email"]
target_email = fixtures["email"]
who = call(
    users_api + "/login",
    body={
        "email": owner_email,
        "password": fixtures["new_password"],
    },
)["access_token"]
target = fixtures["other"]
target_id = call(users_api + "/me", target)["id"]
initial = call(membership_api, target)
assert initial["tier"] == "free"
assert initial["ads"]["history_every"] == 12
assert initial["ads"]["minimum_interval_minutes"] == 7
call(admin_api + "/ads", target, status=403)
call(admin_api + "/ads", who, status=403)

container("/opt/snap-venv/bin/python", "-m", "app.owner", fixtures["user"]["id"])
owner = call(membership_api, who)
assert owner["owner"] and owner["tier"] == "plus" and owner["expires_at"] is None
assert owner["ads"]["enabled"] is False
code = current_code()
call(admin_api + "/confirm", target, body={"code": code}, status=403)
admin = call(admin_api + "/confirm", who, body={"code": code})["token"]
call(admin_api + "/confirm", who, body={"code": code}, status=403)
call(admin_api + "/ads", target, admin=admin, status=403)
subject = call(admin_api + "/find-user", who, admin=admin, body={"email": target_email})
assert subject["id"] == target_id and not subject["gifts"]

now = datetime.now(UTC)
window = {
    "since": (now - timedelta(hours=1)).isoformat(),
    "until": (now + timedelta(hours=1)).isoformat(),
}
call(admin_api + "/overview", who, body=window, status=403)
call(admin_api + "/overview", target, admin=admin, body=window, status=403)
call(
    admin_api + "/overview",
    who,
    admin=admin,
    body={"since": window["until"], "until": window["since"]},
    status=422,
)
before_overview = call(admin_api + "/overview", who, admin=admin, body=window)
assert before_overview["users"] >= 2 and before_overview["registrations"] >= 2
assert before_overview["plus"] + before_overview["free"] == before_overview["users"]
assert before_overview["plus"] >= 1  # includes the Owner

if project == "snap-plus-check-accounts":
    accounts_path = admin_api + "/business/accounts"
    call(accounts_path, who, status=403)
    call(accounts_path, target, admin=admin, status=403)
    assert call(accounts_path, who, admin=admin) == {"items": []}
    ledger_window = {"since": "2026-01-01", "through": "2026-12-31"}
    ledger_path = admin_api + "/business/overview"
    overview_before = call(ledger_path, who, admin=admin, body=ledger_window)
    account = {
        "id": str(uuid4()),
        "name": "Business cash",
        "kind": "cash",
        "currency": "JPY",
        "opening_minor": -123,
    }

    def send_account(_):
        return call(accounts_path, who, admin=admin, body=account, status=(200, 201))

    with ThreadPoolExecutor(max_workers=2) as pool:
        assert list(pool.map(send_account, range(2))) == [account, account]
    call(accounts_path, target, admin=admin, body=account, status=403)
    call(
        accounts_path,
        who,
        admin=admin,
        body={**account, "opening_minor": 0},
        status=409,
    )
    for field, value in [("opening_minor", 1.5), ("name", "  "), ("kind", "other")]:
        call(
            accounts_path, who, admin=admin, body={**account, field: value}, status=422
        )
    reserve = {
        **account,
        "id": str(uuid4()),
        "name": "Tax reserve",
        "kind": "reserve",
        "currency": "EUR",
        "opening_minor": 5001,
    }
    assert call(accounts_path, who, admin=admin, body=reserve, status=201) == reserve
    assert call(accounts_path, who, admin=admin) == {
        "items": [
            {
                **account,
                "balance_minor": "-123",
                "reserved_minor": "0",
                "available_minor": "-123",
            },
            {
                **reserve,
                "balance_minor": "5001",
                "reserved_minor": "0",
                "available_minor": "5001",
            },
        ]
    }
    transfers = accounts_path + "/transfers"
    exchange = {
        "id": str(uuid4()),
        "source_id": reserve["id"],
        "destination_id": account["id"],
        "amount_minor": 1001,
        "received_minor": 800,
    }
    call(transfers, target, admin=admin, body=exchange, status=403)
    call(
        transfers,
        who,
        admin=admin,
        body={**exchange, "source_id": str(uuid4())},
        status=404,
    )
    call(
        transfers,
        who,
        admin=admin,
        body={**exchange, "destination_id": reserve["id"]},
        status=422,
    )
    assert call(transfers, who, admin=admin, body=exchange, status=201) == exchange
    assert call(transfers, who, admin=admin, body=exchange) == exchange
    call(
        transfers,
        who,
        admin=admin,
        body={**exchange, "received_minor": 801},
        status=409,
    )

    def spend_concurrently(_):
        return call(
            transfers,
            who,
            admin=admin,
            status=(201, 409),
            body={
                **exchange,
                "id": str(uuid4()),
                "amount_minor": 3000,
                "received_minor": 100,
            },
        )

    with ThreadPoolExecutor(max_workers=2) as pool:
        results = list(pool.map(spend_concurrently, range(2)))
    assert sum("id" in result for result in results) == 1
    assert (
        sum(
            result.get("detail") == "Insufficient business account balance"
            for result in results
        )
        == 1
    )
    euro_bank = {
        **reserve,
        "id": str(uuid4()),
        "name": "Euro bank",
        "kind": "bank",
        "opening_minor": 0,
    }
    assert (
        call(accounts_path, who, admin=admin, body=euro_bank, status=201) == euro_bank
    )
    same_currency = {
        **exchange,
        "id": str(uuid4()),
        "destination_id": euro_bank["id"],
        "amount_minor": 1000,
        "received_minor": 1000,
    }
    call(
        transfers,
        who,
        admin=admin,
        body={**same_currency, "received_minor": 999},
        status=422,
    )
    assert (
        call(transfers, who, admin=admin, body=same_currency, status=201)
        == same_currency
    )
    assert call(transfers, who, admin=admin, body=exchange) == exchange
    accounts = call(accounts_path, who, admin=admin)["items"]
    assert {row["id"]: row["balance_minor"] for row in accounts} == {
        account["id"]: "777",
        reserve["id"]: "0",
        euro_bank["id"]: "1000",
    }
    overview_after = call(ledger_path, who, admin=admin, body=ledger_window)
    assert overview_after.pop("fx_differences") == [
        {
            "currency": "JPY",
            "gain_minor": "0",
            "loss_minor": "0",
            "net_minor": "0",
            "unvalued": 2,
        }
    ]
    assert overview_after == overview_before

    entries_path = admin_api + "/business/entries"
    income = {
        "id": str(uuid4()),
        "kind": "revenue",
        "currency": "EUR",
        "amount_minor": 1250,
        "booked_on": "2026-02-01",
        "description": "Linked sale",
        "account_id": reserve["id"],
    }
    call(entries_path, target, admin=admin, body=income, status=403)
    call(
        entries_path,
        who,
        admin=admin,
        body={**income, "account_id": str(uuid4())},
        status=404,
    )
    call(entries_path, who, admin=admin, body={**income, "currency": "JPY"}, status=422)

    def send_linked_income(_):
        return call(entries_path, who, admin=admin, body=income, status=201)

    with ThreadPoolExecutor(max_workers=2) as pool:
        assert list(pool.map(send_linked_income, range(2))) == [income, income]
    call(
        entries_path,
        who,
        admin=admin,
        body={**income, "account_id": euro_bank["id"]},
        status=409,
    )
    expense = {**income, "id": str(uuid4()), "kind": "expense", "amount_minor": 300}
    tax = {**income, "id": str(uuid4()), "kind": "tax", "amount_minor": 150}
    for entry in (expense, tax):
        assert call(entries_path, who, admin=admin, body=entry, status=201) == entry
    linked_overview = call(ledger_path, who, admin=admin, body=ledger_window)
    assert (
        next(item for item in linked_overview["items"] if item["id"] == expense["id"])[
            "account_name"
        ]
        == reserve["name"]
    )
    assert {
        row["currency"]: (row["revenue"], row["expenses"], row["taxes"])
        for row in linked_overview["totals"]
    } == {"EUR": ("1250", "300", "150")}
    assert {
        row["id"]: row["balance_minor"]
        for row in call(accounts_path, who, admin=admin)["items"]
    } == {account["id"]: "777", reserve["id"]: "800", euro_bank["id"]: "1000"}

    funded_transfer = {
        **same_currency,
        "id": str(uuid4()),
        "amount_minor": 800,
        "received_minor": 800,
    }
    assert (
        call(transfers, who, admin=admin, body=funded_transfer, status=201)
        == funded_transfer
    )
    for entry in (expense, tax, income):
        path = f"{entries_path}/{entry['id']}"
        call(path, who, admin=admin, method="DELETE", status=204)
        call(path, who, admin=admin, method="DELETE", status=204)
    assert {
        row["id"]: row["balance_minor"]
        for row in call(accounts_path, who, admin=admin)["items"]
    } == {account["id"]: "777", reserve["id"]: "-800", euro_bank["id"]: "1800"}
    overview_after = call(ledger_path, who, admin=admin, body=ledger_window)
    assert overview_after.pop("fx_differences") == [
        {
            "currency": "JPY",
            "gain_minor": "0",
            "loss_minor": "0",
            "net_minor": "0",
            "unvalued": 2,
        }
    ]
    assert overview_after == overview_before

gift = {
    "id": str(uuid4()),
    "user_id": target_id,
    "starts_at": (now - timedelta(minutes=1)).isoformat(),
    "ends_at": (now + timedelta(days=7)).isoformat(),
    "reason": "Synthetic gift",
}
first = call(admin_api + "/gifts", who, admin=admin, body=gift, status=201)
assert call(admin_api + "/gifts", who, admin=admin, body=gift, status=201) == first
active = call(membership_api, target)
assert active["tier"] == "plus" and active["sources"] == ["gift"]
assert all(
    not active["ads"][name]
    for name in ("enabled", "native", "interstitial", "rewarded")
)

after_overview = call(admin_api + "/overview", who, admin=admin, body=window)
assert after_overview["plus"] == before_overview["plus"] + 1
assert after_overview["free"] == before_overview["free"] - 1
assert after_overview["gifts"] == before_overview["gifts"] + 1

business_api = admin_api + "/business"
today = now.date().isoformat()
business_window = {"since": today, "through": today}
call(business_api + "/overview", who, body=business_window, status=403)
call(business_api + "/overview", target, admin=admin, body=business_window, status=403)
before_business = call(
    business_api + "/overview", who, admin=admin, body=business_window
)
business_rows = [
    dict(
        id=str(uuid4()),
        kind=kind,
        currency=currency,
        amount_minor=amount,
        booked_on=today,
        description="Synthetic project entry",
    )
    for kind, currency, amount in [
        ("revenue", "USD", 12501),
        ("expense", "USD", 5001),
        ("tax", "USD", 123),
        ("expense", "EUR", 700),
    ]
]
for row in business_rows:
    assert (
        call(business_api + "/entries", who, admin=admin, body=row, status=201) == row
    )
    assert (
        call(business_api + "/entries", who, admin=admin, body=row, status=201) == row
    )
    call(
        business_api + "/entries",
        who,
        admin=admin,
        body={**row, "amount_minor": 1},
        status=409,
    )


def business_total(snapshot, currency, key):
    return next(
        (int(row[key]) for row in snapshot["totals"] if row["currency"] == currency),
        0,
    )


business = call(business_api + "/overview", who, admin=admin, body=business_window)
for currency, key, delta in [
    ("USD", "revenue", 12501),
    ("USD", "expenses", 5001),
    ("USD", "taxes", 123),
    ("USD", "profit", 7377),
    ("EUR", "profit", -700),
]:
    assert business_total(business, currency, key) == (
        business_total(before_business, currency, key) + delta
    )
project_expense = next(row for row in business_rows if row["kind"] == "expense")
category_path = f"{business_api}/entries/{project_expense['id']}/category"
call(
    category_path,
    target,
    admin=admin,
    method="PUT",
    body={"expense_category": "servers"},
    status=403,
)
call(
    category_path,
    who,
    admin=admin,
    method="PUT",
    body={"expense_category": "custom"},
    status=422,
)
call(
    business_api + "/entries",
    who,
    admin=admin,
    body={**business_rows[0], "expense_category": "servers"},
    status=422,
)
change = {"expense_category": "custom", "custom_category": "  Test hosting  "}
expected_change = {**project_expense, **change, "custom_category": "Test hosting"}
assert (
    call(category_path, who, admin=admin, method="PUT", body=change) == expected_change
)
assert (
    call(category_path, who, admin=admin, method="PUT", body=change) == expected_change
)
assert (
    call(business_api + "/entries", who, admin=admin, body=project_expense, status=201)
    == expected_change
)
filtered = call(
    business_api + "/overview",
    who,
    admin=admin,
    body={
        **business_window,
        "expense_category": "custom",
        "custom_category": "Test hosting",
        "expense_currency": "USD",
    },
)
assert filtered["items"] == [expected_change]
assert filtered["totals"] == business["totals"]
assert {
    "currency": "USD",
    "category": "custom",
    "custom_category": "Test hosting",
    "amount_minor": "5001",
    "count": 1,
} in filtered["expense_categories"]
assert {
    "currency": "USD",
    "category": "tax",
    "amount_minor": "123",
    "count": 1,
} in filtered["expense_categories"]
delete_path = f"{business_api}/entries/{project_expense['id']}"


def check_expense_attachments():
    attachments = delete_path + "/attachments"
    attachment_id = str(uuid4())
    attachment_path = f"{attachments}/{attachment_id}"
    document = {"filename": "Чек.pdf", "data": base64.b64encode(b"%PDF-1.7\n").decode()}
    call(attachments, who, status=403)
    call(attachments, target, admin=admin, status=403)
    assert call(attachments, who, admin=admin) == {"items": []}
    revenue_path = (
        f"{business_api}/entries/{business_rows[0]['id']}/attachments/{attachment_id}"
    )
    call(revenue_path, who, admin=admin, method="PUT", body=document, status=404)
    other_expense = next(row for row in business_rows if row["currency"] == "EUR")
    other_path = (
        f"{business_api}/entries/{other_expense['id']}/attachments/{attachment_id}"
    )
    saved = call(
        attachment_path, who, admin=admin, method="PUT", body=document, status=201
    )
    assert saved == {
        "id": attachment_id,
        "filename": document["filename"],
        "content_type": "application/pdf",
        "size": len(base64.b64decode(document["data"])),
    }
    assert call(attachment_path, who, admin=admin, method="PUT", body=document) == saved
    call(
        attachment_path,
        who,
        admin=admin,
        method="PUT",
        body={**document, "filename": "renamed.pdf"},
        status=409,
    )
    call(
        f"{attachments}/{uuid4()}",
        who,
        admin=admin,
        method="PUT",
        body={**document, "filename": "wrong.png"},
        status=415,
    )
    assert call(attachments, who, admin=admin) == {"items": [saved]}
    assert call(attachment_path, who, admin=admin) == {
        **saved,
        "data": document["data"],
    }
    call(attachment_path, target, admin=admin, status=403)
    call(other_path, who, admin=admin, status=404)
    call(other_path, who, admin=admin, method="DELETE", status=204)
    assert call(attachment_path, who, admin=admin) == {
        **saved,
        "data": document["data"],
    }
    for _ in range(8):
        call(
            f"{attachments}/{uuid4()}",
            who,
            admin=admin,
            method="PUT",
            body=document,
            status=201,
        )

    def fill_last_attachment(_):
        return call(
            f"{attachments}/{uuid4()}",
            who,
            admin=admin,
            method="PUT",
            body=document,
            status=(201, 409),
        )

    with ThreadPoolExecutor(max_workers=2) as pool:
        results = list(pool.map(fill_last_attachment, range(2)))
    assert sum("id" in result for result in results) == 1
    assert (
        sum(result.get("detail") == "Attachment limit reached" for result in results)
        == 1
    )
    assert len(call(attachments, who, admin=admin)["items"]) == 10
    call(attachment_path, who, admin=admin, method="DELETE", status=204)
    call(attachment_path, who, admin=admin, method="DELETE", status=204)
    call(attachment_path, who, admin=admin, status=404)
    assert len(call(attachments, who, admin=admin)["items"]) == 9
    call(attachment_path, who, admin=admin, method="PUT", body=document, status=409)
    fresh_path = f"{attachments}/{uuid4()}"
    call(fresh_path, who, admin=admin, method="PUT", body=document, status=201)
    return attachments, fresh_path, document


if project == "snap-plus-check-attachments":
    attachments, attachment_path, document = check_expense_attachments()
call(delete_path, who, admin=admin, method="DELETE", status=204)
if project == "snap-plus-check-attachments":
    call(attachments, who, admin=admin, status=404)
    call(attachment_path, who, admin=admin, status=404)
    call(attachment_path, who, admin=admin, method="PUT", body=document, status=404)
call(delete_path, who, admin=admin, method="DELETE", status=204)
call(business_api + "/entries", who, admin=admin, body=project_expense, status=409)
for row in business_rows:
    call(
        f"{business_api}/entries/{row['id']}",
        who,
        admin=admin,
        method="DELETE",
        status=204,
    )
after_business = call(
    business_api + "/overview", who, admin=admin, body=business_window
)
assert after_business["totals"] == before_business["totals"]
assert after_business["expense_categories"] == before_business["expense_categories"]


payout_api = business_api + "/payouts"
payout_window = {**business_window, "as_of": today}
call(payout_api + "/list", target, admin=admin, body=payout_window, status=403)
payout = {
    "id": str(uuid4()),
    "source": "Synthetic marketplace",
    "currency": "USD",
    "period_start": (now - timedelta(days=30)).date().isoformat(),
    "period_end": (now - timedelta(days=2)).date().isoformat(),
    "gross_minor": 12501,
    "fee_minor": 501,
    "withholding_minor": 1000,
    "expected_on": (now - timedelta(days=1)).date().isoformat(),
    "destination": "Synthetic business account",
}
call(payout_api, who, admin=admin, body={**payout, "fee_minor": 12501}, status=422)
assert call(payout_api, who, admin=admin, body=payout, status=201) == payout
assert call(payout_api, who, admin=admin, body=payout, status=201) == payout
call(payout_api, who, admin=admin, body={**payout, "gross_minor": 13000}, status=409)


def saved_payout():
    page = call(payout_api + "/list", who, admin=admin, body=payout_window)
    return next(row for row in page["items"] if row["id"] == payout["id"])


assert saved_payout()["status"] == "delayed"
payout_page = call(payout_api + "/list", who, admin=admin, body=payout_window)
assert payout_page["business_reminders"]["payouts"] == [today]
assert saved_payout()["expected_minor"] == 11000
receipts = f"{payout_api}/{payout['id']}/receipts"
payment = {"id": str(uuid4()), "amount_minor": 3001, "received_on": today}
if project == "snap-plus-check-payout-accounts":
    payout_accounts = admin_api + "/business/accounts"
    usd = {
        "id": str(uuid4()),
        "name": "Payout bank",
        "kind": "bank",
        "currency": "USD",
        "opening_minor": 125,
    }
    eur = {**usd, "id": str(uuid4()), "currency": "EUR"}
    for destination in (usd, eur):
        assert (
            call(payout_accounts, who, admin=admin, body=destination, status=201)
            == destination
        )
    call(
        receipts,
        who,
        admin=admin,
        body={**payment, "account_id": eur["id"]},
        status=422,
    )
    call(
        receipts,
        who,
        admin=admin,
        body={**payment, "account_id": str(uuid4())},
        status=404,
    )
    call(
        receipts,
        target,
        admin=admin,
        body={**payment, "account_id": usd["id"]},
        status=403,
    )
    payment["account_id"] = usd["id"]

assert call(receipts, who, admin=admin, body=payment, status=201) == payment
assert call(receipts, who, admin=admin, body=payment, status=201) == payment
assert saved_payout()["status"] == "partial" and saved_payout()["overdue"]
assert saved_payout()["received_minor"] == 3001
if project == "snap-plus-check-payout-accounts":
    call(receipts, who, admin=admin, body={**payment, "account_id": None}, status=409)
    assert {
        row["id"]: row["balance_minor"]
        for row in call(payout_accounts, who, admin=admin)["items"]
    } == {usd["id"]: "3126", eur["id"]: "125"}

call(
    receipts,
    who,
    admin=admin,
    body={**payment, "id": str(uuid4()), "amount_minor": 8000},
    status=409,
)
final_payment = {**payment, "id": str(uuid4()), "amount_minor": 7999}
if project == "snap-plus-check-payout-accounts":
    final_payment.pop("account_id")  # Old clients may still record unassigned receipts.
call(receipts, who, admin=admin, body=final_payment, status=201)
assert saved_payout()["status"] == "received"
assert not saved_payout()["overdue"]
assert (
    call(payout_api + "/list", who, admin=admin, body=payout_window)[
        "business_reminders"
    ]["payouts"]
    == []
)
assert saved_payout()["last_received_on"] == today
if project == "snap-plus-check-payout-accounts":
    balances = call(payout_accounts, who, admin=admin)["items"]
    assert {row["id"]: row["balance_minor"] for row in balances} == {
        usd["id"]: "3126",
        eur["id"]: "125",
    }

final_business = call(
    business_api + "/overview", who, admin=admin, body=business_window
)
assert final_business["totals"] == after_business["totals"]
assert final_business["payouts"] == [
    {"currency": "USD", "outstanding_minor": "0", "received_minor": "11000"}
]


schedule_api = business_api + "/scheduled"
manual = {
    "id": str(uuid4()),
    "currency": "USD",
    "amount_minor": 125,
    "description": "Synthetic recurring storage",
    "expense_category": "storage",
    "cadence": "weekly",
    "first_on": today,
    "automatic": False,
}
call(schedule_api, target, admin=admin, status=403)
initial_schedule = call(schedule_api, who, admin=admin, body=manual, status=201)
assert initial_schedule["next_on"] == today
assert call(schedule_api, who, admin=admin, body=manual, status=201) == initial_schedule
state_url = f"{schedule_api}/{manual['id']}/state"
occurrence_url = f"{schedule_api}/{manual['id']}/occurrence"
decision = {"today": today, "due_on": today, "action": "record"}
schedule_reminders_url = f"{schedule_api}?reminders_on={today}"
call(schedule_reminders_url, target, admin=admin, status=403)
dates = call(schedule_reminders_url, who, admin=admin)["business_reminders"]
assert dates == {"expenses": [today], "payouts": []}
call(state_url, who, admin=admin, method="PUT", body={"paused": True}, status=204)
call(occurrence_url, who, admin=admin, body=decision, status=409)
assert (
    call(schedule_reminders_url, who, admin=admin)["business_reminders"]["expenses"]
    == []
)

call(state_url, who, admin=admin, method="PUT", body={"paused": False}, status=204)
with ThreadPoolExecutor(max_workers=2) as pool:
    first_post, second_post = pool.map(
        lambda _: call(occurrence_url, who, admin=admin, body=decision),
        range(2),
    )
assert first_post == second_post and first_post["entry_id"]
call(occurrence_url, who, admin=admin, body={**decision, "action": "skip"}, status=409)
manual_row = next(
    row
    for row in call(schedule_api, who, admin=admin)["items"]
    if row["id"] == manual["id"]
)
assert manual_row["next_on"] == (now + timedelta(days=7)).date().isoformat()
assert call(schedule_reminders_url, who, admin=admin)["business_reminders"][
    "expenses"
] == [manual_row["next_on"]]

call(
    occurrence_url,
    who,
    admin=admin,
    body={**decision, "due_on": manual_row["next_on"]},
    status=409,
)

automatic = {**manual, "id": str(uuid4()), "automatic": True, "amount_minor": 75}
call(schedule_api, who, admin=admin, body=automatic, status=201)
view_window = {**business_window, "run_schedule_on": today}
first_view = call(business_api + "/overview", who, admin=admin, body=view_window)
second_view = call(business_api + "/overview", who, admin=admin, body=view_window)
assert first_view == second_view and first_view["scheduled_due"] == 0
assert business_total(first_view, "USD", "expenses") == (
    business_total(final_business, "USD", "expenses") + 200
)

old_due = (now - timedelta(days=14)).date().isoformat()
skip_schedule = {**manual, "id": str(uuid4()), "first_on": old_due}
call(schedule_api, who, admin=admin, body=skip_schedule, status=201)
skip_url = f"{schedule_api}/{skip_schedule['id']}/occurrence"
skip = {"today": today, "due_on": old_due, "action": "skip"}
assert call(skip_url, who, admin=admin, body=skip)["entry_id"] is None
assert call(skip_url, who, admin=admin, body=skip)["action"] == "skip"
after_skip = call(business_api + "/overview", who, admin=admin, body=view_window)
assert after_skip["scheduled_due"] == 1 and after_skip["totals"] == first_view["totals"]

if project == "snap-plus-check-accounts":
    linked = {
        **manual,
        "id": str(uuid4()),
        "currency": "EUR",
        "amount_minor": 60,
        "account_id": euro_bank["id"],
    }
    call(schedule_api, who, admin=admin, body={**linked, "currency": "USD"}, status=422)
    call(
        schedule_api,
        who,
        admin=admin,
        body={**linked, "account_id": str(uuid4())},
        status=404,
    )
    assert (
        call(schedule_api, who, admin=admin, body=linked, status=201)["account_id"]
        == euro_bank["id"]
    )
    linked_path = f"{schedule_api}/{linked['id']}"
    settings = {
        key: linked[key]
        for key in (
            "currency",
            "amount_minor",
            "description",
            "automatic",
            "expense_category",
        )
    }
    assert (
        call(linked_path, who, admin=admin, method="PUT", body=settings)["account_id"]
        == euro_bank["id"]
    )
    listing = call(schedule_api, who, admin=admin)["items"]
    assert (
        next(item for item in listing if item["id"] == linked["id"])["account_name"]
        == euro_bank["name"]
    )
    linked_occurrence = call(
        linked_path + "/occurrence", who, admin=admin, body=decision
    )
    assert (
        call(linked_path + "/occurrence", who, admin=admin, body=decision)
        == linked_occurrence
    )
    for use_automatic in (False, True):
        new_schedule = {
            **linked,
            "id": str(uuid4()),
            "automatic": use_automatic,
            "amount_minor": 20,
        }
        call(schedule_api, who, admin=admin, body=new_schedule, status=201)
        if not use_automatic:
            call(
                f"{schedule_api}/{new_schedule['id']}/occurrence",
                who,
                admin=admin,
                body={**decision, "action": "skip"},
            )
    linked_view = call(business_api + "/overview", who, admin=admin, body=view_window)
    assert (
        call(business_api + "/overview", who, admin=admin, body=view_window)
        == linked_view
    )
    assert (
        sum(row.get("account_id") == euro_bank["id"] for row in linked_view["items"])
        == 2
    )

    def euro_balance():
        accounts = call(accounts_path, who, admin=admin)["items"]
        return next(
            row["balance_minor"] for row in accounts if row["id"] == euro_bank["id"]
        )

    assert euro_balance() == "1720"
    call(
        f"{entries_path}/{linked_occurrence['entry_id']}",
        who,
        admin=admin,
        method="DELETE",
        status=204,
    )
    assert euro_balance() == "1780"
    updated = call(
        linked_path,
        who,
        admin=admin,
        method="PUT",
        body={**settings, "account_id": None},
    )
    assert "account_id" not in updated
    assert euro_balance() == "1780"


if project == "snap-plus-check-transfer-fees":
    accounts_url = business_api + "/accounts"
    transfer_url = accounts_url + "/transfers"
    source = {
        "id": str(uuid4()),
        "name": "Fee source",
        "kind": "bank",
        "currency": "USD",
        "opening_minor": 1500,
    }
    destination = {
        **source,
        "id": str(uuid4()),
        "name": "Fee destination",
        "opening_minor": 0,
    }
    for account in (source, destination):
        assert call(accounts_url, who, admin=admin, body=account, status=201) == account
    transfer = {
        "id": str(uuid4()),
        "source_id": source["id"],
        "destination_id": destination["id"],
        "amount_minor": 1000,
        "received_minor": 1000,
        "fee_minor": 125,
    }
    call(transfer_url, who, admin=admin, body={**transfer, "fee_minor": -1}, status=422)
    call(
        transfer_url, who, admin=admin, body={**transfer, "fee_minor": 501}, status=409
    )
    report_url = business_api + "/overview"
    before_fee = call(report_url, who, admin=admin, body=business_window)

    def send_transfer(_):
        return call(transfer_url, who, admin=admin, body=transfer, status=(200, 201))

    with ThreadPoolExecutor(max_workers=2) as pool:
        assert list(pool.map(send_transfer, range(2))) == [transfer, transfer]
    call(
        transfer_url, who, admin=admin, body={**transfer, "fee_minor": 126}, status=409
    )
    report = call(report_url, who, admin=admin, body=business_window)
    fees = [
        row for row in report["items"] if row.get("transfer_fee_id") == transfer["id"]
    ]
    assert len(fees) == 1
    fee = fees[0]
    assert (
        fee["kind"],
        fee["expense_category"],
        fee["account_id"],
        fee["amount_minor"],
    ) == (
        "expense",
        "bank_fees",
        source["id"],
        125,
    )
    assert (
        business_total(report, "USD", "expenses")
        == business_total(before_fee, "USD", "expenses") + 125
    )
    assert business_total(report, "USD", "revenue") == business_total(
        before_fee, "USD", "revenue"
    )

    def fee_balances():
        return {
            row["id"]: row["balance_minor"]
            for row in call(accounts_url, who, admin=admin)["items"]
        }

    assert fee_balances() == {source["id"]: "375", destination["id"]: "1000"}
    call(
        f"{business_api}/entries/{fee['id']}",
        who,
        admin=admin,
        method="DELETE",
        status=204,
    )
    assert call(transfer_url, who, admin=admin, body=transfer) == transfer
    assert fee_balances() == {source["id"]: "500", destination["id"]: "1000"}
    assert call(report_url, who, admin=admin, body=business_window) == before_fee


if project == "snap-plus-check-fx":
    accounts_url = business_api + "/accounts"
    transfer_url = accounts_url + "/transfers"
    source = {
        "id": str(uuid4()),
        "name": "FX source",
        "kind": "bank",
        "currency": "EUR",
        "opening_minor": 5000,
    }
    yen = {**source, "id": str(uuid4()), "currency": "JPY", "opening_minor": 0}
    dollar = {**yen, "id": str(uuid4()), "currency": "USD"}
    same = {**yen, "id": str(uuid4()), "currency": "EUR"}
    for account in (source, yen, dollar, same):
        assert call(accounts_url, who, admin=admin, body=account, status=201) == account
    transfer = {
        "id": str(uuid4()),
        "source_id": source["id"],
        "destination_id": yen["id"],
        "amount_minor": 500,
        "received_minor": 120,
        "carrying_minor": 100,
    }
    call(
        transfer_url,
        who,
        admin=admin,
        body={**transfer, "carrying_minor": 0},
        status=422,
    )
    call(
        transfer_url,
        who,
        admin=admin,
        body={**transfer, "destination_id": same["id"], "received_minor": 500},
        status=422,
    )
    report_url = business_api + "/overview"
    utc_day = datetime.now(UTC).date()
    fx_window = {"since": utc_day.isoformat(), "through": utc_day.isoformat()}
    before_fx = call(report_url, who, admin=admin, body=fx_window)
    assert call(transfer_url, who, admin=admin, body=transfer, status=201) == transfer
    assert call(transfer_url, who, admin=admin, body=transfer) == transfer
    call(
        transfer_url,
        who,
        admin=admin,
        body={**transfer, "carrying_minor": 101},
        status=409,
    )
    for received, carrying, target_account in (
        (70, 100, yen),
        (90, 90, yen),
        (100, None, yen),
        (120, 110, dollar),
    ):
        call(
            transfer_url,
            who,
            admin=admin,
            body={
                **transfer,
                "id": str(uuid4()),
                "received_minor": received,
                "carrying_minor": carrying,
                "destination_id": target_account["id"],
            },
            status=201,
        )
    report = call(report_url, who, admin=admin, body=fx_window)
    assert report.pop("fx_differences") == [
        {
            "currency": "JPY",
            "gain_minor": "20",
            "loss_minor": "30",
            "net_minor": "-10",
            "unvalued": 1,
        },
        {
            "currency": "USD",
            "gain_minor": "10",
            "loss_minor": "0",
            "net_minor": "10",
            "unvalued": 0,
        },
    ]
    assert report == before_fx
    prior_day = (utc_day - timedelta(days=1)).isoformat()
    assert "fx_differences" not in call(
        report_url, who, admin=admin, body={"since": prior_day, "through": prior_day}
    )
    balances = call(accounts_url, who, admin=admin)["items"]
    assert {row["id"]: row["balance_minor"] for row in balances} == {
        source["id"]: "2500",
        yen["id"]: "380",
        dollar["id"]: "120",
        same["id"]: "0",
    }


if project == "snap-plus-check-reserves":
    accounts_url = business_api + "/accounts"
    transfer_url = accounts_url + "/transfers"
    source = {
        "id": str(uuid4()),
        "name": "Reserve source",
        "kind": "bank",
        "currency": "USD",
        "opening_minor": 1000,
    }
    destination = {
        **source,
        "id": str(uuid4()),
        "name": "Transfer destination",
        "opening_minor": 0,
    }
    for account in (source, destination):
        assert call(accounts_url, who, admin=admin, body=account, status=201) == account
    reserves_url = f"{accounts_url}/{source['id']}/reserves"
    reserve = {"id": str(uuid4()), "amount_minor": 400, "name": "Tax"}
    reserve_url = f"{reserves_url}/{reserve['id']}"
    transfer = {
        "id": str(uuid4()),
        "source_id": source["id"],
        "destination_id": destination["id"],
        "amount_minor": 600,
        "received_minor": 600,
    }
    report_url = business_api + "/overview"
    before_reserve = call(report_url, who, admin=admin, body=business_window)
    call(reserves_url, target, admin=admin, status=403)
    call(reserve_url, target, admin=admin, method="PUT", body=reserve, status=403)
    call(
        reserve_url,
        who,
        admin=admin,
        method="PUT",
        body={**reserve, "amount_minor": 0},
        status=422,
    )
    assert (
        call(reserve_url, who, admin=admin, method="PUT", body=reserve, status=201)
        == reserve
    )
    assert call(reserve_url, who, admin=admin, method="PUT", body=reserve) == reserve
    call(
        reserve_url,
        who,
        admin=admin,
        method="PUT",
        body={**reserve, "amount_minor": 401},
        status=409,
    )
    other_url = f"{accounts_url}/{destination['id']}/reserves/{reserve['id']}"
    call(other_url, who, admin=admin, method="DELETE", status=204)
    assert call(reserves_url, who, admin=admin) == {"items": [reserve]}

    def source_values():
        rows = call(accounts_url, who, admin=admin)["items"]
        row = next(item for item in rows if item["id"] == source["id"])
        return tuple(
            row[key] for key in ("balance_minor", "reserved_minor", "available_minor")
        )

    assert source_values() == ("1000", "400", "600")
    call(transfer_url, who, admin=admin, body={**transfer, "fee_minor": 1}, status=409)
    assert call(transfer_url, who, admin=admin, body=transfer, status=201) == transfer
    assert source_values() == ("400", "400", "0")
    actual_expense = {
        "id": str(uuid4()),
        "kind": "expense",
        "currency": "USD",
        "amount_minor": 50,
        "booked_on": today,
        "description": "Already paid",
        "account_id": source["id"],
    }
    call(business_api + "/entries", who, admin=admin, body=actual_expense, status=201)
    assert source_values() == ("350", "400", "-50")
    call(
        f"{business_api}/entries/{actual_expense['id']}",
        who,
        admin=admin,
        method="DELETE",
        status=204,
    )

    call(reserve_url, who, admin=admin, method="DELETE", status=204)
    call(reserve_url, who, admin=admin, method="DELETE", status=204)
    call(reserve_url, who, admin=admin, method="PUT", body=reserve, status=409)
    assert source_values() == ("400", "0", "400")
    assert call(reserves_url, who, admin=admin) == {"items": []}

    competing = {"id": str(uuid4()), "amount_minor": 300, "name": "Operations"}
    competing_url = f"{reserves_url}/{competing['id']}"
    competing_transfer = {
        **transfer,
        "id": str(uuid4()),
        "amount_minor": 300,
        "received_minor": 300,
    }
    with ThreadPoolExecutor(max_workers=2) as pool:
        reserve_result = pool.submit(
            call,
            competing_url,
            who,
            admin=admin,
            method="PUT",
            body=competing,
            status=(201, 409),
        )
        transfer_result = pool.submit(
            call,
            transfer_url,
            who,
            admin=admin,
            body=competing_transfer,
            status=(201, 409),
        )
        results = [reserve_result.result(), transfer_result.result()]
    assert sum("id" in result for result in results) == 1
    assert source_values()[-1] == "100"
    assert call(report_url, who, admin=admin, body=business_window) == before_reserve


if project == "snap-plus-check-tax":
    accounts_url = business_api + "/accounts"
    tax_url = business_api + "/tax"
    account = {
        "id": str(uuid4()),
        "name": "Tax account",
        "kind": "bank",
        "currency": "USD",
        "opening_minor": 10000,
    }
    call(accounts_url, who, admin=admin, body=account, status=201)
    plan = {
        "id": str(uuid4()),
        "account_id": account["id"],
        "name": "Synthetic tax",
        "currency": "USD",
        "base_minor": 10005,
        "rate_bp": 1250,
        "cadence": "quarterly",
        "due_on": today,
        "reminder_days": 3,
    }
    path = f"{tax_url}/{plan['id']}"
    call(tax_url, target, admin=admin, status=403)
    call(tax_url, who, admin=admin, body={**plan, "currency": "EUR"}, status=422)
    before_tax = call(
        business_api + "/overview", who, admin=admin, body=business_window
    )
    created = call(tax_url, who, admin=admin, body=plan, status=201)
    assert created == {
        **plan,
        "estimated_minor": 1251,
        "reserved_minor": 0,
        "paid_minor": "0",
    }
    assert call(tax_url, who, admin=admin, body=plan) == created
    call(
        path + "/reserve",
        who,
        admin=admin,
        method="PUT",
        body={"amount_minor": 1252},
        status=409,
    )
    reserved = call(
        path + "/reserve", who, admin=admin, method="PUT", body={"amount_minor": 1000}
    )
    assert reserved["reserved_minor"] == 1000 and reserved["paid_minor"] == "0"
    assert (
        call(business_api + "/overview", who, admin=admin, body=business_window)
        == before_tax
    )

    def tax_account_values():
        rows = call(accounts_url, who, admin=admin)["items"]
        row = next(item for item in rows if item["id"] == account["id"])
        return tuple(
            row[key] for key in ("balance_minor", "reserved_minor", "available_minor")
        )

    assert tax_account_values() == ("10000", "1000", "9000")
    payment = {"id": str(uuid4()), "amount_minor": 400, "paid_on": today}

    def pay_partial(_):
        return call(
            path + "/payments", who, admin=admin, body=payment, status=(200, 201)
        )

    with ThreadPoolExecutor(max_workers=2) as pool:
        first_tax_payment, repeated_tax_payment = pool.map(pay_partial, range(2))
    assert first_tax_payment == repeated_tax_payment
    assert (first_tax_payment["paid_minor"], first_tax_payment["reserved_minor"]) == (
        "400",
        600,
    )
    assert tax_account_values() == ("9600", "600", "9000")
    call(
        path + "/payments",
        who,
        admin=admin,
        body={**payment, "amount_minor": 401},
        status=409,
    )
    last_payment = {**payment, "id": str(uuid4()), "amount_minor": 851}
    closed = call(path + "/payments", who, admin=admin, body=last_payment, status=201)
    assert (closed["paid_minor"], closed["reserved_minor"]) == ("1251", 0)
    assert tax_account_values() == ("8749", "0", "8749")
    after_tax = call(business_api + "/overview", who, admin=admin, body=business_window)
    assert (
        business_total(after_tax, "USD", "taxes")
        == business_total(before_tax, "USD", "taxes") + 1251
    )
    assert business_total(after_tax, "USD", "expenses") == business_total(
        before_tax, "USD", "expenses"
    )
    void_url = f"{business_api}/entries/{payment['id']}"
    call(void_url, who, admin=admin, method="DELETE", status=204)
    call(void_url, who, admin=admin, method="DELETE", status=204)
    call(path + "/payments", who, admin=admin, body=payment, status=409)
    assert call(tax_url, who, admin=admin)["items"] == [
        {**plan, "estimated_minor": 1251, "reserved_minor": 400, "paid_minor": "851"}
    ]
    assert tax_account_values() == ("9149", "400", "8749")


paid_id = str(uuid4())
container(
    "/opt/snap-venv/bin/python",
    "-c",
    """
import psycopg, sys
with psycopg.connect() as db:
    db.execute(
        'INSERT INTO plus_entitlement(id, user_id, source, starts_at, ends_at, reason) '
        "VALUES(%s, %s, 'app_store', now() - interval '1 minute', "
        "now() + interval '30 days', 'Synthetic paid entitlement')",
        sys.argv[1:3],
    )
""",
    paid_id,
    target_id,
)
path = f"{admin_api}/gifts/{gift['id']}"
changed = call(
    path,
    who,
    admin=admin,
    method="PUT",
    body={
        "ends_at": (now + timedelta(days=30)).isoformat(),
        "reason": "Synthetic extension",
    },
)
assert changed["ends_at"] != first["ends_at"]
call(f"{admin_api}/gifts/{paid_id}", who, admin=admin, method="DELETE", status=404)
call(path, who, admin=admin, method="DELETE", status=204)
call(path, who, admin=admin, method="DELETE", status=204)
assert call(membership_api, target)["sources"] == ["app_store"]

settings = call(admin_api + "/ads", who, admin=admin)
assert "quickEntry" not in settings["placements"]
call(
    admin_api + "/ads",
    who,
    admin=admin,
    method="PUT",
    body={**settings, "placements": ["quickEntry"]},
    status=422,
)
call(
    admin_api + "/ads",
    who,
    admin=admin,
    method="PUT",
    body={**settings, "countries": ["belarus"], "min_build": 8, "max_build": 2},
    status=422,
)
changed = call(
    admin_api + "/ads",
    who,
    admin=admin,
    method="PUT",
    body={
        **settings,
        "minimum_interval_minutes": 9,
        "platforms": ["ios"],
        "countries": ["BY"],
        "min_build": 2,
        "max_build": 8,
    },
)
assert changed["countries"] == ["BY"] and changed["platforms"] == ["ios"]
assert changed["revision"] == settings["revision"] + 1
call(admin_api + "/ads", who, admin=admin, method="PUT", body=settings, status=409)
assert call(membership_api, target)["ads"]["enabled"] is False
print(
    "Owner TOTP, isolated access, grants, revocation, paid access and ad policy passed"
)
