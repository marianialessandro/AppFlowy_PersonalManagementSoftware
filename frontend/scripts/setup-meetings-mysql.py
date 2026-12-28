#!/usr/bin/env python3
import argparse
import json
import stat
import subprocess
import tempfile
from pathlib import Path


DATABASE = "appflowy_meetings"
USERNAME = "appflowy_meetings"
ACCOUNT = f"'{USERNAME}'@'localhost'"
DEFAULT_CONFIG = Path.home() / "Library/Application Support/com.appflowy.appflowy.flutter/meetings-mysql.json"


def mysql(client, connection, sql, *, user, option_file=None, database=None):
    defaults = f"--defaults-file={option_file}" if option_file else "--no-defaults"
    command = [client, defaults, "--no-login-paths", *connection, f"--user={user}", "--batch", "--raw", "--skip-column-names", "--connect-timeout=5"]
    if database:
        command.append(f"--database={database}")
    result = subprocess.run(command, input=sql, text=True, capture_output=True, check=False)
    if result.returncode:
        raise SystemExit(result.stderr.strip())
    return result.stdout.strip()


def verify(client, config):
    connection = ["--protocol=TCP", "--host=127.0.0.1", f"--port={config['port']}", "--ssl-mode=VERIFY_CA", f"--ssl-ca={config['ssl_ca']}"]
    with tempfile.TemporaryDirectory() as temporary:
        credentials = Path(temporary) / "mysql.cnf"
        credentials.touch(mode=0o600)
        credentials.write_text("[client]\npassword=" + json.dumps(config["password"]) + "\n")
        return mysql(client, connection, "SELECT CURRENT_USER(), DATABASE(), VERSION();", user=USERNAME, database=DATABASE, option_file=credentials)


def save_config(config_path, config):
    config_path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=config_path.parent, delete=False) as secret:
        json.dump(config, secret)
    Path(secret.name).replace(config_path)


def migrate_contexts(admin, legacy_context):
    column = admin("SELECT IS_NULLABLE FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = 'meetings' AND column_name = 'context_id';", database=DATABASE)
    if column == "NO":
        return

    condition = "WHERE context_id IS NULL" if column else ""
    unassigned = int(admin(f"SELECT COUNT(*) FROM meetings {condition};", database=DATABASE))
    if unassigned and not (legacy_context and legacy_context.strip()):
        raise SystemExit("Pass --legacy-context to assign a root context to the existing meetings.")
    if not column:
        admin("ALTER TABLE meetings ADD COLUMN context_id BIGINT NULL AFTER source_id, ADD CONSTRAINT meetings_context_fk FOREIGN KEY (context_id) REFERENCES meeting_contexts (id);", database=DATABASE)
    if unassigned:
        name = f"CONVERT(X'{legacy_context.strip().encode('utf-8').hex()}' USING utf8mb4)"
        admin(f"""
            START TRANSACTION;
            INSERT INTO meeting_contexts (name) VALUES ({name})
            ON DUPLICATE KEY UPDATE id = LAST_INSERT_ID(id);
            SET @root = LAST_INSERT_ID();
            INSERT INTO meeting_contexts (parent_id, name)
            SELECT DISTINCT @root, project FROM meetings WHERE context_id IS NULL AND project <> ''
            ON DUPLICATE KEY UPDATE id = meeting_contexts.id;
            UPDATE meetings m
            LEFT JOIN meeting_contexts child ON child.parent_id = @root AND child.name = m.project
            SET m.context_id = COALESCE(child.id, @root)
            WHERE m.context_id IS NULL;
            COMMIT;
        """, database=DATABASE)
    admin("ALTER TABLE meetings MODIFY COLUMN context_id BIGINT NOT NULL;", database=DATABASE)


