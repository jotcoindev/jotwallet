"""Local HTTP origin for JOT Wallet. Put an HTTPS reverse proxy in front."""
import base64
from decimal import Decimal
import json
import os
import re
import sqlite3
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import ProxyHandler, Request, build_opener

GENESIS = {
    "main": "5e75acddb491c5bcdb51e04574cf23ac7eb2778ebc88b20783924569732e7d9d",
    "test": "6bf5c9e898d1d3a592a7711fce36f9ceefbd0443fc1811fc230c932fce05d06d",
    "regtest": "2fc4bf1a171e7df3348f44190f018132f50c11432b5a81410969e97870d9b29b",
}
RPC_METHODS = {
    "getblockcount", "getblockchaininfo", "getnetworkinfo", "getbestblockhash",
    "getdifficulty", "getmininginfo", "getmempoolinfo", "getblockhash",
    "getblock", "getrawtransaction", "sendrawtransaction",
    "decoderawtransaction", "gettxout", "estimatesmartfee", "validateaddress",
}
TXID = re.compile(r"[a-f0-9]{64}")
WALLET_SCRIPT = re.compile(r"5120[a-f0-9]{64}")


class RpcError(Exception):
    def __init__(self, error):
        self.error = error


class Core:
    def __init__(self, url, cookie=None, credentials=None):
        origin = urlsplit(url)
        if origin.scheme != "http" or origin.hostname not in ("127.0.0.1", "::1"):
            raise ValueError("JOT_RPC_URL must point to loopback")
        self.url = url
        self.opener = build_opener(ProxyHandler({}))
        self.cookie = cookie
        self.credentials = credentials

    def call(self, method, *params):
        secret = self.cookie.read_bytes().strip() if self.cookie else self.credentials
        credentials = base64.b64encode(secret).decode()
        request = Request(self.url, json.dumps({
            "jsonrpc": "1.0", "id": "bronze", "method": method, "params": params,
        }).encode(), {
            "Content-Type": "application/json",
            "Authorization": "Basic " + credentials,
        })
        try:
            with self.opener.open(request, timeout=15) as result:
                response = json.load(result, parse_float=Decimal)
        except HTTPError as error:
            if error.code not in (400, 404, 500):
                raise
            response = json.load(error, parse_float=Decimal)
        if response["error"] is not None:
            raise RpcError(response["error"])
        return response["result"]


