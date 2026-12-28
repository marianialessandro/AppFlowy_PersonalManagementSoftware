#!/usr/bin/env python3
"""Load an initial Budgeting snapshot into the local AppFlowy Finance schema."""

import argparse
from collections import Counter, defaultdict
from datetime import date, datetime, time, timedelta, timezone
from decimal import Decimal
import json
from pathlib import Path
import re
import subprocess
from zoneinfo import ZoneInfo


DATABASE = "appflowy_finance"
EPOCH = datetime(1899, 12, 30)
KINDS = {"Spesa": "expense", "Entrata": "income", "Rimborso": "refund", "Trasferimento": "transfer", "Entrata in natura": "in_kind_income"}
STATUSES = {"Confermato": "confirmed", "Stimato": "estimated", "Previsto": "planned", "Da riconciliare": "unreconciled", "Escluso": "excluded"}
TABS = {"Dashboard", "Movimenti", "Categorie", "Settimanale", "Mensile", "Quote 2027", "Incassi quote", "2026", "Movimenti BPM 09-15 nov", "Patrimonio", "Storico patrimonio", "Dati Dashboard", "Piano 60-40", "Dettaglio PayPal", "Dettaglio BPM", "Acquisti ETF"}


def cell(row, column):
    index = ord(column) - ord("A")
    value = row[index] if index < len(row) else None
    return None if value == "" else value


def text(value):
    return str(value).strip() or None if value is not None else None


def number(value):
    return Decimal(str(value)) if isinstance(value, (int, float, Decimal)) and not isinstance(value, bool) else None


def day(value):
    if number(value) is not None:
        return (EPOCH + timedelta(days=int(value))).date()
    if isinstance(value, str):
        for pattern in ("%d/%m/%Y", "%Y-%m-%d"):
            try:
                return datetime.strptime(value, pattern).date()
            except ValueError:
                continue
    return None


def sql(value):
    if value is None:
        return "NULL"
    if isinstance(value, bool):
        return "1" if value else "0"
    if isinstance(value, (int, Decimal)):
        return str(value)
    if isinstance(value, (date, datetime, time)):
        value = value.isoformat()
    raw = value.encode("utf-8").hex()
    return f"CONVERT(X'{raw}' USING utf8mb4)"


class Import:
    def __init__(self):
        self.data = defaultdict(list)
        self.lookup = {}

    def add(self, table, **fields):
        self.data[table].append(fields)

    def new(self, table, **fields):
        identifier = len(self.data[table]) + 1
        self.add(table, id=identifier, **fields)
        return identifier

    def dimension(self, table, **fields):
        key = (table, tuple(fields.items()))
        if key not in self.lookup:
            self.lookup[key] = self.new(table, **fields)
        return self.lookup[key]

    def issue(self, source, code, detail):
        self.add("import_issue", source_row_id=source, code=code, detail=detail)

    def statements(self):
        for table, rows in self.data.items():
            for offset in range(0, len(rows), 100):
                group = rows[offset:offset + 100]
                columns = list(dict.fromkeys(column for row in group for column in row))
                names = ", ".join(f"`{column}`" for column in columns)
                values = ",\n".join("(" + ", ".join(sql(row.get(column)) for column in columns) + ")" for row in group)
                yield f"INSERT INTO `{table}` ({names}) VALUES\n{values};"


