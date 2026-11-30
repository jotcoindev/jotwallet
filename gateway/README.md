# JOT Wallet on Jotcoin Mainnet

Run Jotcoin Core and the gateway on the same server. The seed node's peer port
is TCP 33600. Core's RPC listens on loopback port 33601. JOT Wallet calls
the gateway through the server's public HTTPS hostname.

## Configure Jotcoin Core

Use an unpruned mainnet node with `txindex=1`. If you are running the gateway on
another full node, add `addnode=188.227.107.15:33600` to connect to the seed.
Merge the local `jotcoin-rpc.conf` settings into the server's existing
`jotcoin.conf`, retaining its other settings. The Core and gateway credentials
must match. Core may require `-reindex-chainstate` on first startup after
enabling `txindex` on an existing chain.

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

Check `/health` for HTTP 200 and `{"status":"ok"}` after indexing.

## Build Android

From the repository root, with Flutter and Android SDK installed:

```sh
flutter pub get
flutter build apk --debug
```

The default gateway is `https://wallet.digitalbronze.org`. Override its HTTPS
origin on a test build with `--dart-define=JOT_MAINNET_URL=https://your-wallet-host`.
