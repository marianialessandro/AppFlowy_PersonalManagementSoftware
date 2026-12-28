#!/usr/bin/env python3
"""Configure local access for the Finance dashboard, movements, and categories."""

import argparse
import json
from pathlib import Path
import stat
import subprocess
import tempfile


USERNAME = "appflowy_finance_dashboard"
ACCOUNT = f"'{USERNAME}'@'127.0.0.1'"
DEFAULT_CONFIG = Path.home() / "Library/Application Support/com.appflowy.appflowy.flutter.finance/finance-mysql.json"


def mysql(connection, query, *, user, option_file=None):
    defaults = f"--defaults-file={option_file}" if option_file else "--no-defaults"
    command = ["mysql", defaults, "--no-login-paths", *connection, f"--user={user}", "--batch", "--raw", "--skip-column-names", "--connect-timeout=5"]
    result = subprocess.run(command, input=query, text=True, capture_output=True, check=False)
    if result.returncode:
        raise SystemExit(result.stderr.strip())
    return result.stdout.strip()


def save_config(path, config):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as secret:
        json.dump(config, secret)
    Path(secret.name).replace(path)


def setup(socket, config_path):
    admin = ["--protocol=SOCKET", f"--socket={socket}"]
    port, data_dir, ca_file = mysql(admin, "SELECT @@port, @@datadir, @@ssl_ca;", user="root").split("\t")
    certificate = Path(data_dir) / ca_file
    if not certificate.is_file():
        raise SystemExit("The local MySQL instance needs a readable TLS CA certificate.")
    schema = Path(__file__).with_name("finance-mysql-schema.sql")
    columns = mysql(admin, "SELECT column_name FROM information_schema.columns WHERE table_schema = 'appflowy_finance' AND table_name = 'movement';", user="root").splitlines()
    additions = {"edit_version": "BIGINT NOT NULL DEFAULT 0", "deleted_at": "DATETIME(6)"}
    missing = [f"ADD COLUMN {name} {definition}" for name, definition in additions.items() if name not in columns]
    if columns and missing:
        mysql(admin, "ALTER TABLE appflowy_finance.movement " + ", ".join(missing) + ";", user="root")
    mysql(admin, schema.read_text(), user="root")

    if config_path.is_file():
        if stat.S_IMODE(config_path.stat().st_mode) != 0o600:
            raise SystemExit("The Finance configuration needs permissions 0600.")
        config = json.loads(config_path.read_text())
        if config["username"] != USERNAME:
            raise SystemExit("The Finance configuration points to a different account.")
    else:
        existing = mysql(admin, f"SELECT 1 FROM mysql.user WHERE user = '{USERNAME}' AND host = '127.0.0.1';", user="root")
        if existing:
            raise SystemExit("The Finance MySQL account already exists. Restore its local configuration to reuse it.")
        fields = mysql(admin, f"CREATE USER {ACCOUNT} IDENTIFIED BY RANDOM PASSWORD REQUIRE SSL;", user="root").split("\t")
        config = {"username": USERNAME, "password": fields[2], "port": int(port), "ssl_ca": str(certificate)}
        save_config(config_path, config)

    for table in ("movement", "category", "account"):
        mysql(admin, f"GRANT SELECT ON appflowy_finance.{table} TO {ACCOUNT};", user="root")
    investments = (
        "instrument", "portfolio_position", "portfolio_target", "security_price", "security_purchase",
        "security_execution", "investment_plan", "plan_installment", "plan_execution", "plan_installment_result",
        "net_worth", "net_worth_snapshot",
    )
    for table in investments:
        mysql(admin, f"GRANT SELECT ON appflowy_finance.{table} TO {ACCOUNT};", user="root")
    mysql(admin, f"GRANT INSERT (name, direction) ON appflowy_finance.category TO {ACCOUNT};", user="root")
    mysql(admin, f"GRANT SELECT, INSERT (month_start, category_id, amount_eur), UPDATE (amount_eur), DELETE ON appflowy_finance.category_budget TO {ACCOUNT};", user="root")
    editable = "booked_on, description, category_id, amount_eur, account_id, kind, status, is_savings_transfer, notes"
    mysql(admin, f"GRANT INSERT ({editable}), UPDATE ({editable}, edit_version, deleted_at) ON appflowy_finance.movement TO {ACCOUNT};", user="root")

    connection = ["--protocol=TCP", "--host=127.0.0.1", f"--port={port}", "--ssl-mode=VERIFY_CA", f"--ssl-ca={certificate}"]
    with tempfile.TemporaryDirectory() as temporary:
        credentials = Path(temporary) / "mysql.cnf"
        credentials.touch(mode=0o600)
        credentials.write_text("[client]\npassword=" + json.dumps(config["password"]) + "\n")
        count = mysql(connection, "SELECT COUNT(*) FROM appflowy_finance.movement;", user=USERNAME, option_file=credentials)
    config.update(port=int(port), ssl_ca=str(certificate))
    save_config(config_path, config)
    print(f"Finance MySQL connection verified with {count} movements.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--socket", default="/tmp/mysql.sock", help="Local MySQL Unix socket.")
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG, help="Local Finance configuration file.")
    options = parser.parse_args()
    setup(options.socket, options.config.expanduser())


if __name__ == "__main__":
    main()
