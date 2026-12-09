import json
import re
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from uuid import uuid4

api, inbox = sys.argv[1:3]
auth = f"{api}/api/v1/auth"
email = f"snap-{uuid4().hex}@example.test"
password = "snap-test-initial-phrase"
new_password = "snap-test-replaced-phrase"


def call(path, *, data=None, bearer=None, expected=200, method=None):
    headers = {"Content-Type": "application/json"}
    if bearer:
        headers["Authorization"] = f"Bearer {bearer}"
    request = Request(
        path,
        data=json.dumps(data).encode() if data is not None else None,
        headers=headers,
        method=method,
    )
    try:
        with urlopen(request, timeout=5) as response:
            status = response.status
            text = response.read()
    except HTTPError as error:
        status = error.code
        text = error.read()
    assert status == expected, f"{path}: expected {expected}, received {status}"
    return json.loads(text) if text else None


def wait_for_email(subject):
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        try:
            messages = call(f"{inbox}/api/v1/messages")["messages"] or []
        except URLError:
            time.sleep(1)
            continue
        for message in messages:
            if message["Subject"] == subject and any(
                entry["Address"] == email for entry in message["To"]
            ):
                full = call(f"{inbox}/api/v1/message/{message['ID']}")
                return re.search(r"Code: ([A-Za-z0-9._-]+)", full["Text"]).group(1)
        time.sleep(1)
    raise AssertionError(f"Missing test email: {subject}")


call(f"{auth}/register", data={"email": "invalid"}, expected=422)
call(f"{auth}/register", data={"email": email.upper()}, expected=202)
call(f"{auth}/login", data={"email": email, "password": password}, expected=401)
code = wait_for_email("Confirm your Snap account")
user = call(
    f"{auth}/register/confirm", data={"token": code, "password": password}, expected=201
)
assert user["email"] == email
call(
    f"{auth}/register/confirm", data={"token": code, "password": password}, expected=400
)
session = call(f"{auth}/login", data={"email": email, "password": password})
assert call(f"{auth}/me", bearer=session["access_token"]) == user
setup = f"{api}/api/v1/setup"
access = session["access_token"]
call(setup, expected=401)
assert call(setup, bearer=access)["step"] == 1
call(setup, method="PUT", data={"step": 8}, bearer=access, expected=422)
draft = {"step": 4, "name": "Snap Tester", "reporting_currency": "EUR"}
call(setup, method="PUT", data=draft, bearer=access)
saved = call(setup, bearer=access)
assert all(saved[key] == value for key, value in draft.items())
assert saved["net_income"] is None

accounts = f"{api}/api/v1/accounts"
operations = f"{api}/api/v1/operations"
source_id, peer_id, foreign_id = (str(uuid4()) for _ in range(3))
for identifier, name, currency, opening in (
    (source_id, "Current account", "EUR", 10000),
    (peer_id, "Cash", "EUR", 0),
    (foreign_id, "Dollar account", "USD", 0),
):
    entry = {
        "id": identifier,
        "name": name,
        "currency": currency,
        "opening_minor": opening,
    }
    call(accounts, data=entry, bearer=access, expected=201)
    call(accounts, data=entry, bearer=access, expected=201)

operation = {
    "client_id": str(uuid4()),
    "kind": "income",
    "account_id": source_id,
    "amount_minor": 500,
    "occurred_at": "2026-01-03T12:15:00Z",
}
assert call(operations, data=operation, bearer=access, expected=201) == call(
    operations, data=operation, bearer=access, expected=201
)
call(operations, data={**operation, "amount_minor": 501}, bearer=access, expected=409)
call(
    operations,
    data={
        **operation,
        "client_id": str(uuid4()),
        "kind": "expense",
        "amount_minor": 250,
    },
    bearer=access,
    expected=201,
)
transfer = {
    **operation,
    "client_id": str(uuid4()),
    "kind": "transfer",
    "amount_minor": 350,
    "destination_id": peer_id,
}
call(operations, data=transfer, bearer=access, expected=201)
exchange = {
    **transfer,
    "client_id": str(uuid4()),
    "kind": "exchange",
    "amount_minor": 200,
    "destination_id": foreign_id,
    "destination_amount_minor": 224,
}
call(operations, data=exchange, bearer=access, expected=201)
call(
    operations,
    data={**transfer, "client_id": str(uuid4()), "destination_id": foreign_id},
    bearer=access,
    expected=422,
)
available = {
    entry["id"]: entry["balance_minor"]
    for entry in call(accounts, bearer=access)["items"]
}
assert available == {source_id: 9700, peer_id: 350, foreign_id: 224}
page = call(f"{operations}?limit=2", bearer=access)
assert len(page["items"]) == 2 and page["next_before"] is not None
next_page = call(f"{operations}?limit=2&before={page['next_before']}", bearer=access)
assert len(next_page["items"]) == 2 and next_page["next_before"] is None
settings = f"{accounts}/{peer_id}/settings"
call(
    settings,
    method="PUT",
    data={"name": "Cash archive", "archived": True},
    bearer=access,
)
call(
    operations,
    data={**transfer, "client_id": str(uuid4())},
    bearer=access,
    expected=409,
)
call(operations, data=transfer, bearer=access, expected=201)
assert len(call(operations, bearer=access)["items"]) == 4
archived = next(
    row for row in call(accounts, bearer=access)["items"] if row["id"] == peer_id
)
assert (
    archived["name"] == "Cash archive"
    and archived["archived"]
    and archived["balance_minor"] == 350
)
call(
    accounts,
    data={"id": peer_id, "name": "Cash", "currency": "EUR"},
    bearer=access,
    expected=201,
)
call(
    settings, method="PUT", data={"name": "Cash", "account_type": "cash"}, bearer=access
)
assert not next(
    row for row in call(accounts, bearer=access)["items"] if row["id"] == peer_id
)["archived"]


