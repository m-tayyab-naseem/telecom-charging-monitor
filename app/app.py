"""
Telecom Charging Monitor - simulated charging API

Endpoints
  GET  /health               -> is the app and DB up?
  GET  /balance/<msisdn>     -> subscriber balance
  POST /charge               -> charge a subscriber for VOICE / SMS / DATA
  GET  /transactions/<id>    -> look up one transaction
  POST /recharge             -> top up prepaid credit
  GET  /metrics              -> Prometheus metrics (scraped every 15 s)

Transaction statuses
  SUCCESS   charged OK
  REJECTED  refused by business rules (unknown number, suspended, no balance)
  FAILED    system problem (simulated upstream timeout, DB error)
  PENDING   waiting on a (simulated) upstream system; escalated by the ops team
"""
import logging
import os
import random
import time
from decimal import Decimal
from logging.handlers import WatchedFileHandler

import pymysql
from dotenv import load_dotenv
from flask import Flask, Response, g, jsonify, request
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Gauge, Histogram, generate_latest

load_dotenv()

RATES = {"VOICE": Decimal("1.50"), "SMS": Decimal("0.50"), "DATA": Decimal("0.10")}
FAILURE_RATE = float(os.getenv("FAILURE_RATE", "0.05"))
PENDING_RATE = float(os.getenv("PENDING_RATE", "0.05"))
LOG_DIR = os.getenv("LOG_DIR", "./logs")

# ---------- logging: one key=value line per event, easy to grep/awk ----------
os.makedirs(LOG_DIR, exist_ok=True)
logger = logging.getLogger("charging")
logger.setLevel(logging.INFO)
_fmt = logging.Formatter("%(asctime)s %(levelname)s %(message)s")
# WatchedFileHandler reopens the file after logrotate moves it
_file = WatchedFileHandler(os.path.join(LOG_DIR, "app.log"))
_file.setFormatter(_fmt)
_console = logging.StreamHandler()
_console.setFormatter(_fmt)
logger.addHandler(_file)
logger.addHandler(_console)


# ---------- Prometheus metrics ----------
# Labels split a metric into series. Keep them LOW-cardinality: a few fixed values
# each. NEVER use msisdn or txn_id as a label - millions of series would kill Prometheus.
REQUESTS = Counter("charging_requests_total", "Charging/recharge requests by outcome",
                   ["event", "service", "status", "reason"])
LATENCY = Histogram("charging_request_duration_seconds", "HTTP request duration", ["endpoint"],
                    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5))
DB_UP = Gauge("charging_db_up", "1 if the last database connection attempt succeeded, else 0")


def log_event(level, **fields):
    """Write fields as key=value (missing values become '-') and count the outcome."""
    logger.log(level, " ".join(f"{k}={'-' if v in (None, '') else v}" for k, v in fields.items()))
    if fields.get("event") in ("charge", "recharge"):
        REQUESTS.labels(event=fields["event"], service=fields.get("service") or "-",
                        status=fields.get("status") or "-", reason=fields.get("reason") or "-").inc()


def get_db():
    try:
        conn = _connect()
    except pymysql.MySQLError:
        DB_UP.set(0)
        raise
    DB_UP.set(1)
    return conn


def _connect():
    return pymysql.connect(
        host=os.getenv("DB_HOST", "127.0.0.1"),
        port=int(os.getenv("DB_PORT", "3306")),
        user=os.getenv("DB_USER", "charging_app"),
        password=os.getenv("DB_PASSWORD", ""),
        database=os.getenv("DB_NAME", "charging"),
        connect_timeout=3,
        cursorclass=pymysql.cursors.DictCursor,
        autocommit=False,
    )


app = Flask(__name__)


@app.before_request
def _start_timer():
    g.start = time.monotonic()


@app.after_request
def _record_latency(response):
    if request.path != "/metrics" and hasattr(g, "start"):
        # url_rule is the route pattern ("/balance/<msisdn>"), not the real URL -> low cardinality
        endpoint = request.url_rule.rule if request.url_rule else "unmatched"
        LATENCY.labels(endpoint=endpoint).observe(time.monotonic() - g.start)
    return response


@app.get("/metrics")
def metrics():
    return Response(generate_latest(), mimetype=CONTENT_TYPE_LATEST)


@app.get("/health")
def health():
    try:
        conn = get_db()
        with conn.cursor() as cur:
            cur.execute("SELECT 1")
        conn.close()
        return jsonify(status="UP", db="UP"), 200
    except pymysql.MySQLError as e:
        log_event(logging.ERROR, event="health", status="DOWN", reason="DB_UNAVAILABLE", err_code=e.args[0])
        return jsonify(status="DEGRADED", db="DOWN"), 503


@app.get("/balance/<msisdn>")
def balance(msisdn):
    try:
        conn = get_db()
    except pymysql.MySQLError as e:
        log_event(logging.ERROR, event="balance", msisdn=msisdn, reason="DB_UNAVAILABLE", err_code=e.args[0], http=503)
        return jsonify(error="database unavailable"), 503
    with conn:
        with conn.cursor() as cur:
            cur.execute("SELECT msisdn, plan, balance, status FROM subscribers WHERE msisdn=%s", (msisdn,))
            row = cur.fetchone()
    if row is None:
        return jsonify(error="unknown subscriber"), 404
    row["balance"] = str(row["balance"])
    return jsonify(row), 200


@app.get("/transactions/<int:txn_id>")
def get_transaction(txn_id):
    try:
        conn = get_db()
    except pymysql.MySQLError:
        return jsonify(error="database unavailable"), 503
    with conn:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM transactions WHERE txn_id=%s", (txn_id,))
            row = cur.fetchone()
    if row is None:
        return jsonify(error="transaction not found"), 404
    return jsonify({k: str(v) if v is not None else None for k, v in row.items()}), 200