class WalletIndex:
    def __init__(self, filename, core, chain):
        self.core = core
        self.chain = chain
        self.lock = threading.Lock()
        self.db = sqlite3.connect(filename, check_same_thread=False)
        self.db.executescript("""
            CREATE TABLE IF NOT EXISTS blocks(height INTEGER PRIMARY KEY, hash TEXT);
            CREATE TABLE IF NOT EXISTS outputs(
                txid TEXT, n INTEGER, script TEXT, value INTEGER,
                height INTEGER, coinbase INTEGER, PRIMARY KEY(txid, n)
            );
            CREATE INDEX IF NOT EXISTS outputs_script ON outputs(script);
            CREATE INDEX IF NOT EXISTS outputs_height ON outputs(height);
            CREATE TABLE IF NOT EXISTS spends(
                txid TEXT, n INTEGER, spender TEXT, height INTEGER,
                PRIMARY KEY(txid, n)
            );
            CREATE INDEX IF NOT EXISTS spends_height ON spends(height);
        """)
        self.ready = False
        self.mempool = {}
        self.height = -1
        self.tip_hash = None

    def update(self):
        genesis = GENESIS[self.chain]
        if self.core.call("getblockhash", 0) != genesis:
            raise ValueError("Jotcoin RPC genesis mismatch")
        with self.lock:
            self.ready = False
            db = self.db
            chain_info = self.core.call("getblockchaininfo")
            node_height = chain_info["blocks"]
            tip = db.execute("SELECT height, hash FROM blocks ORDER BY height DESC LIMIT 1").fetchone()
            if tip and db.execute("SELECT hash FROM blocks WHERE height=0").fetchone() != (genesis,):
                raise ValueError("Database belongs to a different chain")
            while tip and (tip[0] > node_height or self.core.call("getblockhash", tip[0]) != tip[1]):
                with db:
                    for table in ("spends", "outputs", "blocks"):
                        db.execute(f"DELETE FROM {table} WHERE height=?", (tip[0],))
                tip = db.execute("SELECT height, hash FROM blocks ORDER BY height DESC LIMIT 1").fetchone()

            start = tip[0] + 1 if tip else 0
            parent = tip[1] if tip else None
            for height in range(start, node_height + 1):
                block_hash = self.core.call("getblockhash", height)
                block = self.core.call("getblock", block_hash, 2)
                if block.get("previousblockhash") != parent:
                    raise RuntimeError("Chain changed while indexing")
                with db:
                    for tx in block["tx"]:
                        for vin in tx["vin"]:
                            if "txid" in vin:
                                db.execute("""
                                    INSERT INTO spends SELECT txid,n,?,?
                                    FROM outputs WHERE txid=? AND n=?
                                """, (tx["txid"], height, vin["txid"], vin["vout"]))
                        db.executemany("INSERT INTO outputs VALUES(?,?,?,?,?,?)",
                                       self.outputs(tx, height))
                    db.execute("INSERT INTO blocks VALUES(?,?)", (height, block_hash))
                parent = block_hash
            self.height = node_height
            mempool = {}
            for txid in self.core.call("getrawmempool"):
                tx = self.mempool.get(txid)
                if tx is None:
                    try:
                        tx = self.core.call("getrawtransaction", txid, True)
                    except RpcError as error:
                        if error.error["code"] == -5:
                            continue
                        raise
                mempool[txid] = tx
            if self.core.call("getbestblockhash") != parent:
                raise RuntimeError("Chain changed while indexing")
            self.mempool = mempool
            self.tip_hash = parent
            self.ready = not chain_info["initialblockdownload"]

    @staticmethod
    def outputs(tx, height):
        coinbase = "coinbase" in tx["vin"][0]
        for output in tx["vout"]:
            script = output["scriptPubKey"]["hex"]
            if WALLET_SCRIPT.fullmatch(script):
                yield (tx["txid"], output["n"], script,
                       int(output["value"] * 100_000_000), height, coinbase)

    def query(self, address):
        if not re.fullmatch(r"(?:jot|tjot|rjot)1[a-z0-9]{59}", address):
            raise ValueError("Invalid Jotcoin address")
        decoded = self.core.call("validateaddress", address)
        script = decoded.get("scriptPubKey", "")
        if not decoded.get("isvalid") or not WALLET_SCRIPT.fullmatch(script):
            raise ValueError("Invalid Jotcoin wallet address")
        with self.lock:
            if not self.ready:
                raise RuntimeError("Wallet index is syncing")
            rows = self.db.execute("""
                SELECT o.txid,o.n,o.value,o.height,o.coinbase,s.spender,s.height
                FROM outputs o LEFT JOIN spends s USING(txid,n) WHERE o.script=?
            """, (script,)).fetchall()
            history = {}
            unspent = {}
            for txid, n, value, height, coinbase, spender, spent_height in rows:
                history[txid] = height
                if spender:
                    history[spender] = spent_height
                else:
                    unspent[txid, n] = (value, height, coinbase)
            confirmed = sum(value for value, _, _ in unspent.values())
            for tx in self.mempool.values():
                for txid, n, spk, value, _, _ in self.outputs(tx, 0):
                    if spk == script:
                        unspent[txid, n] = (value, 0, False)
                        history[txid] = 0
            for tx in self.mempool.values():
                for vin in tx["vin"]:
                    if unspent.pop((vin["txid"], vin["vout"]), None) is not None:
                        history[tx["txid"]] = 0

            utxos = []
            for (txid, n), (value, height, coinbase) in unspent.items():
                confirmations = self.height - height + 1 if height else 0
                if coinbase and confirmations < 400:
                    continue
                utxos.append({"txid": txid, "vout": n, "height": height,
                              "confirmations": confirmations, "value": value})
            pending = sum(value for value, _, _ in unspent.values()) - confirmed
            return {
                "balance": {"confirmed": confirmed, "unconfirmed": pending},
                "utxos": {"utxos": utxos},
                "history": {"transactions": [
                    {"txid": txid, "height": height, "confirmed": height > 0}
                    for txid, height in sorted(history.items(), key=lambda item: item[1])
                ]},
            }


