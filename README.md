# auto-claw

An interactive helper script for configuring OpenClaw `openclaw.json`.

Current implementation: `sh` script (`configure-openclaw.sh`).

## Features Implemented

Script: `configure-openclaw.sh`

Current menu options:

1. `Discord`
2. `Provider and Models`
3. `Gateway`

The script first discovers `openclaw.json` candidates, then lets the user pick one (or enter a path manually) before applying changes.

## Requirements

- macOS / Linux
- `bash`
- `python3`
- Optional: `openclaw` CLI (only needed if you choose to restart Gateway from the script)

## Quick Start

```bash
cd auto-claw
chmod +x configure-openclaw.sh
./configure-openclaw.sh
```

If you do not want to set execute permission:

```bash
bash configure-openclaw.sh
```

## Workflow

1. Discover candidate `openclaw.json` files
2. Select one file (or type a path manually)
3. Validate JSON format
4. Choose a config section
5. Provide interactive inputs
6. Write updates and create backup: `openclaw.json.bak.<timestamp>`
7. Ask whether to run `openclaw gateway restart`

## Section Details

### 1) Discord

Writes/updates:

- `channels.discord.enabled = true`
- `channels.discord.token`
- `channels.discord.groupPolicy = "allowlist"`
- `channels.discord.guilds[<server_id>].requireMention = true`
- `channels.discord.guilds[<server_id>].users = [<user_id>]`

### 2) Provider and Models

Inputs:

- provider name (example: `openai`)
- model name (example: `gpt-5.2`)
- provider base URL (must be a valid `http/https` URL)
- provider API key

Builds `<provider>/<model>` and writes:

- `agents.defaults.model.primary`
- `agents.defaults.models`
- `agents.defaults.bootstrapMaxChars`
- `agents.defaults.compaction.mode`
- `agents.defaults.timeoutSeconds`
- `agents.defaults.maxConcurrent`
- `agents.defaults.subagents.maxConcurrent`
- `models.mode`
- `models.providers`

### 3) Gateway

Inputs:

- `gateway bind` (required)
- `tailscale ip address and port` (optional, must be valid `http/https` URL if provided)

Writes core fields:

- `gateway.port = 18789`
- `gateway.mode = "local"`
- `gateway.bind = <input>`
- `gateway.controlUi.allowedOrigins`
- `gateway.controlUi.allowInsecureAuth = true`
- `gateway.auth.mode = "token"`
- `gateway.tailscale.mode = "off"`
- `gateway.tailscale.resetOnExit = false`

`allowedOrigins` behavior:

- Always includes `http://127.0.0.1:18789`
- Adds the optional tailscale URL only when non-empty

## Merge Strategy

Default strategy is: **deep-merge objects + replace arrays**.

- Key exists in target and template: template value overwrites
- Key missing in target but present in template: key is added
- Key exists in target but not in template: key is kept
- If template value is an array: target array is replaced (no append)

Special handling for `Provider and Models`:

These two object paths are replaced as whole objects:

- `agents.defaults.models`
- `models.providers`

## Input Validation

URL validation is applied to:

- Provider base URL (required)
- Gateway tailscale URL (optional)

Invalid input triggers a retry prompt and does not pollute saved values.

## FAQ

### Do users need execute permission after cloning?

You have two options:

1. Set execute permission (recommended)

```bash
chmod +x configure-openclaw.sh
./configure-openclaw.sh
```

2. Run with `bash` directly (no permission change needed)

```bash
bash configure-openclaw.sh
```

### Why can Gateway restart fail?

Usually because `openclaw` CLI is not installed or not available in the current environment. You can choose `n` and restart later manually.

## References

- OpenClaw source mirror: `reference/openclaw`
- Example config file: `openclaw.example.json`