def decide(cur, msisdn, amount):
    """Apply business rules. Returns (status, reason, http_code)."""
    cur.execute("SELECT plan, balance, status FROM subscribers WHERE msisdn=%s FOR UPDATE", (msisdn,))
    sub = cur.fetchone()
    if sub is None:
        return "REJECTED", "UNKNOWN_SUBSCRIBER", 404
    if sub["status"] != "ACTIVE":
        return "REJECTED", "SUBSCRIBER_SUSPENDED", 403

    # Simulate an unreliable upstream system (network element / OCS)
    roll = random.random()
    if roll < PENDING_RATE:
        return "PENDING", "AWAITING_UPSTREAM", 202
    if roll < PENDING_RATE + FAILURE_RATE:
        return "FAILED", "UPSTREAM_TIMEOUT", 504

    if sub["plan"] == "PREPAID":
        if sub["balance"] < amount:
            return "REJECTED", "INSUFFICIENT_BALANCE", 402
        cur.execute("UPDATE subscribers SET balance = balance - %s WHERE msisdn=%s", (amount, msisdn))
    # POSTPAID: no balance check, billed at month end
    return "SUCCESS", None, 200


@app.post("/charge")
def charge():
    start = time.monotonic()
    data = request.get_json(silent=True) or {}
    msisdn = str(data.get("msisdn", "")).strip()
    service = str(data.get("service_type", "")).upper()
    units = data.get("units")

    if not msisdn or service not in RATES or type(units) is not int or units <= 0:
        log_event(logging.WARNING, event="charge", msisdn=msisdn, service=service, units=units,
                  status="BAD_REQUEST", http=400)
        return jsonify(error="need msisdn, service_type (VOICE|SMS|DATA) and a positive integer units"), 400

    amount = RATES[service] * units
    try:
        conn = get_db()
    except pymysql.MySQLError as e:
        log_event(logging.ERROR, event="charge", msisdn=msisdn, service=service, units=units, amount=amount,
                  status="ERROR", reason="DB_UNAVAILABLE", err_code=e.args[0], http=503,
                  latency_ms=int((time.monotonic() - start) * 1000))
        return jsonify(error="database unavailable"), 503

    txn_id = None
    try:
        with conn.cursor() as cur:
            # 1) record the request first, so nothing is ever lost
            cur.execute(
                "INSERT INTO transactions (msisdn, service_type, units, amount, status) "
                "VALUES (%s, %s, %s, %s, 'PENDING')",
                (msisdn, service, units, amount),
            )
            txn_id = cur.lastrowid
            conn.commit()
            # 2) apply rules and update the final status in one DB transaction
            status, reason, http = decide(cur, msisdn, amount)
            cur.execute("UPDATE transactions SET status=%s, reason=%s WHERE txn_id=%s",
                        (status, reason, txn_id))
            conn.commit()
    except pymysql.MySQLError as e:
        conn.rollback()
        # the row (if inserted) stays PENDING - exactly the kind of thing ops must find later
        status, reason, http = "FAILED", "DB_ERROR", 500
        log_event(logging.ERROR, event="charge", txn_id=txn_id, msisdn=msisdn, err_code=e.args[0],
                  status=status, reason=reason, http=http)
        return jsonify(txn_id=txn_id, status=status, reason=reason), http
    finally:
        conn.close()

    level = logging.INFO if status == "SUCCESS" else logging.WARNING
    log_event(level, event="charge", txn_id=txn_id, msisdn=msisdn, service=service, units=units,
              amount=amount, status=status, reason=reason, http=http,
              latency_ms=int((time.monotonic() - start) * 1000))
    return jsonify(txn_id=txn_id, status=status, reason=reason, amount=str(amount)), http


@app.post("/recharge")
def recharge():
    """Customer tops up prepaid credit."""
    data = request.get_json(silent=True) or {}
    msisdn = str(data.get("msisdn", "")).strip()
    amount = data.get("amount")
    if not msisdn or type(amount) not in (int, float) or not 0 < amount <= 5000:
        log_event(logging.WARNING, event="recharge", msisdn=msisdn, amount=amount, status="BAD_REQUEST", http=400)
        return jsonify(error="need msisdn and amount between 0 and 5000"), 400
    amount = Decimal(str(amount)).quantize(Decimal("0.01"))
    try:
        conn = get_db()
    except pymysql.MySQLError as e:
        log_event(logging.ERROR, event="recharge", msisdn=msisdn, amount=amount, status="ERROR",
                  reason="DB_UNAVAILABLE", err_code=e.args[0], http=503)
        return jsonify(error="database unavailable"), 503
    with conn:
        with conn.cursor() as cur:
            cur.execute("UPDATE subscribers SET balance = balance + %s WHERE msisdn=%s AND status='ACTIVE'",
                        (amount, msisdn))
            if cur.rowcount == 0:
                conn.rollback()
                log_event(logging.WARNING, event="recharge", msisdn=msisdn, amount=amount, status="REJECTED",
                          reason="UNKNOWN_OR_SUSPENDED", http=404)
                return jsonify(error="unknown or suspended subscriber"), 404
            conn.commit()
    log_event(logging.INFO, event="recharge", msisdn=msisdn, amount=amount, status="SUCCESS", http=200)
    return jsonify(msisdn=msisdn, status="SUCCESS", amount=str(amount)), 200


if __name__ == "__main__":
    app.run(host=os.getenv("APP_HOST", "127.0.0.1"), port=int(os.getenv("APP_PORT", "5000")))
