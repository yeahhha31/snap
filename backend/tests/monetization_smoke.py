"""Run against the isolated snap-plus-check Compose project with the RFC test seed."""

import base64
import hashlib
import hmac
import json
import runpy
import subprocess
import sys
import time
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
    assert result == status, (url, status, result)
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
delete_path = f"{business_api}/entries/{project_expense['id']}"
call(delete_path, who, admin=admin, method="DELETE", status=204)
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