def stage(snapshot, load, spreadsheet_id):
    tabs = {}
    chunks = [json.loads(file.read_text()) for file in sorted(snapshot.glob("*.json"))]
    for chunk in sorted(chunks, key=lambda item: (item["gid"], item["start"])):
        title = chunk["title"]
        gid = chunk["gid"]
        if title not in tabs:
            load.add("import_sheet", spreadsheet_id=spreadsheet_id, gid=gid, workbook_title="Budgeting", tab_title=title)
            tabs[title] = {}
        values = chunk["values"]
        formulas = chunk["formulas"]
        for offset in range(max(len(values), len(formulas))):
            row_number = chunk["start"] + offset
            row = values[offset] if offset < len(values) else []
            row_formulas = formulas[offset] if offset < len(formulas) else {}
            cells = {chr(65 + index): {"value": value} for index, value in enumerate(row) if value is not None and value != ""}
            for index, formula in row_formulas.items():
                cells.setdefault(chr(65 + int(index)), {})["formula"] = formula
            if cells:
                cells_json = json.dumps(cells, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
                source = load.new("import_sheet_row", batch_id=1, spreadsheet_id=spreadsheet_id, gid=gid, source_row_number=row_number, cells=cells_json)
                if row_number in tabs[title]:
                    raise ValueError(f"Overlapping source chunks for {title}, row {row_number}.")
                tabs[title][row_number] = (source, row)
    if set(tabs) != TABS:
        raise ValueError("The snapshot must contain all 16 Budgeting tabs.")
    return tabs


def account(load, name):
    return load.dimension("account", name=name, currency="EUR") if name else None


def ledger(load, tabs):
    for index, (source, row) in tabs["Categorie"].items():
        if index < 6:
            continue
        for direction, column in (("expense", "A"), ("income", "H")):
            label = text(cell(row, column))
            if label and label.casefold() not in {"totale", "non assegnato / fuori elenco"} and not label.startswith(("Saldo", "I movimenti")):
                load.dimension("category", direction=direction, name=label)
    movements = {}
    for i, (source, row) in tabs["Movimenti"].items():
        if i == 1 or not day(cell(row, "A")):
            continue
        booked = day(cell(row, "A"))
        label = text(cell(row, "B"))
        kind = KINDS.get(cell(row, "F"))
        status = STATUSES.get(cell(row, "G"))
        amount = number(cell(row, "D"))
        if not kind or not status or amount is None or label is None:
            load.issue(source, "incomplete_movement", "Data, importo, descrizione, tipo o stato richiede verifica.")
            continue
        category_name = text(cell(row, "C"))
        direction = {"expense": "expense", "refund": "expense", "income": "income"}.get(kind, "other")
        category = load.dimension("category", direction=direction, name=category_name) if category_name else None
        name = text(cell(row, "E"))
        savings = kind == "transfer" and "risparmio" in f"{label} {category_name}".casefold() and "trade republic" in f"{label} {name}".casefold()
        identifier = load.new("movement", booked_on=booked, description=label, category_id=category, amount_eur=amount, account_id=account(load, name), kind=kind, status=status, is_savings_transfer=savings, notes=text(cell(row, "H")))
        load.add("movement_source", movement_id=identifier, source_row_id=source)
        movements[i] = (identifier, booked, amount, name, label, kind)
    return movements


def reconcile(load, tabs, movements):
    bpm = {}
    for i, (source, row) in tabs["Dettaglio BPM"].items():
        if i == 1:
            continue
        amount = number(cell(row, "D"))
        reference = cell(row, "L")
        movement = movements.get(reference)
        label = text(cell(row, "C"))
        booked = day(cell(row, "A"))
        value = day(cell(row, "B"))
        verified = movement and movement[2:5] == (amount, "Banco BPM", label)
        if not booked and verified and amount is not None:
            booked = movement[1]
            load.issue(source, "bpm_date_from_ledger", "Data contabile assente nell’estratto. Usata la data del movimento con puntatore, conto, descrizione e importo coincidenti.")
        if not booked or amount is None:
            load.issue(source, "incomplete_bpm_line", "Data o importo dell’estratto BPM non risolto.")
            continue
        sid = load.new("statement_line", provider="bpm", account_id=account(load, "Banco BPM"), booked_on=booked, value_on=value, description=label, provider_status=text(cell(row, "G")), currency="EUR", net_amount=amount, consolidated_category=text(cell(row, "E")), consolidated_kind=text(cell(row, "F")), external_reference=text(cell(row, "I")), underlying_payment_category=text(cell(row, "N")), underlying_payment_id=text(cell(row, "O")), reconciliation_note=text(cell(row, "J")), notes=text(cell(row, "M")))
        load.add("statement_line_source", statement_line_id=sid, source_row_id=source, statement_row_reference=text(cell(row, "K")))
        if verified and movement[1] in (booked, value):
            load.add("statement_reconciliation", statement_line_id=sid, movement_id=movement[0], allocated_eur=amount, note="Puntatore Movimenti verificato con conto, importo, descrizione e data contabile o valuta.")
            bpm[reference] = (sid, cell(row, "I"), cell(row, "P"), cell(row, "O"), booked, amount, label)
        else:
            load.issue(source, "unverified_bpm_reference", "Puntatore a Movimenti da verificare.")

    paypal_by_csv = {}
    for i, (source, row) in tabs["Dettaglio PayPal"].items():
        if i == 1:
            continue
        booked = day(cell(row, "A"))
        currency = text(cell(row, "F"))
        if not booked or not currency:
            load.issue(source, "incomplete_paypal_line", "Data o valuta PayPal mancante.")
            continue
        amount = number(cell(row, "I"))
        source_time = text(cell(row, "B"))
        booked_time = time.fromisoformat(source_time) if source_time else None
        txn = text(cell(row, "L"))
        ref = text(cell(row, "M"))
        csv = cell(row, "U")
        included = {"sì": True, "si": True, "no": False}.get(str(cell(row, "Q")).casefold())
        sid = load.new("statement_line", provider="paypal", account_id=account(load, "PayPal"), booked_on=booked, booked_time=booked_time, counterparty=text(cell(row, "C")), provider_type=text(cell(row, "D")), provider_status=text(cell(row, "E")), currency=currency, gross_amount=number(cell(row, "G")), fee_amount=number(cell(row, "H")), net_amount=amount, statement_balance=number(cell(row, "J")), balance_impact=text(cell(row, "K")), external_id=txn, external_reference=ref, subject_message=text(cell(row, "N")), consolidated_category=text(cell(row, "O")), consolidated_kind=text(cell(row, "P")), in_budget=included, reconciliation_note=text(cell(row, "S")), notes=text(cell(row, "T")))
        load.add("statement_line_source", statement_line_id=sid, source_row_id=source, statement_row_reference=text(csv))
        paypal_by_csv[csv] = (sid, txn, source)
        movement_row = cell(row, "V")
        movement = movements.get(movement_row)
        if movement and currency == "EUR" and movement[1:4] == (booked, amount, "PayPal"):
            load.add("statement_reconciliation", statement_line_id=sid, movement_id=movement[0], allocated_eur=amount, note="Puntatore Movimenti verificato con data, conto e importo netto.")
        elif movement_row is not None:
            load.issue(source, "unverified_paypal_ledger_reference", "Puntatore a Movimenti da verificare.")
        bpm_row = cell(row, "R")
        bank = bpm.get(bpm_row)
        if bank and (bank[1] == csv or (txn and bank[3] == txn)):
            load.add("statement_line_link", statement_line_id=sid, related_line_id=bank[0], relationship="bpm_settlement")
        elif bpm_row is not None:
            load.issue(source, "unverified_paypal_bpm_reference", "Riferimento BPM non confermato dal numero CSV o dall’identificativo PayPal.")

    for sid, _, csv, external_id, *_ in bpm.values():
        paypal = paypal_by_csv.get(csv)
        if paypal and external_id and paypal[1] == external_id:
            load.add("statement_line_link", statement_line_id=sid, related_line_id=paypal[0], relationship="underlying_payment")

    for i, (source, row) in tabs["Movimenti BPM 09-15 nov"].items():
        if i == 1:
            continue
        primary = (day(cell(row, "A")), number(cell(row, "C")), text(cell(row, "B")))
        matches = [line[0] for line in bpm.values() if line[4:7] == primary]
        if len(matches) == 1:
            load.add("statement_line_source", statement_line_id=matches[0], source_row_id=source)
        else:
            load.issue(source, "historical_bpm_match_pending", "Riga storica archiviata. Corrispondenza univoca con l’estratto BPM da confermare.")


def budget_and_subscriptions(load, tabs):
    for title, granularity in (("Settimanale", "weekly"), ("Mensile", "monthly")):
        for i, (source, row) in tabs[title].items():
            start, end = day(cell(row, "A")), day(cell(row, "B"))
            if start and end:
                load.add("budget_period", granularity=granularity, starts_on=start, ends_on=end, expense_budget_eur=number(cell(row, "L")), historical_base_eur=number(cell(row, "N")) if granularity == "weekly" else None, notes=text(cell(row, "T")), source_row_id=source)

    _, selectors = tabs["Dashboard"][2]
    _, status = tabs["Dashboard"][3]
    _, custom = tabs["Dashboard"][4]
    _, categories = tabs["Categorie"][2]
    filter_account = text(cell(status, "C"))
    load.add("dashboard_preference", id=1, period_label=text(cell(selectors, "K")), custom_from=day(cell(custom, "C")), custom_to=day(cell(custom, "G")), account_id=account(load, filter_account) if filter_account != "Tutti i conti" else None, confirmed_only=cell(status, "K") == "Solo confermati", category_from=day(cell(categories, "B")), category_to=day(cell(categories, "E")))

    members = {}
    for i, (source, row) in tabs["Quote 2027"].items():
        subscription, participant = text(cell(row, "A")), cell(row, "B")
        share = number(cell(row, "C"))
        if i == 1 or not subscription or not isinstance(participant, str) or share is None:
            continue
        sub = load.dimension("subscription", name=subscription)
        member = load.dimension("subscription_member", subscription_id=sub, participant_label=participant)
        members[(subscription, participant)] = member
        status = text(cell(row, "F"))
        load.add("subscription_term", member_id=member, year_number=2027, monthly_share_eur=share, initially_covered_through=day(cell(row, "E")), initial_status=status, is_own_share=status == "Quota propria", source_row_id=source)

    for i, (source, row) in tabs["Incassi quote"].items():
        if i == 1 or not any(cell(row, c) is not None for c in "ABCD"):
            continue
        member = members.get((text(cell(row, "B")), text(cell(row, "C"))))
        amount = number(cell(row, "D"))
        if member is None or amount is None:
            load.issue(source, "incomplete_subscription_receipt", "Partecipante o importo dell’incasso da verificare.")
            continue
        registered = cell(row, "I")
        load.add("subscription_receipt", member_id=member, received_on=day(cell(row, "A")), amount_eur=amount, from_month=day(cell(row, "E")), through_month=day(cell(row, "F")), coverage=text(cell(row, "G")), notes=text(cell(row, "H")), recorded_in_movements=registered if isinstance(registered, bool) else None, source_row_id=source)


def investments(load, tabs, movements):
    broker = account(load, "Trade Republic")
    instruments = set()

    def instrument(isin, name, ticker=None, provider=None):
        if isin not in instruments:
            load.add("instrument", isin=isin, name=name, ticker=ticker, price_source=provider)
            instruments.add(isin)

    for i, (source, row) in tabs["Patrimonio"].items():
        code = text(cell(row, "B"))
        if i < 14 or not code or not re.fullmatch(r"[A-Z]{2}[A-Z0-9]{9}[0-9]", code):
            continue
        provider = text(cell(row, "J"))
        instrument(code, text(cell(row, "A")), text(cell(row, "C")), provider)
        target = number(cell(row, "L"))
        if target is not None:
            load.add("portfolio_target", account_id=broker, isin=code, target_weight=target)
        quote, serial = number(cell(row, "G")), number(cell(row, "P"))
        if quote is not None and serial is not None and provider:
            local = (EPOCH + timedelta(seconds=round(float(serial) * 86400))).replace(tzinfo=ZoneInfo("Europe/Rome"))
            priced_at = local.astimezone(timezone.utc).replace(tzinfo=None)
            load.add("security_price", isin=code, priced_at=priced_at, provider=provider, price_eur=quote, raw_quote=text(cell(row, "O")))

    purchases = {}
    for i, (source, row) in tabs["Acquisti ETF"].items():
        booked = day(cell(row, "A"))
        label = text(cell(row, "C"))
        if i < 3 or not booked or not label:
            continue
        code, note = text(cell(row, "B")), text(cell(row, "H"))
        if code:
            instrument(code, label, label)
        capital, fee, outlay = (number(cell(row, c)) for c in "DEI")
        kind = "bonus" if "bonus" in (note or "").casefold() else "purchase"
        matching = [m[0] for m in movements.values() if outlay and m[1:4] == (booked, -outlay, "Trade Republic") and m[5] == "transfer" and label.casefold() in m[4].casefold()]
        movement_id = matching[0] if len(matching) == 1 else None
        pid = load.new("security_purchase", account_id=broker, isin=code, instrument_label=label, executed_on=booked, kind=kind, capital_eur=capital, fee_eur=fee, recorded_outlay_eur=outlay, quantity=number(cell(row, "F")), capital_movement_id=movement_id, source_reference=note, source_row_id=source)
        purchases[pid] = (code, booked, capital, fee)
        if not code:
            load.issue(source, "instrument_isin_missing", "Acquisto importato con l’etichetta originale. ISIN da confermare.")

    for i, (source, row) in tabs["Storico patrimonio"].items():
        observed = day(cell(row, "A"))
        if observed:
            fields = ("bpm_eur", "cash_and_other_eur", "broker_cash_eur", "securities_eur", "liabilities_eur", "confirmed_receivables_eur")
            values = {field: number(cell(row, c)) for field, c in zip(fields, "BCDEFG")}
            load.new("net_worth_snapshot", observed_on=observed, notes=text(cell(row, "K")), source_row_id=source, **values)

    plan = tabs["Piano 60-40"]
    _, options = plan[2]
    plan_id = load.new("investment_plan", account_id=broker, name="Piano 60-40", monthly_contribution_eur=number(cell(options, "F")), fee_per_order_eur=number(cell(options, "H")))
    for name, column in (("Azionario", "B"), ("Obbligazionario", "D")):
        load.add("investment_plan_component", plan_id=plan_id, component=name, target_weight=number(cell(options, column)))
    for i, (source, row) in plan.items():
        booked, component = day(cell(row, "A")), cell(row, "B")
        if not booked or component not in {"Azionario", "Obbligazionario"}:
            continue
        ticker, _, code = (text(cell(row, "C")) or "").partition(" · ")
        if code:
            instrument(code, ticker, ticker)
        iid = load.new("plan_installment", plan_id=plan_id, component=component, isin=code or None, planned_on=booked, planned_capital_eur=number(cell(row, "D")), planned_fee_eur=number(cell(row, "E")), notes=text(cell(row, "I")), source_row_id=source)
        if cell(row, "F") == "Eseguito":
            actual = (code, booked, number(cell(row, "G")), number(cell(row, "H")))
            matched = [pid for pid, row in purchases.items() if row == actual]
            if len(matched) == 1:
                load.add("plan_execution", installment_id=iid, purchase_id=matched[0])
            else:
                load.issue(source, "plan_execution_reference_pending", "Rata segnata come eseguita. Collegamento univoco a un acquisto da verificare.")


def mysql(socket, query):
    client = ["mysql", "--no-defaults", "--no-login-paths", "--protocol=SOCKET", f"--socket={socket}", "--user=root", f"--database={DATABASE}", "--batch", "--skip-column-names"]
    result = subprocess.run(client, input=query, text=True, capture_output=True, check=False)
    if result.returncode:
        # MySQL error messages may include values from the private workbook.
        diagnostic = re.search(r"ERROR \d+(?: \([A-Z0-9]+\))?(?: at line \d+)?", result.stderr)
        raise SystemExit(diagnostic.group(0) if diagnostic else "MySQL import failed.")
    return result.stdout.strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("snapshot", type=Path, help="Directory containing the Budgeting tab snapshots.")
    parser.add_argument("--spreadsheet-id", required=True, help="Original Google Sheets ID.")
    parser.add_argument("--revision", required=True, help="Drive modified time for the extracted snapshot, in ISO 8601.")
    parser.add_argument("--socket", default="/tmp/mysql.sock", help="Local MySQL Unix socket.")
    args = parser.parse_args()
    revision = datetime.fromisoformat(args.revision).astimezone(timezone.utc)
    snapshot_key = f"{args.spreadsheet_id}:{revision.isoformat()}"
    existing = mysql(args.socket, "SELECT snapshot_key FROM import_batch ORDER BY id;")
    if existing:
        if existing == snapshot_key:
            print("This snapshot is already present.")
            return
        raise SystemExit("Finance already contains a different snapshot. Reconcile against that snapshot before importing another.")
    load = Import()
    load.add("import_batch", id=1, snapshot_key=snapshot_key, captured_at=datetime.now(timezone.utc).replace(tzinfo=None))
    tabs = stage(args.snapshot, load, args.spreadsheet_id)
    movements = ledger(load, tabs)
    reconcile(load, tabs, movements)
    budget_and_subscriptions(load, tabs)
    investments(load, tabs, movements)
    transaction = "\n".join(["SET time_zone = '+00:00';", "START TRANSACTION;", *load.statements(), "COMMIT;"])
    print(mysql(args.socket, transaction), end="")
    counts = {table: len(rows) for table, rows in load.data.items()}
    for table in sorted(counts):
        print(f"{table}: {counts[table]}")
    for code, count in sorted(Counter(row["code"] for row in load.data["import_issue"]).items()):
        print(f"Review {code}: {count}")


if __name__ == "__main__":
    main()
