# dsh-launcher

**Windows launcher** for [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness): boots the web server, registers with a **multi-host relay broker**, establishes an SSH reverse tunnel for remote access, and opens the browser — all from one `launch-dsh.ps1`.

Extracted from a DeepSeek Harness fork's launch workflow and sanitized: **no deployment secrets are hardcoded** — everything sensitive comes from environment variables.

## What it does

1. Registers this machine with the relay broker (`POST /_relay/register` with a join token).
2. Writes the assigned public base URL into `~/.dsh/settings.yaml` (`remote-web-ui.publicBaseUrl`).
3. Boots `pnpm dsh web` (waits for readiness, ~90s on first run).
4. Establishes an SSH reverse tunnel so the public URL reaches the local port.
5. Opens the browser.

## Environment variables (required)

| Variable | Meaning |
|---|---|
| `DSH_RELAY_HOST` | Relay broker SSH host (required) |
| `DSH_RELAY_API` | Relay broker register endpoint, e.g. `https://your-domain/_relay/register` (required) |
| `DSH_RELAY_KEY_PATH` | Absolute path to the SSH private key for the relay user (required) |
| `DSH_RELAY_USER` | SSH user (default `root`) |
| `DSH_RELAY_JOIN_TOKEN` | Join token for the first-time registration (or run `scripts/setup-dsh-public-relay.ps1`) |
| `DSH_TRUSTED_HOST` | Host passed to `--trusted-host` (default `localhost`) |

## Usage

```powershell
# set your env vars, then
powershell -ExecutionPolicy Bypass -File launch-dsh.ps1
```

## How the relay part works

The relay broker (see [dsh-relay-broker](https://github.com/lileikeji/dsh-relay-broker)) assigns this machine a stable public port; the launcher then runs:

```
ssh -i <key> -N -T -o BatchMode=yes -o ExitOnForwardFailure=yes \
    -R 127.0.0.1:<relayPort>:127.0.0.1:3081 <user>@<relayHost>
```

so remote Web UI traffic reaches the local server without exposing local ports. Obsolete tunnels for the same port are stopped before a new one is created.

## License

MIT
