"""Run the shipping HTTP handlers with an isolated temporary account database for UI regression."""
import argparse
import contextlib
import json
import os
import secrets
import sys
import time
import tempfile
import uuid
from http.server import ThreadingHTTPServer
from pathlib import Path

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--runner-env", type=Path, required=True)
    args = parser.parse_args()
    project = Path(__file__).resolve().parents[1]
    backend = project / "Backend"
    if not backend.is_dir():
        backend = project.parent.parent / "Luis_alg" / "server"
    backend = Path(os.environ.get("GUIGUI_BACKEND", backend)).expanduser()
    if not (backend / "server.py").is_file():
        parser.error("Set GUIGUI_BACKEND to the Luis_alg/server directory containing server.py")
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="guigui-account-fixture-") as directory:
        os.environ["GUIGUI_DB"] = str(Path(directory) / "accounts.db")
        sys.path.insert(0, str(backend))
        import identity
        import server
        import storage as db
        # Seed a pre-registration account; use the shipping migration to archive it.
        now = db.stamp()
        legacy, thread = str(uuid.uuid4()), str(uuid.uuid4())
        old_password, old_token = secrets.token_urlsafe(12), secrets.token_urlsafe(24)
        profile = dict(calendar="solar", year=2000, month=1, day=1, leap_month=False, hour_known=False,
                       birthplace="上海", gender="male", birth_timezone="Asia/Shanghai",
                       pillars=dict(year="己卯", month="丙子", day="戊午"))
        with contextlib.closing(db.conn()) as con, con:
            con.executescript(db.SCHEMA)
            con.execute("INSERT INTO accounts(id,username,password_digest,profile) VALUES(?,?,?,?)",
                        (legacy, "legacyChart", db.digest(old_password), json.dumps(profile)))
            con.execute("INSERT INTO sessions VALUES(?,?,?)", (db.token_hash(old_token), legacy, int(time.time()) + 3600))
            con.execute("INSERT INTO conversations VALUES(?,?,?,?,?)", (thread, legacy, "留档对话", now, now))
            for role, content in (("user", "合成测试提问"), ("assistant", "合成测试回答")):
                con.execute("INSERT INTO messages VALUES(?,?,?,?,?,?,?)",
                            (str(uuid.uuid4()), thread, str(uuid.uuid4()), role, content, "[]", now))
        db.initialize()
        env = dict(GUIGUI_STREAM_TEST_PORT=str(args.port), GUIGUI_ISOLATED_ACCOUNT_TEST="1",
                   GUIGUI_LOCAL_LEGACY_PASSWORD=old_password, GUIGUI_LOCAL_LEGACY_TOKEN=old_token,
                   GUIGUI_LOCAL_MANAGER_NAME="managerFixture",
                   GUIGUI_LOCAL_MANAGER_PASSWORD=secrets.token_urlsafe(18),
                   GUIGUI_LOCAL_MEMBER_PASSWORD=secrets.token_urlsafe(18))
        with contextlib.closing(db.conn()) as con:
            def create_user(name, number, secret):
                identity.register(con, dict(phone=number, username=name, password=secret, consent=True,
                                            privacy_version=identity.PRIVACY_VERSION), "127.0.0.1")
            create_user("readingQA", "13900000005", env["GUIGUI_LOCAL_MEMBER_PASSWORD"])
            identity.set_owner(con, dict(username=env["GUIGUI_LOCAL_MANAGER_NAME"], phone="13900000004",
                                         password=env["GUIGUI_LOCAL_MANAGER_PASSWORD"]))
        with ThreadingHTTPServer(("127.0.0.1", args.port), server.Handler) as httpd:
            args.runner_env.write_text(json.dumps(env))
            httpd.serve_forever()

if __name__ == "__main__":
    main()
