#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
CONFIG_PATH=""
CANDIDATES=()

print_line() {
  printf '%s\n' "$1"
}

add_candidate() {
  local candidate="$1"
  local resolved=""
  local existing=""

  if [ -z "$candidate" ]; then
    return
  fi

  case "$candidate" in
    ~/*) candidate="$HOME/${candidate#~/}" ;;
  esac

  if [ ! -f "$candidate" ]; then
    return
  fi

  resolved="$(cd "$(dirname "$candidate")" >/dev/null 2>&1 && pwd -P)/$(basename "$candidate")"

  for existing in "${CANDIDATES[@]:-}"; do
    if [ "$existing" = "$resolved" ]; then
      return
    fi
  done

  CANDIDATES+=("$resolved")
}

discover_config_files() {
  local file=""

  CANDIDATES=()

  if [ -n "${OPENCLAW_CONFIG_PATH:-}" ]; then
    add_candidate "$OPENCLAW_CONFIG_PATH"
  fi

  add_candidate "$HOME/.openclaw/openclaw.json"
  add_candidate "$HOME/.clawdbot/openclaw.json"
  add_candidate "$HOME/.moldbot/openclaw.json"
  add_candidate "$HOME/.moltbot/openclaw.json"
  add_candidate "$SCRIPT_DIR/openclaw.json"

  while IFS= read -r file; do
    add_candidate "$file"
  done < <(find "$HOME" -maxdepth 5 -type f -name "openclaw.json" 2>/dev/null | head -n 100)
}

validate_json_file() {
  local path="$1"

  python3 - "$path" <<'PY'
import json
import sys

path = sys.argv[1]
try:
    with open(path, "r", encoding="utf-8") as f:
        json.load(f)
except Exception as exc:
    print(f"INVALID_JSON: {exc}")
    sys.exit(1)

print("VALID_JSON")
PY
}

prompt_for_manual_path() {
  local manual=""

  while true; do
    read -r -p "Input openclaw.json path: " manual

    case "$manual" in
      ~/*) manual="$HOME/${manual#~/}" ;;
    esac

    if [ ! -f "$manual" ]; then
      print_line "File does not exist: $manual"
      continue
    fi

    CONFIG_PATH="$manual"
    return
  done
}

choose_config_file() {
  local input=""
  local idx=0
  local selected=0
  local validation_output=""

  while true; do
    discover_config_files

    print_line ""
    print_line "Discovered openclaw.json files:"
    if [ "${#CANDIDATES[@]}" -eq 0 ]; then
      print_line "  (none found automatically)"
    else
      idx=1
      for path in "${CANDIDATES[@]}"; do
        print_line "  [$idx] $path"
        idx=$((idx + 1))
      done
    fi

    if [ "${#CANDIDATES[@]}" -eq 0 ]; then
      print_line ""
      print_line "Input m to enter a path manually, or q to quit."
      read -r -p "> " input
      case "$input" in
        q|Q)
          return 1
          ;;
        m|M)
          prompt_for_manual_path
          ;;
        *)
          print_line "Please input m or q."
          continue
          ;;
      esac
    else
      print_line ""
      print_line "Input index to confirm, m to enter a path manually, or q to quit."
      read -r -p "> " input

      case "$input" in
        q|Q)
          return 1
          ;;
        m|M)
          prompt_for_manual_path
          ;;
        ''|*[!0-9]*)
          print_line "Please input a valid index, m, or q."
          continue
          ;;
        *)
          selected="$input"
          if [ "$selected" -lt 1 ] || [ "$selected" -gt "${#CANDIDATES[@]}" ]; then
            print_line "Index out of range."
            continue
          fi
          CONFIG_PATH="${CANDIDATES[$((selected - 1))]}"
          ;;
      esac
    fi

    print_line ""
    print_line "Selected file: $CONFIG_PATH"
    read -r -p "Press Enter to validate this file, or type r to reselect: " input
    if [ "$input" = "r" ] || [ "$input" = "R" ]; then
      continue
    fi

    validation_output="$(validate_json_file "$CONFIG_PATH" 2>&1)" || true
    if [ "$validation_output" = "VALID_JSON" ]; then
      print_line "JSON validation passed."
      return 0
    fi

    print_line "$validation_output"
    print_line "Please select another file."
  done
}

prompt_non_empty() {
  local label="$1"
  local value=""

  while true; do
    read -r -p "$label: " value
    if [ -n "$value" ]; then
      printf '%s' "$value"
      return
    fi
    printf '%s\n' "Value cannot be empty." >&2
  done
}

is_valid_url() {
  local candidate="$1"

  python3 - "$candidate" <<'PY'
import sys
from urllib.parse import urlparse

value = sys.argv[1].strip()
parsed = urlparse(value)

if parsed.scheme not in ("http", "https"):
    raise SystemExit(1)
if not parsed.netloc:
    raise SystemExit(1)
PY
}

prompt_url_required() {
  local label="$1"
  local value=""

  while true; do
    read -r -p "$label: " value
    if [ -z "$value" ]; then
      printf '%s\n' "Value cannot be empty." >&2
      continue
    fi
    if ! is_valid_url "$value"; then
      printf '%s\n' "Invalid URL. Please input a valid http/https URL." >&2
      continue
    fi
    printf '%s' "$value"
    return
  done
}

prompt_url_optional() {
  local label="$1"
  local value=""

  while true; do
    read -r -p "$label: " value
    if [ -z "$value" ]; then
      printf '%s' ""
      return
    fi
    if ! is_valid_url "$value"; then
      printf '%s\n' "Invalid URL. Please input a valid http/https URL, or press Enter to skip." >&2
      continue
    fi
    printf '%s' "$value"
    return
  done
}

apply_discord_config() {
  local path="$1"
  local token="$2"
  local server_id="$3"
  local user_id="$4"

  python3 - "$path" "$token" "$server_id" "$user_id" <<'PY'
import datetime
import json
import os
import sys
import tempfile

path, token, server_id, user_id = sys.argv[1:5]

with open(path, "r", encoding="utf-8") as f:
    original = json.load(f)
if not isinstance(original, dict):
    raise ValueError("Root JSON must be an object")

patch = {
    "channels": {
        "discord": {
            "enabled": True,
            "token": token,
            "groupPolicy": "allowlist",
            "guilds": {
                server_id: {
                    "requireMention": True,
                    "users": [user_id],
                }
            },
        }
    }
}


def deep_merge(base, incoming):
    if isinstance(base, dict) and isinstance(incoming, dict):
        merged = dict(base)
        for key, value in incoming.items():
            if key in merged:
                merged[key] = deep_merge(merged[key], value)
            else:
                merged[key] = value
        return merged
    if isinstance(incoming, list):
        # Arrays are always replaced by template arrays.
        return list(incoming)
    return incoming

updated = deep_merge(original, patch)
backup_path = f"{path}.bak.{datetime.datetime.now().strftime('%Y%m%d%H%M%S')}"

with open(backup_path, "w", encoding="utf-8") as f:
    json.dump(original, f, ensure_ascii=False, indent=2)
    f.write("\n")

fd, temp_path = tempfile.mkstemp(prefix="openclaw.", suffix=".json", dir=os.path.dirname(path) or ".")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(updated, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(temp_path, path)
except Exception:
    try:
        os.unlink(temp_path)
    except OSError:
        pass
    raise

print(backup_path)
PY
}

apply_provider_models_config() {
  local path="$1"
  local provider_name="$2"
  local model_name="$3"
  local base_url="$4"
  local api_key="$5"

  python3 - "$path" "$provider_name" "$model_name" "$base_url" "$api_key" <<'PY'
import datetime
import json
import os
import sys
import tempfile

path, provider_name, model_name, base_url, api_key = sys.argv[1:6]
model_ref = f"{provider_name}/{model_name}"

with open(path, "r", encoding="utf-8") as f:
    original = json.load(f)
if not isinstance(original, dict):
    raise ValueError("Root JSON must be an object")

patch = {
    "agents": {
        "defaults": {
            "model": {
                "primary": model_ref,
            },
            "models": {
                model_ref: {
                    "params": {
                        "maxTokens": 4096,
                    }
                }
            },
            "bootstrapMaxChars": 24000,
            "compaction": {
                "mode": "safeguard",
            },
            "timeoutSeconds": 3600,
            "maxConcurrent": 4,
            "subagents": {
                "maxConcurrent": 8,
            },
        }
    },
    "models": {
        "mode": "merge",
        "providers": {
            provider_name: {
                "baseUrl": base_url,
                "apiKey": api_key,
                "api": "openai-responses",
                "models": [
                    {
                        "id": model_name,
                        "name": model_name,
                        "reasoning": True,
                        "input": ["text", "image"],
                        "cost": {
                            "input": 1.75,
                            "output": 14,
                            "cacheRead": 0.175,
                            "cacheWrite": 0,
                        },
                        "contextWindow": 230000,
                        "maxTokens": 4096,
                    }
                ],
            }
        },
    },
}


REPLACE_OBJECT_PATHS = {
    ("agents", "defaults", "models"),
    ("models", "providers"),
}


def deep_merge(base, incoming, path=()):
    if isinstance(incoming, list):
        # Arrays are always replaced by template arrays.
        return list(incoming)

    if isinstance(base, dict) and isinstance(incoming, dict):
        if path in REPLACE_OBJECT_PATHS:
            # Replace selected object paths instead of merging.
            return dict(incoming)

        merged = dict(base)
        for key, value in incoming.items():
            next_path = path + (key,)
            if key in merged:
                merged[key] = deep_merge(merged[key], value, next_path)
            else:
                merged[key] = value
        return merged

    return incoming

updated = deep_merge(original, patch)
backup_path = f"{path}.bak.{datetime.datetime.now().strftime('%Y%m%d%H%M%S')}"

with open(backup_path, "w", encoding="utf-8") as f:
    json.dump(original, f, ensure_ascii=False, indent=2)
    f.write("\n")

fd, temp_path = tempfile.mkstemp(prefix="openclaw.", suffix=".json", dir=os.path.dirname(path) or ".")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(updated, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(temp_path, path)
except Exception:
    try:
        os.unlink(temp_path)
    except OSError:
        pass
    raise

print(backup_path)
PY
}

apply_gateway_config() {
  local path="$1"
  local bind_mode="$2"
  local tailscale_origin="${3:-}"

  python3 - "$path" "$bind_mode" "$tailscale_origin" <<'PY'
import datetime
import json
import os
import sys
import tempfile

path, bind_mode, tailscale_origin = sys.argv[1:4]

with open(path, "r", encoding="utf-8") as f:
    original = json.load(f)
if not isinstance(original, dict):
    raise ValueError("Root JSON must be an object")

allowed_origins = ["http://127.0.0.1:18789"]
origin_value = tailscale_origin.strip()
if origin_value:
    allowed_origins.append(origin_value)

patch = {
    "gateway": {
        "port": 18789,
        "mode": "local",
        "bind": bind_mode,
        "controlUi": {
            "allowedOrigins": allowed_origins,
            "allowInsecureAuth": True,
        },
        "auth": {
            "mode": "token",
        },
        "tailscale": {
            "mode": "off",
            "resetOnExit": False,
        },
    }
}


def deep_merge(base, incoming):
    if isinstance(base, dict) and isinstance(incoming, dict):
        merged = dict(base)
        for key, value in incoming.items():
            if key in merged:
                merged[key] = deep_merge(merged[key], value)
            else:
                merged[key] = value
        return merged
    if isinstance(incoming, list):
        # Arrays are always replaced by template arrays.
        return list(incoming)
    return incoming


updated = deep_merge(original, patch)
backup_path = f"{path}.bak.{datetime.datetime.now().strftime('%Y%m%d%H%M%S')}"

with open(backup_path, "w", encoding="utf-8") as f:
    json.dump(original, f, ensure_ascii=False, indent=2)
    f.write("\n")

fd, temp_path = tempfile.mkstemp(prefix="openclaw.", suffix=".json", dir=os.path.dirname(path) or ".")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(updated, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(temp_path, path)
except Exception:
    try:
        os.unlink(temp_path)
    except OSError:
        pass
    raise

print(backup_path)
PY
}

prompt_restart_gateway() {
  local restart_input=""
  local restart_lower=""

  while true; do
    read -r -p "Restart gateway now? [y/n]: " restart_input
    restart_lower="$(printf '%s' "$restart_input" | tr '[:upper:]' '[:lower:]')"

    case "$restart_lower" in
      y|yes)
        if ! openclaw gateway restart; then
          print_line "Failed to restart gateway."
        fi
        print_line "done!"
        return 0
        ;;
      n|no)
        print_line "done!"
        return 0
        ;;
      *)
        print_line "Please input y or n."
        ;;
    esac
  done
}

configure_discord() {
  local discord_token=""
  local server_id=""
  local user_id=""
  local backup_path=""

  print_line ""
  print_line "Configuring Discord..."

  discord_token="$(prompt_non_empty "Enter Discord bot token")"
  server_id="$(prompt_non_empty "Enter Discord server ID")"
  user_id="$(prompt_non_empty "Enter Discord user ID")"

  if ! backup_path="$(apply_discord_config "$CONFIG_PATH" "$discord_token" "$server_id" "$user_id")"; then
    print_line "Failed to update discord config."
    return 1
  fi

  print_line ""
  print_line "Discord config updated in: $CONFIG_PATH"
  print_line "Backup created: $backup_path"
  prompt_restart_gateway
}

configure_provider_and_models() {
  local provider_name=""
  local model_name=""
  local base_url=""
  local api_key=""
  local backup_path=""

  print_line ""
  print_line "Configuring Provider and Models..."

  provider_name="$(prompt_non_empty "Enter provider name (e.g. openai)")"
  model_name="$(prompt_non_empty "Enter model name (e.g. gpt-5.2)")"
  base_url="$(prompt_url_required "Enter provider base url")"
  api_key="$(prompt_non_empty "Enter provider api key")"

  if ! backup_path="$(apply_provider_models_config "$CONFIG_PATH" "$provider_name" "$model_name" "$base_url" "$api_key")"; then
    print_line "Failed to update provider and models config."
    return 1
  fi

  print_line ""
  print_line "Provider and Models config updated in: $CONFIG_PATH"
  print_line "Backup created: $backup_path"
  prompt_restart_gateway
}

configure_gateway() {
  local bind_mode=""
  local tailscale_origin=""
  local backup_path=""

  print_line ""
  print_line "Configuring Gateway..."

  bind_mode="$(prompt_non_empty "Enter gateway bind (e.g. loopback|tailnet|all)")"
  tailscale_origin="$(prompt_url_optional "Enter tailscale ip address and port (optional, press Enter to skip)")"

  if ! backup_path="$(apply_gateway_config "$CONFIG_PATH" "$bind_mode" "$tailscale_origin")"; then
    print_line "Failed to update gateway config."
    return 1
  fi

  print_line ""
  print_line "Gateway config updated in: $CONFIG_PATH"
  print_line "Backup created: $backup_path"
  prompt_restart_gateway
}

show_menu() {
  print_line ""
  print_line "Select section:"
  print_line "  1) Discord"
  print_line "  2) Provider and Models"
  print_line "  3) Gateway"
  print_line "  q) Quit"
}

main() {
  local menu_choice=""

  if ! command -v python3 >/dev/null 2>&1; then
    print_line "python3 is required but not found."
    exit 1
  fi

  if ! choose_config_file; then
    print_line "Exited."
    exit 0
  fi

  while true; do
    show_menu
    read -r -p "> " menu_choice

    case "$menu_choice" in
      1)
        configure_discord
        exit 0
        ;;
      2)
        configure_provider_and_models
        exit 0
        ;;
      3)
        configure_gateway
        exit 0
        ;;
      q|Q)
        print_line "Exited."
        exit 0
        ;;
      *)
        print_line "Please input 1,2,3, or q."
        ;;
    esac
  done
}

main "$@"
