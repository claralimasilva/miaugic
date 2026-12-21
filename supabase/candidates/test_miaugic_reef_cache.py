"""Run against a new disposable Postgres database only (see CI job)."""
import concurrent.futures
import json
import os
import subprocess
from pathlib import Path

if os.environ.get("PGDATABASE") != "reef_cache_test":
    raise SystemExit("Refusing to run outside the disposable reef_cache_test database.")


def run_sql(sql, *, role=None, reject=False):
    result = subprocess.run(
        ["psql", "-XqAt", "-v", "ON_ERROR_STOP=1"],
        input=(f"SET ROLE {role};\n" if role else "") + sql,
        text=True,
        capture_output=True,
        timeout=20,
    )
    if reject:
        assert result.returncode != 0 and "permission denied" in result.stderr, result.stderr
        return None
    assert result.returncode == 0, result.stderr
    return result.stdout.strip()


def card(number):
    return f"{number:064x}"


def claim(number):
    return json.loads(run_sql(f"SELECT public.miaugic_reef_claim('{card(number)}');", role="service_role"))


def finish(number, token, quote):
    payload = "NULL" if quote is None else "'" + json.dumps(quote).replace("'", "''") + "'::jsonb"
    return run_sql(f"SELECT public.miaugic_reef_finish('{card(number)}','{token}',{payload});", role="service_role")


def used():
    return int(run_sql("SELECT coalesce(sum(calls), 0) FROM miaugic_reef_private.daily_budget;"))


run_sql("CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN;")
run_sql(Path(__file__).with_name("miaugic_reef_durable_cache.sql").read_text())
for role in ("anon", "authenticated"):
    run_sql(f"SELECT public.miaugic_reef_claim('{card(1)}');", role=role, reject=True)
    run_sql(
        f"SELECT public.miaugic_reef_finish('{card(1)}','00000000-0000-0000-0000-000000000000',null);",
        role=role,
        reject=True,
    )
for role in ("anon", "authenticated", "service_role"):
    run_sql("SELECT * FROM miaugic_reef_private.price_cache;", role=role, reject=True)

with concurrent.futures.ThreadPoolExecutor(max_workers=12) as executor:
    same = list(executor.map(claim, [1] * 12))
claims = [result for result in same if result["state"] == "claimed"]
assert len(claims) == 1
assert all(result["state"] == "pending" for result in same if result not in claims)
assert used() == 1
token = claims[0]["claimToken"]
quote = {
    "normal": {"priceCents": 51, "edition": {"code": "N", "number": "1", "name": "Normal"}},
    "foil": {"priceCents": 94, "edition": {"code": "F", "number": "8", "name": "Foil"}},
}
assert finish(1, token, quote) == "t"
assert finish(1, token, quote) == "f"
hit = claim(1)
assert hit["state"] == "hit" and hit["quote"]["observedAt"]
assert hit["quote"]["normal"] == quote["normal"] and hit["quote"]["foil"] == quote["foil"]
assert used() == 1

run_sql(f"UPDATE miaugic_reef_private.price_cache SET observed_at=now()-interval '25 hours' WHERE card_key='{card(1)}';")
refresh = claim(1)
assert refresh["state"] == "claimed" and refresh["quote"]["foil"] == quote["foil"]
assert finish(1, refresh["claimToken"], None) == "t"
assert claim(1)["state"] == "pending" and used() == 2

lease = claim(2)
assert lease["state"] == "claimed" and used() == 3
run_sql(f"UPDATE miaugic_reef_private.price_cache SET claim_until=now()-interval '1 second' WHERE card_key='{card(2)}';")
assert finish(2, lease["claimToken"], quote) == "f"
successor = claim(2)
assert successor["state"] == "claimed" and used() == 4
assert finish(2, lease["claimToken"], quote) == "f"
assert finish(2, successor["claimToken"], quote) == "t"

with concurrent.futures.ThreadPoolExecutor(max_workers=10) as executor:
    distinct = list(executor.map(claim, range(3, 13)))
assert sum(result["state"] == "claimed" for result in distinct) == 2
assert sum(result["state"] == "capped" for result in distinct) == 8
assert used() == 6
run_sql(
    f"UPDATE miaugic_reef_private.price_cache SET retry_after=null, observed_at=now()-interval '8 days' "
    f"WHERE card_key='{card(1)}';"
)
assert claim(1) == {"state": "capped", "quote": None}
print("Reef cache: verified RPC grants, 24h hit/stale, failure cooldown, lease fencing, concurrent global cap.")