class Handler(BaseHTTPRequestHandler):
    def log_request(self, code="-", size="-"):
        pass

    def reply(self, payload, status=200):
        body = json.dumps(payload, default=float).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = urlsplit(self.path).path
        index = self.server.index
        try:
            if path == "/health":
                self.reply({"status": "ok" if index.ready else "syncing",
                            "chain": index.chain, "genesis": GENESIS[index.chain]},
                           200 if index.ready else 503)
                return
            if path == "/api/v2/tip":
                if index.ready:
                    self.reply({"height": index.height, "hash": index.tip_hash,
                                "chain": index.chain, "genesis": GENESIS[index.chain]})
                else:
                    self.reply({"error": "Wallet index is syncing"}, 503)
                return
            parts = path.strip("/").split("/")
            if len(parts) != 4 or parts[:2] != ["api", "v2"]:
                self.reply({"error": "Unknown route"}, 404)
                return
            _, _, route, key = parts
            if route in ("balance", "utxos", "history"):
                self.reply(index.query(key)[route])
            elif route == "tx" and TXID.fullmatch(key):
                self.reply({"data": index.core.call("getrawtransaction", key, False)})
            else:
                self.reply({"error": "Unknown route"}, 404)
        except ValueError as error:
            self.reply({"error": str(error)}, 400)
        except RpcError as error:
            self.reply({"error": error.error["message"]}, 404)
        except (OSError, RuntimeError):
            self.reply({"error": "Jotcoin gateway is syncing or unavailable"}, 503)

    def do_POST(self):
        rpc_id = None
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 2_000_000:
                self.reply({"error": "Invalid request size"}, 400)
                return
            request = json.loads(self.rfile.read(size))
            if self.path == "/api/v2/tx/broadcast":
                self.reply({"txid": self.server.index.core.call(
                    "sendrawtransaction", request["raw_tx"])})
                return
            if self.path != "/":
                self.reply({"error": "Unknown route"}, 404)
                return
            rpc_id = request.get("id")
            method = request["method"]
            params = request.get("params", [])
            if method not in RPC_METHODS or not isinstance(params, list):
                self.reply({"id": rpc_id, "result": None, "error": {
                    "code": -32601, "message": "RPC method unavailable",
                }}, 403)
                return
            result = self.server.index.core.call(method, *params)
            self.reply({"id": rpc_id, "result": result, "error": None})
        except RpcError as error:
            self.reply({"id": rpc_id, "result": None, "error": error.error}, 400)
        except (ValueError, KeyError, AttributeError, TypeError):
            self.reply({"error": "Invalid request"}, 400)
        except OSError:
            self.reply({"error": "Jotcoin RPC unavailable"}, 503)


def main():
    chain = "main"
    cookie = os.environ.get("JOT_RPC_COOKIE")
    credentials = None
    if cookie is None:
        user = os.environ["JOT_RPC_USER"]
        password = os.environ["JOT_RPC_PASSWORD"]
        if not user or not password or ":" in user:
            raise SystemExit("Set a valid JOT_RPC_USER and JOT_RPC_PASSWORD")
        credentials = f"{user}:{password}".encode()
    core = Core(os.environ.get("JOT_RPC_URL", "http://127.0.0.1:33601/"),
                Path(cookie) if cookie else None, credentials)
    if core.call("getblockhash", 0) != GENESIS[chain]:
        raise SystemExit("Jotcoin RPC genesis mismatch")
    index = WalletIndex(os.environ.get("JOT_WALLET_DB", "bronze-wallet.sqlite"), core, chain)

    def sync():
        wait = threading.Event()
        while True:
            try:
                index.update()
            except (OSError, RpcError, RuntimeError, ValueError, sqlite3.Error) as error:
                index.ready = False
                print(f"Wallet sync failed: {error}", flush=True)
            wait.wait(5)

    server = ThreadingHTTPServer(("127.0.0.1", int(os.environ.get("JOT_GATEWAY_PORT", 8097))), Handler)
    server.index = index
    threading.Thread(target=sync, daemon=True).start()
    server.serve_forever()


if __name__ == "__main__":
    main()