device_sync = f"{api}/api/v1/device-sync/{user['id']}"
call(device_sync, expected=401)
assert call(device_sync, bearer=access)["revision"] == 0
device_snapshot = {
    "synced_at": "2026-01-03T12:15:00Z",
    "accounts": [{"id": source_id, "balance_minor": 9700}],
    "operations": [operation],
}
upload = {"base_revision": 0, "snapshot": device_snapshot}
first_sync = call(device_sync, method="PUT", data=upload, bearer=access)
assert first_sync["revision"] == 1
assert first_sync == call(device_sync, method="PUT", data=upload, bearer=access)
updated_sync = {"base_revision": 1, "snapshot": {**device_snapshot, "operations": []}}
second_sync = call(device_sync, method="PUT", data=updated_sync, bearer=access)
assert second_sync["revision"] == 2 and second_sync["snapshot"]["operations"] == []
call(
    device_sync,
    method="PUT",
    data={**upload, "base_revision": 1},
    bearer=access,
    expected=409,
)
assert call(device_sync, bearer=access) == second_sync
with_income = {
    **device_snapshot,
    "operations": [],
    "income_sources": [{"id": "test-salary", "amount_minor": 12500}],
}
third_sync = call(
    device_sync,
    method="PUT",
    data={"base_revision": 2, "snapshot": with_income},
    bearer=access,
)
assert third_sync["snapshot"]["income_sources"] == with_income["income_sources"]
call(
    device_sync,
    method="PUT",
    data={**updated_sync, "base_revision": 3},
    bearer=access,
    expected=409,
)
assert call(device_sync, bearer=access) == third_sync


refreshed = call(
    f"{auth}/session/refresh", data={"refresh_token": session["refresh_token"]}
)
call(
    f"{auth}/session/refresh",
    data={"refresh_token": session["refresh_token"]},
    expected=401,
)
call(f"{auth}/me", bearer=session["access_token"], expected=401)
assert call(f"{auth}/me", bearer=refreshed["access_token"]) == user
call(f"{auth}/password/reset", data={"email": email}, expected=202)
reset_code = wait_for_email("Reset your Snap password")
call(
    f"{auth}/password/reset/confirm",
    data={"token": reset_code, "password": new_password},
    expected=204,
)
call(f"{auth}/me", bearer=refreshed["access_token"], expected=401)
call(f"{auth}/login", data={"email": email, "password": password}, expected=401)
session = call(f"{auth}/login", data={"email": email, "password": new_password})
call(
    f"{auth}/session/logout",
    data={"refresh_token": session["refresh_token"]},
    expected=204,
)
call(f"{auth}/me", bearer=session["access_token"], expected=401)
email = f"snap-{uuid4().hex}@example.test"
call(f"{auth}/register", data={"email": email}, expected=202)
code = wait_for_email("Confirm your Snap account")
call(
    f"{auth}/register/confirm", data={"token": code, "password": password}, expected=201
)
other = call(f"{auth}/login", data={"email": email, "password": password})[
    "access_token"
]
assert call(accounts, bearer=other)["items"] == []
assert call(setup, bearer=other)["name"] is None
call(device_sync, bearer=other, expected=403)
call(device_sync, method="PUT", data=upload, bearer=other, expected=403)
other_id = call(f"{auth}/me", bearer=other)["id"]
assert call(f"{api}/api/v1/device-sync/{other_id}", bearer=other)["revision"] == 0
call(settings, method="PUT", data={"name": "No access"}, bearer=other, expected=404)
call(
    operations,
    data={**operation, "client_id": str(uuid4())},
    bearer=other,
    expected=404,
)
print(
    "Auth, Snap Setup, financial postings, idempotency, device sync and account isolation passed"
)
