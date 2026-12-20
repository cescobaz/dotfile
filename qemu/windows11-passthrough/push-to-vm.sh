#!/bin/sh
# push-to-vm.sh — copy a folder from this Linux host INTO the Windows VM, over
# SSH with rsync. The reverse of pull-from-host.ps1.
#
# Usage:
#   ./push-to-vm.sh [SRC] [DEST] [-- extra rsync args]
#
#   SRC   folder on the host to copy (default: current directory)
#   DEST  folder in Windows, MSYS2 style (/c/...), default:
#         %USERPROFILE%/<name of SRC>, e.g. /c/Users/buro/FullControlX
#   extra rsync args go after --, e.g.  -- -n         (dry run)
#                                        -- --delete   (mirror: delete extra files)
#
# Env: VM_USER (default buro), VM_HOST (localhost), VM_PORT (2222).
#
# Needs: sshd in Windows (enable-ssh.ps1), the host:2222 -> guest:22 forward
# (run.sh), and MSYS2 rsync in Windows (windows-setup.ps1).
#
# Why --rsync-path: the scoop shim for rsync points at scoop\apps\msys2\current,
# a junction that Windows refuses to follow in SSH sessions ("untrusted mount
# point"). So find the real, versioned MSYS2 folder and call rsync.exe there.
set -eu

VM_USER=${VM_USER:-buro}
VM_HOST=${VM_HOST:-localhost}
VM_PORT=${VM_PORT:-2222}

SRC=.
DEST=
if [ $# -gt 0 ] && [ "$1" != "--" ]; then SRC=$1; shift; fi
if [ $# -gt 0 ] && [ "$1" != "--" ]; then DEST=$1; shift; fi
if [ $# -gt 0 ] && [ "$1" = "--" ]; then shift; fi
# Whatever is left in "$@" goes to rsync as extra args.

[ -d "$SRC" ] || { echo "Not a folder: $SRC" >&2; exit 1; }
SRC=$(cd "$SRC" && pwd)

# LogLevel=ERROR hides the "store now, decrypt later" warning from Windows'
# older OpenSSH on every connection. Harmless for a localhost-only VM.
SSH="ssh -p $VM_PORT -o BatchMode=yes -o LogLevel=ERROR"

# One round trip: the Windows profile folder, then the MSYS2 version folders.
# cmd prints CRLF line endings; strip the CRs.
info=$($SSH "$VM_USER@$VM_HOST" \
    'echo %USERPROFILE%& dir /b /ad "%USERPROFILE%\scoop\apps\msys2"' | tr -d '\r') || {
    echo "Can't reach the VM over SSH ($VM_USER@$VM_HOST:$VM_PORT). Is it running, with sshd?" >&2
    exit 1
}
# Trim spaces: cmd keeps any space before "&" as part of the echo.
profile=$(printf '%s\n' "$info" | head -n 1 | sed 's/^ *//; s/ *$//')
# Version folders are dates (e.g. 2026-03-22): take the newest, skip "current".
msys_ver=$(printf '%s\n' "$info" | tail -n +2 | grep -v '^current$' | sort | tail -n 1)
[ -n "$msys_ver" ] || { echo "MSYS2 not found under $profile\\scoop\\apps\\msys2" >&2; exit 1; }

# C:\Users\buro -> C:/Users/buro (for --rsync-path) and /c/Users/buro (for DEST).
profile_fwd=$(printf '%s' "$profile" | tr '\\' '/')
drive=$(printf '%s' "$profile_fwd" | cut -c1 | tr 'A-Z' 'a-z')
profile_msys="/$drive$(printf '%s' "$profile_fwd" | cut -c3-)"

RSYNC_PATH="$profile_fwd/scoop/apps/msys2/$msys_ver/usr/bin/rsync.exe"
DEST=${DEST:-$profile_msys/$(basename "$SRC")}

echo "Push $SRC/ -> $VM_USER@$VM_HOST:$DEST/  (MSYS2 $msys_ver)"

# Same skips as pull-from-host.ps1, plus each folder's .gitignore.
rsync -rtvh --progress \
    -e "$SSH" \
    --rsync-path="\"$RSYNC_PATH\"" \
    --filter=':- .gitignore' \
    --exclude=.git/ \
    --exclude=node_modules/ \
    --exclude=target/ \
    --exclude=build/ \
    --exclude=dist/ \
    --exclude='*.log' \
    --exclude=.venv/ \
    --exclude=__pycache__/ \
    --exclude=deps/ \
    --exclude=_build/ \
    --exclude=zig-out/ \
    --exclude=.zig-cache/ \
    "$@" \
    "$SRC/" "$VM_USER@$VM_HOST:$DEST/"
