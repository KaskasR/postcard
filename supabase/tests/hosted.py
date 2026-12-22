#!/usr/bin/env python3
"""Security tests against the real Postcard server, with throwaway test accounts.
Usage: python3 -I hosted.py   (reads keys from ../../.secrets)."""
import json, os, sys, uuid, urllib.request, urllib.error, secrets as pysecrets
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
KEYS = json.load(open(os.path.join(ROOT, ".secrets/keys.json")))
PUB = [k["api_key"] for k in KEYS if k.get("type") == "publishable"][0]
SEC = [k["api_key"] for k in KEYS if k.get("type") == "secret"][0]
URL = "https://sfzaibrftbupdslwqybp.supabase.co"
passed = failed = 0

def req(method, path, body=None, token=None, key=PUB, headers=None, raw=None):
    h = {"apikey": key, "Content-Type": "application/json"}
    if token: h["Authorization"] = "Bearer " + token
    h.update(headers or {})
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    r = urllib.request.Request(URL + path, data=data, method=method, headers=h)
    try:
        with urllib.request.urlopen(r, timeout=30) as resp:
            txt = resp.read().decode() or "null"
            try: return resp.status, json.loads(txt)
            except Exception: return resp.status, txt
    except urllib.error.HTTPError as e:
        txt = e.read().decode()
        try: return e.code, json.loads(txt)
        except Exception: return e.code, txt