def migrate_participants(admin):
    index = admin("SELECT COUNT(*) FROM information_schema.statistics WHERE table_schema = DATABASE() AND table_name = 'participants' AND index_name = 'participants_name';", database=DATABASE)
    if not int(index):
        admin("ALTER TABLE participants ADD UNIQUE KEY participants_name (name);", database=DATABASE)
    admin("""
        CREATE TEMPORARY TABLE legacy_meeting_participants AS
        SELECT DISTINCT m.id AS meeting_id, TRIM(item.name) AS name
        FROM meetings m
        CROSS JOIN JSON_TABLE(CONCAT('[', REPLACE(JSON_QUOTE(m.participants), ';', '","'), ']'), '$[*]' COLUMNS (name VARCHAR(255) PATH '$')) item
        WHERE TRIM(item.name) <> '' AND LOWER(TRIM(item.name)) NOT IN ('area it jevis', 'cda', 'it');

        START TRANSACTION;
        INSERT INTO participants (name)
        SELECT DISTINCT legacy.name FROM legacy_meeting_participants legacy
        LEFT JOIN participants person ON person.name = legacy.name
        WHERE person.id IS NULL;

        INSERT INTO meeting_participants (meeting_id, participant_id)
        SELECT legacy.meeting_id, person.id FROM legacy_meeting_participants legacy
        JOIN participants person ON person.name = legacy.name
        LEFT JOIN meeting_participants linked ON linked.meeting_id = legacy.meeting_id AND linked.participant_id = person.id
        WHERE linked.meeting_id IS NULL;
        COMMIT;
    """, database=DATABASE)


def setup(client, socket, config_path, legacy_context):
    schema = Path(__file__).with_name("meetings-mysql-schema.sql").read_text()

    def admin(sql, database=None):
        return mysql(client, ["--protocol=SOCKET", f"--socket={socket}"], sql, user="root", database=database)

    port, data_directory, ssl_ca = admin("SELECT @@port, @@datadir, @@ssl_ca;").split("\t")
    certificate = Path(data_directory) / ssl_ca
    if not ssl_ca or ssl_ca == "NULL" or not certificate.is_file():
        raise SystemExit("MySQL must have a readable TLS CA certificate for the application connection.")
    tls_settings = {"port": int(port), "ssl_ca": str(certificate)}

    if config_path.is_file():
        if stat.S_IMODE(config_path.stat().st_mode) != 0o600:
            raise SystemExit("The existing MySQL configuration must have permissions 0600.")
        config = json.loads(config_path.read_text())
        if config["socket"] != socket or config["database"] != DATABASE or config["username"] != USERNAME:
            raise SystemExit("The existing MySQL configuration points to a different instance.")
    else:
        existing_account = admin(f"SELECT 1 FROM mysql.user WHERE user = '{USERNAME}' AND host = 'localhost';")
        if existing_account:
            raise SystemExit("The MySQL account already exists. Restore its local configuration to reuse it.")
        fields = admin(f"CREATE USER {ACCOUNT} IDENTIFIED BY RANDOM PASSWORD;").split("\t")
        config = {"socket": socket, "database": DATABASE, "username": USERNAME, "password": fields[2]}
        save_config(config_path, {**config, **tls_settings})

    admin(f"CREATE DATABASE IF NOT EXISTS `{DATABASE}` CHARACTER SET utf8mb4;")
    admin(schema, database=DATABASE)
    migrate_contexts(admin, legacy_context)
    if not int(admin("SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'meeting_views' AND COLUMN_NAME = 'view_options';", database=DATABASE)):
        admin("ALTER TABLE meeting_views ADD COLUMN view_options JSON;", database=DATABASE)
    migrate_participants(admin)
    admin(f"GRANT SELECT, INSERT, UPDATE ON `{DATABASE}`.* TO {ACCOUNT};")
    admin(f"GRANT DELETE ON `{DATABASE}`.meeting_participants TO {ACCOUNT};")
    admin(f"GRANT DELETE ON `{DATABASE}`.context_participants TO {ACCOUNT};")
    admin(f"GRANT DELETE ON `{DATABASE}`.meeting_views TO {ACCOUNT};")
    config.update(tls_settings)
    print(verify(client, config))
    save_config(config_path, config)


def main():
    parser = argparse.ArgumentParser(description="Provision the local MySQL database used by AppFlowy Meetings.")
    parser.add_argument("--mysql", default="mysql", help="Path to the MySQL client")
    parser.add_argument("--socket", default="/tmp/mysql.sock", help="MySQL Unix socket")
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG, help="Local application configuration file")
    parser.add_argument("--legacy-context", help="Root to assign existing meetings during upgrade, with each project used as a child context")
    options = parser.parse_args()
    setup(options.mysql, options.socket, options.config.expanduser(), options.legacy_context)


if __name__ == "__main__":
    main()
