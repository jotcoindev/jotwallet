# JOT Wallet on Jotcoin Mainnet

Run Jotcoin Core and the gateway on the same server. The seed node's peer port
is TCP 33600. Core's RPC listens on loopback port 33601. JOT Wallet calls
the gateway through the server's public HTTPS hostname.

## Configure Jotcoin Core

Use an unpruned mainnet node with `txindex=1`. If you are running the gateway on
another full node, add `addnode=188.227.107.15:33600` to connect to the seed.
Merge the following settings into the server's existing `jotcoin.conf`,
retaining its other settings. The Core and gateway credentials
must match. Follow Core’s startup diagnostic if enabling `txindex` requires reindexing.

For a fresh setup, choose a password with `openssl rand -hex 32` and substitute
it in both snippets:

```ini
server=1
rpcport=33601
rpcbind=127.0.0.1
rpcallowip=127.0.0.1
rpcuser=bronze_wallet
rpcpassword=REPLACE_WITH_RANDOM_PASSWORD
txindex=1
```

```sh
JOT_RPC_USER=bronze_wallet
JOT_RPC_PASSWORD=REPLACE_WITH_RANDOM_PASSWORD
JOT_RPC_URL=http://127.0.0.1:33601/
```

Start Core and wait for it to sync. Store the shell settings in a private file
and run the gateway with Python 3. It builds its wallet index from the Jotcoin
genesis and follows chain reorganizations and mempool updates. On first start
it creates `bronze-wallet.sqlite` in the working directory. This is chain data
for balance, transaction history, and UTXO lookups.

```sh
cd gateway
set -a
. ./.env
set +a
python3 jotcoin_gateway.py
```

Point the DNS A record for `wallet.digitalbronze.org` to the seed server
(`188.227.107.15` if it still hosts the gateway). Configure the HTTPS reverse
proxy to forward the wallet hostname to `http://127.0.0.1:8097`. For example,
on a server using Caddy:

```caddyfile
wallet.digitalbronze.org {
    reverse_proxy 127.0.0.1:8097
}
```

Keep RPC port 33601 local. The gateway exposes wallet reads and signed
transaction broadcast, and keeps Core's credentials on the server.

Copy `gateway/jotcoin_gateway.py` to `/opt/jotwallet/jotcoin_gateway.py`.
Keep the RPC credentials in a server-local file such as
`/etc/jotwallet-gateway.env` with mode 0600. Set
`JOT_WALLET_DB=/var/lib/jotwallet/bronze-wallet-v1.sqlite` there and give the
gateway service user write access to `/var/lib/jotwallet`. The index is built
from the genesis for Jotcoin Core v1.0.0.

For systemd, install the following as `/etc/systemd/system/jotwallet-gateway.service`
or update the existing service with matching paths. For a new unit, run the
following from the repository root on the server. The systemd unit creates
`/var/lib/jotwallet` for the service user.

```sh
id jotwallet >/dev/null 2>&1 || sudo useradd --system --no-create-home --shell /usr/sbin/nologin jotwallet
sudo install -d -m 0755 /opt/jotwallet
sudo install -m 0644 gateway/jotcoin_gateway.py /opt/jotwallet/jotcoin_gateway.py
sudoedit /etc/jotwallet-gateway.env
sudo chmod 0600 /etc/jotwallet-gateway.env
```

Include the matching `JOT_RPC_*` entries and
`JOT_WALLET_DB=/var/lib/jotwallet/bronze-wallet-v1.sqlite` in the environment file.

```ini
[Unit]
Description=Jotwallet Jotcoin gateway
After=network.target

[Service]
User=jotwallet
StateDirectory=jotwallet
EnvironmentFile=/etc/jotwallet-gateway.env
ExecStart=/usr/bin/python3 /opt/jotwallet/jotcoin_gateway.py
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
```

Check `jotcoin-cli getblockhash 0` first. The expected mainnet hash is
`5e75acddb491c5bcdb51e04574cf23ac7eb2778ebc88b20783924569732e7d9d`.
Check `jotcoin-cli getblockchaininfo` for chain `main` and
`initialblockdownload: false`. Then start the updated unit.

```sh
sudo systemctl daemon-reload
sudo systemctl enable jotwallet-gateway
sudo systemctl restart jotwallet-gateway
sudo journalctl -u jotwallet-gateway -n 50 --no-pager
```

While the new index catches up, `/health` responds with HTTP 503 and
`status: syncing`. If public RPC returns `Jotcoin RPC unavailable`, check Core
and the gateway on the server:

```sh
jotcoin-cli getblockhash 0
jotcoin-cli getblockchaininfo
sudo ss -ltn 'sport = :33601 or sport = :8097'
sudo systemctl status jotwallet-gateway --no-pager
sudo journalctl -u jotwallet-gateway -n 50 --no-pager
```

If Core answers locally but the gateway logs an authentication error, match
the service environment credentials to the Core configuration and restart
the gateway. If the gateway log reports a genesis mismatch, point the
service to the v1.0.0 mainnet node and use a new index file for that chain.
A health response without the `chain` and `genesis` fields indicates an older
helper is still running. Install the helper from this checkout and restart
the service.

Verify `curl -fsS http://127.0.0.1:8097/health` and
`curl -fsS https://wallet.digitalbronze.org/health` return HTTP 200 with
`status: ok`, `chain: main`, and the expected `genesis`. Compare the height and
hash from public `/api/v2/tip` with `jotcoin-cli getblockchaininfo`.
Keep Caddy forwarding HTTPS to loopback port 8097. Public RPC and wallet
ports 33601 and 8097 should remain closed to inbound traffic.

The gateway serves `GET /api/v2/balance/<address>`,
`GET /api/v2/utxos/<address>`, `GET /api/v2/history/<address>`,
`GET /api/v2/tx/<txid>`, and `POST /api/v2/tx/broadcast` with a
`raw_tx` hex field. Android also uses the allowlisted JSON-RPC endpoint
at `POST /`. Balance and UTXO amounts are integer jotoshis, with
100,000,000 jotoshis per JOT.

## Build Android

From the repository root, with Flutter and Android SDK installed:

```sh
flutter build apk --release
```

Set up the existing release keystore through the ignored `android/key.properties`
before building. Use the same keystore as the prior Android release so existing
installations can update. Signer verification and the SHA-256 checksum:

```sh
apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk
sha256sum build/app/outputs/flutter-apk/app-release.apk
```

For version `1.0.0+37`, attach the signed APK and its checksum to the GitHub
release for the corresponding source commit. Store `android/key.properties`,
the keystore, and its passwords privately.

The default gateway is `https://wallet.digitalbronze.org`. Override its HTTPS
origin on a test build with `--dart-define=JOT_MAINNET_URL=https://your-wallet-host`.

## Wallet recovery

JOT Wallet uses the Jotcoin Core v1.0.0 derivation domain
`jotcoin-pqwallet-v1` and path `m/44'/4869972'/account'/change/index`.
Restore the wallet from its 24-word BIP-39 phrase. The Receive screen shows
a `jot1` address on Mainnet and a `tjot1` address on Testnet.
Encrypted `.jotbackup` files use Argon2id and AES-256-GCM.


Core v1.0.0 also defines `jotcoin-blinding-v1`, `jotcoin-v1/channel` and
the message prefix `Jotcoin Signed Message:\n`. The app uses the wallet
domain for key derivation and signs transactions locally. The gateway indexes
JOT and forwards raw signed transactions to Core.