def sql(query):
    tok = open(os.path.join(ROOT, ".secrets/supabase_token")).read().strip()
    r = urllib.request.Request("https://api.supabase.com/v1/projects/sfzaibrftbupdslwqybp/database/query",
        data=json.dumps({"query": query}).encode(), method="POST",
        headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json", "User-Agent": "postcard-tests"})
    with urllib.request.urlopen(r, timeout=60) as resp: return json.loads(resp.read().decode())

def check(name, cond, detail=""):
    global passed, failed
    if cond: passed += 1; print("PASS ", name)
    else: failed += 1; print("FAIL ", name, "->", str(detail)[:300])

def make_user(tag):
    email = f"test-{tag}-{uuid.uuid4().hex[:8]}@postcard.test"; pw = pysecrets.token_urlsafe(24)
    s, u = req("POST", "/auth/v1/admin/users", {"email": email, "password": pw, "email_confirm": True}, token=SEC, key=SEC)
    assert s == 200, (s, u)
    s, t = req("POST", "/auth/v1/token?grant_type=password", {"email": email, "password": pw})
    assert s == 200, (s, t)
    return u["id"], t["access_token"], email, pw

def cleanup(uid):
    req("DELETE", f"/auth/v1/admin/users/{uid}", token=SEC, key=SEC)

users = []
try:
    A, TA, *_ = make_user("a"); users.append(A)
    B, TB, *_ = make_user("b"); users.append(B)
    C, TC, emailC, pwC = make_user("c"); users.append(C)
    for uid, tok, name in [(A, TA, "ta" + A[:6]), (B, TB, "tb" + B[:6]), (C, TC, "tc" + C[:6])]:
        s, r = req("POST", "/rest/v1/profiles", {"username": name, "display_name": name}, token=tok, headers={"Prefer": "return=representation"})
        check(f"create profile {name}", s == 201, r)
    nameA = "ta" + A[:6]
    s, r = req("POST", "/rest/v1/rpc/send_friend_request", {"p_username": nameA}, token=TC); check("C requests A", r == "sent", r)
    s, r = req("POST", "/rest/v1/rpc/respond_friend_request", {"p_from": C, "p_accept": True}, token=TA); check("A accepts", s in (200, 204), r)
    # A uploads a photo + thumb and creates a postcard.
    P, PH = str(uuid.uuid4()), str(uuid.uuid4())
    jpg = bytes.fromhex("ffd8ffe000104a46494600010100000100010000ffdb004300") + b"\x08" * 64 + bytes.fromhex("ffd9")
    for suffix in ["", "-t"]:
        s, r = req("POST", f"/storage/v1/object/postcards/{A}/{P}/{PH}{suffix}.jpg", token=TA, headers={"Content-Type": "image/jpeg", "x-upsert": "false"}, raw=jpg)
        check(f"A uploads own photo{suffix}", s == 200, r)
    photo = {"id": PH, "lat": 38.7223, "lng": -9.1393, "precise": True, "taken_at": "2026-12-02T10:00:00Z", "caption": "", "width": 10, "height": 10, "position": 0}
    s, r = req("POST", "/rest/v1/rpc/create_postcard", {"p_id": P, "p_kind": "week", "p_title": "Lisbon", "p_caption": "hi", "p_place": "Lisbon",
              "p_start": "2026-12-01T00:00:00Z", "p_end": "2026-12-07T00:00:00Z", "p_photos": [photo]}, token=TA)
    check("A creates postcard", s == 200 and isinstance(r, dict) and r.get("title") == "Lisbon", r)
    # Friend sees, stranger doesn't.
    s, r = req("POST", "/rest/v1/rpc/feed", {}, token=TC); check("friend C sees it in feed", s == 200 and len(r) == 1, r)
    s, r = req("POST", "/storage/v1/object/sign/postcards", {"expiresIn": 60, "paths": [f"{A}/{P}/{PH}.jpg"]}, token=TC)
    signed = r[0].get("signedURL") if s == 200 and r else None
    check("friend C gets a photo link", bool(signed), r)
    if signed:
        try:
            data = urllib.request.urlopen(URL + "/storage/v1" + signed, timeout=30).read()
            check("friend C downloads the photo", data == jpg, len(data))
        except Exception as e: check("friend C downloads the photo", False, e)
    s, r = req("POST", "/rest/v1/rpc/feed", {}, token=TB); check("B: feed empty", r == [], r)
    s, r = req("GET", f"/rest/v1/postcards?author_id=eq.{A}", token=TB); check("B: A's postcards via REST", r == [], r)
    s, r = req("GET", f"/rest/v1/postcards?or=(id.eq.{P},author_id.neq.{B})&select=*,photos(*)", token=TB); check("B: OR filter + embed", r == [] or s >= 400, r)
    s, r = req("GET", f"/rest/v1/photos?postcard_id=eq.{P}", token=TB); check("B: A's photos", r == [], r)
    s, r = req("GET", f"/rest/v1/profiles?id=eq.{A}", token=TB); check("B: A's profile", r == [], r)
    s, r = req("POST", "/storage/v1/object/sign/postcards", {"expiresIn": 60, "paths": [f"{A}/{P}/{PH}.jpg"]}, token=TB)
    check("B: can't sign A's photo", s >= 400 or not (r and r[0].get("signedURL")), r)
    s, r = req("GET", f"/storage/v1/object/postcards/{A}/{P}/{PH}.jpg", token=TB); check("B: can't download A's photo", s >= 400, s)
    s, r = req("GET", f"/storage/v1/object/public/postcards/{A}/{P}/{PH}.jpg"); check("public URL doesn't work", s >= 400, s)
    s, r = req("POST", "/storage/v1/object/list/postcards", {"prefix": f"{A}/"}, token=TB); check("B: list A's folder", r == [] or s >= 400, r)
    s, r = req("POST", f"/storage/v1/object/postcards/{A}/{P}/{uuid.uuid4()}.jpg", token=TB, headers={"Content-Type": "image/jpeg"}, raw=jpg); check("B: upload into A's folder", s >= 400, r)
    s, r = req("POST", f"/storage/v1/object/postcards/{A}/{P}/{PH}.jpg", token=TB, headers={"Content-Type": "image/jpeg", "x-upsert": "true"}, raw=jpg); check("B: overwrite A's photo", s >= 400, r)
    s, r = req("DELETE", "/storage/v1/object/postcards", {"prefixes": [f"{A}/{P}/{PH}.jpg"]}, token=TB); check("B: delete A's photo", r == [] or s >= 400, r)
    s, r = req("POST", f"/storage/v1/object/postcards/{B}/{uuid.uuid4()}/x.html", token=TB, headers={"Content-Type": "text/html"}, raw=b"<script>alert(1)</script>"); check("B: upload HTML", s >= 400, r)
    s, r = req("POST", f"/storage/v1/object/postcards/{B}/{uuid.uuid4()}/{uuid.uuid4()}.jpg", token=TB, headers={"Content-Type": "image/jpeg"}, raw=b"\xff" * (5 * 1024 * 1024)); check("B: 5 MB upload rejected", s >= 400, s)
    s, r = req("POST", "/rest/v1/friendships", {"user_low": min(A, B), "user_high": max(A, B), "requester_id": A, "status": "accepted"}, token=TB); check("B: forge friendship", s >= 400, r)
    s, r = req("POST", "/rest/v1/postcards", {"id": str(uuid.uuid4()), "author_id": A, "kind": "week", "start_date": "2026-01-01", "end_date": "2026-01-01"}, token=TB); check("B: insert postcard as A", s >= 400, r)
    s, r = req("PATCH", f"/rest/v1/profiles?id=eq.{A}", {"bio": "hacked"}, token=TB, headers={"Prefer": "return=representation"}); check("B: edit A's profile", r == [] or s >= 400, r)
    s, r = req("POST", "/rest/v1/rpc/set_reaction", {"p_postcard": P, "p_kind": "wish"}, token=TB); check("B: react to A's postcard", s >= 400, r)
    s, r = req("POST", "/rest/v1/replies", {"postcard_id": P, "body": "hi"}, token=TB); check("B: reply to A's postcard", s >= 400, r)
    s, r = req("POST", "/rest/v1/rpc/delete_postcard", {"p_id": P}, token=TB); check("B: delete A's postcard", s >= 400, r)
    s, r = req("POST", "/rest/v1/rpc/are_friends", {"a": A, "b": C}, token=TB); check("private helpers not exposed", s >= 400, r)
    s, r = req("GET", "/rest/v1/reports", token=TB); check("B: can't read reports", s >= 400 or r == [], r)
    s, r = req("POST", "/rest/v1/rpc/redeem_invite", {"p_token": "0" * 64}, token=TB); check("B: fake invite", s >= 400, r)
    # Trip guides: places on the postcard, search and saves.
    stops = [{"position": 0, "name": "Time Out Market", "category": "food", "city": "Lisbon", "lat": 38.707, "lng": -9.146,
              "rating": "loved", "tip": "go early", "visited_at": "2026-12-02T12:00:00Z", "photo_id": PH},
             {"position": 1, "name": "Miradouro", "category": "sight", "city": "Lisbon", "lat": 38.716, "lng": -9.131, "visited_at": "2026-12-02T18:00:00Z"}]
    s, r = req("POST", "/rest/v1/rpc/set_stops", {"p_postcard": P, "p_stops": stops}, token=TA); check("A adds places to own postcard", s == 200 and len(r.get("stops", [])) == 2, r)
    s, r = req("POST", "/rest/v1/rpc/set_stops", {"p_postcard": P, "p_stops": stops}, token=TB); check("B: add places to A's postcard", s >= 400, r)
    s, r = req("POST", "/rest/v1/rpc/set_stops", {"p_postcard": P, "p_stops": stops}, token=TC); check("C: add places to A's postcard", s >= 400, r)
    s, r = req("POST", "/rest/v1/rpc/search_places", {"p_query": "lisbon"}, token=TC); check("friend C finds A's places", s == 200 and len(r) == 2, r)
    s, r = req("POST", "/rest/v1/rpc/search_places", {"p_query": "lisbon"}, token=TB); check("B: search finds nothing of A's", r == [], r)
    s, r = req("GET", "/rest/v1/stops", token=TB); check("B: read places via REST", r == [] or s >= 400, r)
    s, r = req("POST", "/rest/v1/stops", {"id": str(uuid.uuid4()), "postcard_id": P, "author_id": A, "position": 9, "name": "x", "category": "food", "lat": 0, "lng": 0, "visited_at": "2026-01-01"}, token=TB)
    check("B: insert a place directly", s >= 400, r)
    s, sid = req("POST", "/rest/v1/rpc/search_places", {"p_query": "time out"}, token=TC); sid = sid[0]["id"] if s == 200 and sid else None
    s, r = req("POST", "/rest/v1/rpc/save_stop", {"p_stop": sid, "p_saved": True}, token=TC); check("C saves A's place", s in (200, 204), r)
    s, r = req("POST", "/rest/v1/rpc/my_saved_stops", {}, token=TC); check("C's saved list has it", s == 200 and len(r) == 1 and r[0]["name"] == "Time Out Market", r)
    s, r = req("POST", "/rest/v1/rpc/save_stop", {"p_stop": sid, "p_saved": True}, token=TB); check("B: save A's place", s >= 400, r)
    s, r = req("GET", "/rest/v1/saved_stops", token=TA); check("A can't see who saved", r == [] or s >= 400, r)
    s, r = req("POST", "/rest/v1/rpc/search_places", {"p_query": "lisbon"}); check("anon: search places", s >= 400, r)
    # Signed out (publishable key only).
    s, r = req("GET", "/rest/v1/postcards"); check("anon: postcards", s >= 400 or r == [], r)
    s, r = req("GET", "/rest/v1/profiles"); check("anon: profiles", s >= 400 or r == [], r)
    s, r = req("POST", "/rest/v1/rpc/feed", {}); check("anon: feed", s >= 400, r)
    s, r = req("POST", "/rest/v1/rpc/username_available", {"p_username": "abc"}); check("anon: username probing", s >= 400, r)
    # Invites end to end, and blocking.
    s, tok = req("POST", "/rest/v1/rpc/create_invite", {}, token=TA); check("A creates invite", s == 200 and len(tok) == 64, tok)
    s, r = req("POST", "/rest/v1/rpc/redeem_invite", {"p_token": tok}, token=TB); check("B redeems invite", s == 200, r)
    s, r = req("POST", "/rest/v1/rpc/feed", {}, token=TB); check("B now sees A's postcard", s == 200 and len(r) == 1, r)
    s, r = req("POST", "/rest/v1/rpc/redeem_invite", {"p_token": tok}, token=TC); check("invite can't be reused", s >= 400, r)
    s, r = req("POST", "/rest/v1/rpc/block_user", {"p_other": B}, token=TA); check("A blocks B", s in (200, 204), r)
    s, r = req("POST", "/rest/v1/rpc/feed", {}, token=TB); check("B: feed empty after block", r == [], r)
    s, r = req("POST", "/storage/v1/object/sign/postcards", {"expiresIn": 60, "paths": [f"{A}/{P}/{PH}.jpg"]}, token=TB)
    check("B: no photo link after block", s >= 400 or not (r and r[0].get("signedURL")), r)
    # Account deletion really deletes (including the sign-in).
    s, paths = req("POST", "/rest/v1/rpc/delete_my_account_prepare", {}, token=TA)
    check("A lists own files", s == 200 and len(paths) == 2, paths)
    s, r = req("DELETE", "/storage/v1/object/postcards", {"prefixes": paths}, token=TA); check("A deletes own files", s == 200 and len(r) == 2, r)
    s, r = req("POST", "/rest/v1/rpc/delete_my_account", {}, token=TA); check("A deletes account", s in (200, 204), r)
    s, r = req("GET", f"/auth/v1/admin/users/{A}", token=SEC, key=SEC); check("A's sign-in is gone", s == 404, (s, r))
    r = sql(f"select (select count(*) from public.postcards where author_id='{A}') + (select count(*) from public.photos where author_id='{A}') + (select count(*) from public.profiles where id='{A}') as n")
    check("A's postcards, photos and profile are gone", r == [{"n": 0}], r)
    s, r = req("POST", "/rest/v1/rpc/feed", {}, token=TA); check("A's old token stops working", s >= 400 or r == [], (s, r))
    s, r = req("POST", "/auth/v1/token?grant_type=password", {"email": emailC, "password": "wrong-password-123"}); check("wrong password rejected", s >= 400, s)
finally:
    for u in users: cleanup(u)
print(f"---- {passed} passed, {failed} failed")
sys.exit(1 if failed else 0)
